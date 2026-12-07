//
//  WebLoginPage.swift
//  mankai
//
//  Created by Travis XU on 2/12/2026.
//

import SwiftUI
import WebKit

struct WebLoginPage: View {
    struct Login: Identifiable {
        let id = UUID()
        let url: URL
        let sourceName: String
        let complete: @MainActor ([HTTPCookie]) async throws -> Bool
    }

    struct Request: Identifiable {
        let login: Login
        var onAuthenticated: @MainActor () -> Void = {}
        var onFailure: (@MainActor (Error) -> Void)? = nil

        var id: UUID { login.id }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String?
    @State private var capturedCookies: [HTTPCookie] = []
    @State private var isShowingCookies = false

    let login: Login
    var onFailure: (@MainActor (Error) -> Void)? = nil
    var onCancel: (@MainActor () -> Void)? = nil
    let onAuthenticated: @MainActor () -> Void

    var body: some View {
        WebLoginBrowser(login: login, onCookiesChanged: { capturedCookies = $0 }) { result in
            do {
                try result.get()
                onAuthenticated()
            } catch {
                if let onFailure {
                    onFailure(error)
                } else {
                    errorMessage = error.localizedDescription
                }
            }
        }
        .navigationTitleWithSubtitle(
            title: Text("signIn"), subtitle: Text(verbatim: login.sourceName)
        )
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("cancel") { if let onCancel { onCancel() } else { dismiss() } }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("cookies", systemImage: "list.bullet.rectangle") { isShowingCookies = true }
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

    func body(content: Content) -> some View {
        content.environment(\.presentWebLogin, { request = $0 })
            .sheet(item: $request, onDismiss: runCompletion) { request in
                NavigationStack {
                    let onFailure = request.onFailure
                    WebLoginPage(
                        login: request.login,
                        onFailure: onFailure.map { handle in
                            { @MainActor error in close(request.id) { handle(error) } }
                        },
                        onCancel: onFailure.map { handle in
                            { @MainActor in close(request.id) { handle(CancellationError()) } }
                        }
                    ) { close(request.id, completion: request.onAuthenticated) }
                }
                .interactiveDismissDisabled(request.onFailure != nil)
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
    let login: WebLoginPage.Login
    let onCookiesChanged: @MainActor ([HTTPCookie]) -> Void
    let onResult: @MainActor (Result<Void, Error>) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(login: login, onCookiesChanged: onCookiesChanged, onResult: onResult)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator

        let cookieStore = configuration.websiteDataStore.httpCookieStore
        cookieStore.add(context.coordinator)
        webView.load(URLRequest(url: login.url))
        context.coordinator.startCookiePolling(in: cookieStore)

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
        private let login: WebLoginPage.Login
        private let onCookiesChanged: @MainActor ([HTTPCookie]) -> Void
        private var onResult: (@MainActor (Result<Void, Error>) -> Void)?
        private var cookiePollingTask: Task<Void, Never>?
        private var cookieCheckTask: Task<Void, Never>?
        private var previousCookies: [CookieAuthSession.Cookie]?

        init(
            login: WebLoginPage.Login,
            onCookiesChanged: @escaping @MainActor ([HTTPCookie]) -> Void,
            onResult: @escaping @MainActor (Result<Void, Error>) -> Void
        ) {
            self.login = login
            self.onCookiesChanged = onCookiesChanged
            self.onResult = onResult
        }

        func startCookiePolling(in cookieStore: WKHTTPCookieStore) {
            cookiePollingTask = Task { [weak self] in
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
                    if try await self.login.complete(cookies), !Task.isCancelled {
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
