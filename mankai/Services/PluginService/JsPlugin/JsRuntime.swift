//
//  JsRuntime.swift
//  mankai
//
//  Created by Travis XU on 23/6/2025.
//

import Foundation
import OpenCC
import WebKit

@MainActor final class JsRuntime: NSObject, WKNavigationDelegate {
    private static let bridgeName = "DEFAULT_BRIDGE"

    private static let initialization = """
        globalThis.__mankaiPluginRuntime = (() => {
        \(loadScript("fetch"))
        \(loadScript("opencc"))
        \(loadScript("storage"))
        \(loadScript("log"))
        \(loadScript("runtime"))
        })();

        globalThis.__mankaiPluginRuntime.loadModules(sources, configsJSON);
        """

    private static let invocation = """
        return await globalThis.__mankaiPluginRuntime.invoke(
            scriptName, argumentsJSON, configsJSON
        );
        """

    private static func loadScript(_ name: String) -> String {
        if let url = Bundle.main.url(forResource: name, withExtension: "js"),
            let content = try? String(contentsOf: url, encoding: .utf8)
        {
            return content
        }

        Logger.jsRuntime.error("Failed to load script: \(name).js")
        return ""
    }

    private struct Page {
        let webView: WKWebView
        let initialization: Task<Void, Error>
    }

    private let bridge: JsRuntimeBridge
    private var scripts: [ScriptType: String]
    private var page: Page?

    init(pluginID: String, scripts: [ScriptType: String], configs: [ConfigValue]) {
        bridge = JsRuntimeBridge(pluginID: pluginID)
        self.scripts = scripts
        super.init()
        _ = getPage(configsJSON: Self.configsJSON(configs))
    }

    func updateScripts(_ scripts: [ScriptType: String], configs: [ConfigValue]) {
        guard self.scripts != scripts else { return }
        self.scripts = scripts
        page = nil
        _ = getPage(configsJSON: Self.configsJSON(configs))
    }

    func execute(_ script: ScriptType, arguments: [Any?], configs: [ConfigValue]) async throws
        -> Any?
    {
        try Task.checkCancellation()
        guard scripts[script] != nil else {
            throw MankaiErrorCode.pluginJavascriptMissingScript.makeError(messageArguments: [
                script.rawValue
            ])
        }

        // Omit trailing nil arguments, but preserve any omitted positional slots before them.
        let count = arguments.lastIndex { $0 != nil }.map { $0 + 1 } ?? 0
        let values = arguments.prefix(count).map { $0 ?? NSNull() }
        let configsJSON = Self.configsJSON(configs)
        let parameters = [
            "scriptName": script.rawValue, "argumentsJSON": try Self.jsonString(values),
            "configsJSON": configsJSON
        ]

        do {
            let result = try await invoke(parameters, configsJSON: configsJSON) as? [String: Any]
            if result?["signInRequired"] as? Bool == true {
                throw MankaiErrorCode.authSignInRequired.makeError()
            }
            return result?["value"]
        } catch {
            let details = (error as NSError).userInfo
            if let message = details["WKJavaScriptExceptionMessage"] as? String {
                Logger.jsRuntime.error(
                    "[\(bridge.pluginID)] \(script.rawValue): \(message)", error: error)
            }
            throw error
        }
    }

    private func invoke(_ parameters: [String: String], configsJSON: String) async throws -> Any? {
        let page = getPage(configsJSON: configsJSON)
        do { return try await invoke(parameters, on: page) } catch {
            try Task.checkCancellation()
            if self.page?.webView === page.webView {
                let responded = await responds(page.webView)
                if self.page?.webView === page.webView {
                    guard !responded else { throw error }
                    Logger.jsRuntime.warning("Plugin page did not respond, recreating it")
                    self.page = nil
                }
            }

            try Task.checkCancellation()
            return try await invoke(parameters, on: getPage(configsJSON: configsJSON))
        }
    }

    private func invoke(_ parameters: [String: String], on page: Page) async throws -> Any? {
        do { try await page.initialization.value } catch {
            if self.page?.webView === page.webView { self.page = nil }
            throw error
        }

        try Task.checkCancellation()
        return try await page.webView.callAsyncJavaScript(
            Self.invocation, arguments: parameters, contentWorld: .page)
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await bridge.data(for: request)
    }

    private static func jsonString(_ value: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)
    }

    private static func configsJSON(_ configs: [ConfigValue]) -> String {
        let values = configs.map { ["key": $0.key, "value": $0.value] }
        return (try? jsonString(values)) ?? "[]"
    }

    private func getPage(configsJSON: String) -> Page {
        if let page { return page }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addScriptMessageHandler(
            bridge, contentWorld: .page, name: Self.bridgeName)

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self

        let sources = Dictionary(uniqueKeysWithValues: scripts.map { ($0.key.rawValue, $0.value) })
        let initialization = Task<Void, Error> { @MainActor in
            _ = try await webView.callAsyncJavaScript(
                Self.initialization, arguments: ["sources": sources, "configsJSON": configsJSON],
                contentWorld: .page)
        }
        let page = Page(webView: webView, initialization: initialization)
        self.page = page
        return page
    }

    private func responds(_ webView: WKWebView) async -> Bool {
        await withCheckedContinuation { continuation in
            var didFinish = false

            webView.evaluateJavaScript("true", in: nil, in: .page) { result in
                guard !didFinish else { return }
                didFinish = true
                continuation.resume(returning: ((try? result.get()) as? Bool) == true)
            }

            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                guard !didFinish else { return }
                didFinish = true
                continuation.resume(returning: false)
            }
        }
    }

    func webView(_: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async
        -> WKNavigationActionPolicy
    {
        // Keep the native bridge in the plugin's own top-level document.
        return navigationAction.targetFrame?.isMainFrame == false ? .allow : .cancel
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if page?.webView === webView { page = nil }
    }
}

