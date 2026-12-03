//
//  WebLoginPage.swift
//  mankai
//
//  Created by Travis XU on 2/12/2026.
//

import SwiftUI
import WebKit

struct WebLoginPage: View {
    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String?

    let login: CookieAuthSession.Login
    let onCookie: @MainActor (CookieAuthSession.Cookie) throws -> Void

    var body: some View {
        NavigationStack {
            WebLoginBrowser(login: login) { result in
                do { try onCookie(result.get()) } catch {
                    errorMessage = error.localizedDescription
                }
            }
            .navigationTitle("login").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("cancel") { dismiss() } }
            }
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
}

private struct WebLoginBrowser: UIViewRepresentable {
    let login: CookieAuthSession.Login
    let onResult: @MainActor (Result<CookieAuthSession.Cookie, Error>) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(login: login, onResult: onResult) }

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
        private let login: CookieAuthSession.Login
        private var onResult: (@MainActor (Result<CookieAuthSession.Cookie, Error>) -> Void)?
        private var cookiePollingTask: Task<Void, Never>?
        private var isCheckingCookies = false

        init(
            login: CookieAuthSession.Login,
            onResult: @escaping @MainActor (Result<CookieAuthSession.Cookie, Error>) -> Void
        ) {
            self.login = login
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
            guard onResult != nil, !isCheckingCookies else { return }
            isCheckingCookies = true

            cookieStore.getAllCookies { [weak self] cookies in
                guard let self else { return }
                self.isCheckingCookies = false

                guard self.onResult != nil, let cookie = self.login.captureCookie(from: cookies)
                else { return }

                self.finish(.success(cookie))
            }
        }

        private func finish(_ result: Result<CookieAuthSession.Cookie, Error>) {
            let completion = onResult
            cancel()
            completion?(result)
        }
    }
}
