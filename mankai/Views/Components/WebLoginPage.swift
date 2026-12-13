//
//  WebLoginPage.swift
//  mankai
//
//  Created by Travis XU on 2/12/2026.
//

import AuthenticationServices
import SwiftUI
import WebKit

struct WebLoginPage: View {
    struct Request: Identifiable {
        let login: BrowserLogin
        var onAuthenticated: @MainActor () -> Void = {}
        var onFailure: (@MainActor (Error) -> Void)? = nil
        var onCancel: (@MainActor () -> Void)? = nil

        var id: UUID { login.id }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var errorMessage: String?
    @State private var capturedCookies: [HTTPCookie] = []
    @State private var isShowingCookies = false

    let login: BrowserLogin
    var onFailure: (@MainActor (Error) -> Void)? = nil
    var onCancel: (@MainActor () -> Void)? = nil
    let onAuthenticated: @MainActor () -> Void

    var body: some View {
        browser.navigationTitleWithSubtitle(
            title: title, subtitle: Text(verbatim: login.sourceName)
        )
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("cancel", action: cancel) }

            if case .cookie = login.capture {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("cookies", systemImage: "list.bullet.rectangle") {
                        isShowingCookies = true
                    }
                }
            }
        }
        .sheet(isPresented: $isShowingCookies) { WebLoginCookiesSheet(cookies: $capturedCookies) }
        .alert(
            "failedToSaveAuthentication",
            isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("ok", role: .cancel) { dismiss() }
        } message: {
            if let errorMessage { Text(errorMessage) }
        }
    }

    private var title: Text {
        if case .challenge = login.capture { return Text("sourceVerification") }
        return Text("signIn")
    }

    @ViewBuilder private var browser: some View {
        switch login.capture { case .cookie(let cookie, let complete):
            WebLoginBrowser(
                url: cookie.url,
                complete: { cookies, _ in try await complete(cookie.capture(cookies)) },
                onCookiesChanged: { capturedCookies = $0 }, onResult: handleResult)
            case .challenge(let cookie, let complete):
                WebLoginBrowser(
                    url: cookie.url, capturesUserAgent: true,
                    complete: { cookies, userAgent in
                        guard let userAgent else { return false }
                        return try await complete(cookie.capture(cookies), userAgent)
                    }, onCookiesChanged: { _ in }, onResult: handleResult)
            case .oauth(let oauth, let complete):
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task { await authenticate(oauth, complete: complete) }
        }
    }

    private func authenticate(
        _ oauth: OAuthLogin, complete: @MainActor (OAuthLogin.Result) async throws -> Void
    ) async {
        do {
            let callback = try await webAuthenticationSession.authenticate(
                using: oauth.url, callbackURLScheme: oauth.callbackScheme,
                preferredBrowserSession: .ephemeral)
            try Task.checkCancellation()
            let result = try await oauth.capture(callback)
            try await complete(result)
            if !Task.isCancelled { handleResult(.success(())) }
        } catch {
            guard !Task.isCancelled else { return }
            if error is CancellationError
                || (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
            {
                cancel()
            } else {
                handleResult(.failure(error))
            }
        }
    }

    private func handleResult(_ result: Result<Void, Error>) {
        switch result { case .success: onAuthenticated() case .failure(let error):
            if let onFailure { onFailure(error) } else { errorMessage = error.localizedDescription }
        }
    }

    private func cancel() { if let onCancel { onCancel() } else { dismiss() } }
}

private struct WebLoginCookiesSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var cookies: [HTTPCookie]

    var body: some View {
        NavigationStack {
            Group {
                if cookies.isEmpty {
                    ContentUnavailableView(
                        "noCookiesCaptured", systemImage: "list.bullet.rectangle")
                } else {
                    List(cookies, id: \.self) { cookie in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: cookie.name).font(.headline)
                            Text(verbatim: "\(cookie.domain)\(cookie.path)").font(.caption)
                                .foregroundStyle(.secondary)
                            Text(verbatim: cookie.value).font(.callout.monospaced())
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("cookies").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("close") { dismiss() } }
            }
        }
    }
}

extension View {
    func webLoginSheet(_ request: Binding<WebLoginPage.Request?>) -> some View {
        modifier(WebLoginSheet(request: request))
    }
}

private struct WebLoginSheet: ViewModifier {
    @Binding var request: WebLoginPage.Request?
    @State private var onDismiss: (@MainActor () -> Void)?

    private var presentedRequest: Binding<WebLoginPage.Request?> {
        Binding(
            get: { request },
            set: { newValue in
                if newValue == nil, let onCancel = request?.onCancel { onDismiss = onCancel }
                request = newValue
            })
    }