@MainActor private final class JsRuntimeBridge: NSObject, WKScriptMessageHandlerWithReply {
    private enum Method: String {
        case log
        case fetch
        case s2t
        case t2s
        case getValue
        case setValue
        case removeValue
    }

    let pluginID: String
    private let session = URLSession(
        configuration: CloudflareChallengeService.sessionConfiguration())

    private lazy var s2tConverter: OpenCC.ChineseConverter? = try? OpenCC.ChineseConverter(
        options: .traditionalize)
    private lazy var t2sConverter: OpenCC.ChineseConverter? = try? OpenCC.ChineseConverter(
        options: .simplify)

    init(pluginID: String) {
        self.pluginID = pluginID
        super.init()
    }

    deinit { session.invalidateAndCancel() }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await CloudflareChallengeService.shared.data(for: request, using: session)
    }

    private func handleFetch(_ params: [String: Any]) async throws -> [String: Any] {
        let url = params["url"] as? String ?? "unknown"
        Logger.jsRuntime.debug("Handling fetch request: \(url)")

        guard let url = params["url"] as? String else {
            throw MankaiErrorCode.pluginJavascriptMissingUrlParameter.makeError()
        }

        guard let requestURL = URL(string: url) else {
            throw MankaiErrorCode.pluginJavascriptInvalidUrl.makeError()
        }

        var request = URLRequest(url: requestURL)

        let method = params["method"] as? String ?? "GET"
        request.httpMethod = method

        if let headers = params["headers"] as? [String: String] {
            for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        }

        if let body = params["body"] as? String { request.httpBody = body.data(using: .utf8) }

        let (data, response) = try await data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw MankaiErrorCode.pluginJavascriptInvalidResponseType.makeError()
        }

        let responseTextBase64 = data.base64EncodedString()

        var responseHeaders: [String: String] = [:]
        for (key, value) in httpResponse.allHeaderFields {
            if let keyString = key as? String, let valueString = value as? String {
                responseHeaders[keyString] = valueString
            }
        }

        return [
            "ok": httpResponse.statusCode >= 200 && httpResponse.statusCode < 300,
            "status": httpResponse.statusCode,
            "statusText": HTTPURLResponse.localizedString(forStatusCode: httpResponse.statusCode),
            "headers": responseHeaders, "data": responseTextBase64,
            "url": httpResponse.url?.absoluteString ?? url
        ]
    }

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage)
        async -> (Any?, String?)
    {
        guard message.frameInfo.isMainFrame else {
            return (nil, "Expected the plugin's main frame")
        }

        guard let body = message.body as? [String: Any], let methodName = body["method"] as? String,
            let method = Method(rawValue: methodName), let params = body["params"] as? [String: Any]
        else {
            let error = "Invalid JavaScript bridge message"
            Logger.jsRuntime.error(error)
            return (nil, error)
        }

        switch method { case .log:
            // The native handler already knows which plugin owns this page.
            guard let logMessage = params["message"] as? String else {
                return (nil, "Missing log message")
            }
            Logger.jsRuntime.info("[\(pluginID)] \(logMessage)")
            return (nil, nil)
            case .fetch:
                do { return (try await handleFetch(params), nil) } catch {
                    Logger.jsRuntime.error("Fetch failed", error: error)
                    return (nil, "Fetch failed")
                }
            case .s2t:
                let text = params["text"] as? String ?? ""
                guard let converter = s2tConverter else {
                    return (text, "Failed to initialize OpenCC s2t")
                }
                return (converter.convert(text), nil)
            case .t2s:
                let text = params["text"] as? String ?? ""
                guard let converter = t2sConverter else {
                    return (text, "Failed to initialize OpenCC t2s")
                }
                return (converter.convert(text), nil)
            case .getValue, .setValue, .removeValue:
                return await handleStorage(method, params: params)
        }
    }

    private func handleStorage(_ method: Method, params: [String: Any]) async -> (Any?, String?) {
        guard let dbPool = DbService.shared.appDb else {
            Logger.jsRuntime.error("Database not available")
            return (nil, "Database not available")
        }

        let pluginID = self.pluginID
        let key = params["key"] as? String ?? ""

        do {
            switch method { case .getValue:
                let pair = try await dbPool.read { db in
                    try JsRuntimeKvPairModel.fetchOne(db, key: ["pluginId": pluginID, "key": key])
                }
                return (pair?.value, nil)
                case .setValue:
                    let value = params["value"] as? String ?? ""
                    try await dbPool.write { db in
                        try JsRuntimeKvPairModel(pluginId: pluginID, key: key, value: value)
                            .save(db)
                    }
                    return (nil, nil)
                case .removeValue:
                    let deleted = try await dbPool.write { db in
                        try JsRuntimeKvPairModel.deleteOne(
                            db, key: ["pluginId": pluginID, "key": key])
                    }
                    return (deleted, nil)
                default: return (nil, "Unexpected storage method")
            }
        } catch {
            let errorMessage = "Storage operation failed: \(method.rawValue)"
            Logger.jsRuntime.error(errorMessage, error: error)
            return (nil, errorMessage)
        }
    }
}