    func body(content: Content) -> some View {
        content.environment(\.presentWebLogin, { request = $0 })
            .sheet(item: presentedRequest, onDismiss: runCompletion) { request in
                NavigationStack {
                    let onFailure = request.onFailure
                    let onCancel =
                        request.onCancel
                        ?? onFailure.map { handle in { @MainActor in handle(CancellationError()) } }
                    WebLoginPage(
                        login: request.login,
                        onFailure: onFailure.map { handle in
                            { @MainActor error in close(request.id) { handle(error) } }
                        },
                        onCancel: onCancel.map { handle in
                            { @MainActor in close(request.id, completion: handle) }
                        }
                    ) { close(request.id, completion: request.onAuthenticated) }
                }
                .interactiveDismissDisabled(request.onFailure != nil && request.onCancel == nil)
            }
    }

    private func close(_ id: UUID, completion: @escaping @MainActor () -> Void) {
        guard request?.id == id else { return }

        onDismiss = completion
        request = nil
    }

    private func runCompletion() {
        let completion = onDismiss
        onDismiss = nil
        completion?()
    }
}

private struct WebLoginBrowser: UIViewRepresentable {
    let url: URL
    var capturesUserAgent = false
    let complete: @MainActor ([HTTPCookie], String?) async throws -> Bool
    let onCookiesChanged: @MainActor ([HTTPCookie]) -> Void
    let onResult: @MainActor (Result<Void, Error>) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(complete: complete, onCookiesChanged: onCookiesChanged, onResult: onResult)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator

        let cookieStore = configuration.websiteDataStore.httpCookieStore
        cookieStore.add(context.coordinator)
        context.coordinator.start(webView, url: url, capturesUserAgent: capturesUserAgent)

        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.websiteDataStore.httpCookieStore.remove(coordinator)
        coordinator.cancel()
        webView.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKHTTPCookieStoreObserver, WKNavigationDelegate, WKUIDelegate
    {
        private let complete: @MainActor ([HTTPCookie], String?) async throws -> Bool
        private let onCookiesChanged: @MainActor ([HTTPCookie]) -> Void
        private var onResult: (@MainActor (Result<Void, Error>) -> Void)?
        private var cookiePollingTask: Task<Void, Never>?
        private var cookieCheckTask: Task<Void, Never>?
        private var previousCookies: [CookieAuthSession.Cookie]?
        private var userAgent: String?

        init(
            complete: @escaping @MainActor ([HTTPCookie], String?) async throws -> Bool,
            onCookiesChanged: @escaping @MainActor ([HTTPCookie]) -> Void,
            onResult: @escaping @MainActor (Result<Void, Error>) -> Void
        ) {
            self.complete = complete
            self.onCookiesChanged = onCookiesChanged
            self.onResult = onResult
        }

        func start(_ webView: WKWebView, url: URL, capturesUserAgent: Bool) {
            let cookieStore = webView.configuration.websiteDataStore.httpCookieStore
            cookiePollingTask = Task { [weak self, weak webView] in
                do {
                    guard let webView else { return }
                    if capturesUserAgent {
                        let value = try await webView.callAsyncJavaScript(
                            "return navigator.userAgent", arguments: [:],
                            contentWorld: .defaultClient)
                        guard let userAgent = value as? String, !userAgent.isEmpty else {
                            throw MankaiErrorCode.authInvalidResponse.makeError()
                        }
                        // Pin the captured browser identity for the whole verification flow.
                        webView.customUserAgent = userAgent
                        self?.userAgent = userAgent
                    }
                    try Task.checkCancellation()
                    webView.load(URLRequest(url: url))
                } catch {
                    if !Task.isCancelled { self?.finish(.failure(error)) }
                    return
                }

                while !Task.isCancelled, self?.onResult != nil {
                    self?.checkCookies(in: cookieStore)

                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                }
            }
        }

        func cancel() {
            onResult = nil
            cookiePollingTask?.cancel()
            cookieCheckTask?.cancel()
        }

        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) { checkCookies(in: cookieStore) }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            checkCookies(in: webView.configuration.websiteDataStore.httpCookieStore)
        }

        func webView(
            _ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error
        ) { if (error as NSError).code != NSURLErrorCancelled { finish(.failure(error)) } }

        func webView(
            _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) { if (error as NSError).code != NSURLErrorCancelled { finish(.failure(error)) } }

        func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }

            return nil
        }

        private func checkCookies(in cookieStore: WKHTTPCookieStore) {
            guard onResult != nil, cookieCheckTask == nil else { return }

            cookieCheckTask = Task { [weak self] in
                let cookies = await withCheckedContinuation { continuation in
                    cookieStore.getAllCookies { continuation.resume(returning: $0) }
                }
                guard let self else { return }
                defer { self.cookieCheckTask = nil }
                guard !Task.isCancelled, self.onResult != nil else { return }

                let snapshot = cookies.map(CookieAuthSession.Cookie.init)
                guard snapshot != self.previousCookies else { return }
                self.previousCookies = snapshot
                self.onCookiesChanged(cookies)

                do {
                    if try await self.complete(cookies, self.userAgent), !Task.isCancelled {
                        self.finish(.success(()))
                    }
                } catch { if !Task.isCancelled { self.finish(.failure(error)) } }
            }
        }

        private func finish(_ result: Result<Void, Error>) {
            let completion = onResult
            cancel()
            completion?(result)
        }
    }
}
