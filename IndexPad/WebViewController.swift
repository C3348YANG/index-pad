import UIKit
import WebKit
import UniformTypeIdentifiers

final class WebViewController: UIViewController {

    static weak var current: WebViewController?

    private var webView: WKWebView!
    private var filePickers: [ObjectIdentifier: (([URL]?) -> Void)] = [:]
    private let background = UIColor(red: 0.059, green: 0.067, blue: 0.082, alpha: 1)

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        WebViewController.current = self
        view.backgroundColor = background
        buildWebView()
        loadApp()
    }

    override var prefersStatusBarHidden: Bool { false }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .pad ? .all : .portrait
    }

    // MARK: - WKWebView

    private func buildWebView() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isTextInteractionEnabled = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        let controller = WKUserContentController()
        controller.add(MessageProxy(), name: "index")
        config.userContentController = controller

        webView = WKWebView(frame: .zero, configuration: config)
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.keyboardDismissMode = .interactive
        webView.scrollView.bounces = false
        webView.scrollView.bouncesZoom = false
        webView.isOpaque = false
        webView.backgroundColor = background
        webView.scrollView.backgroundColor = background
        if #available(iOS 16.4, *) {
            webView.isInspectable = true
        }

        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        ChatClient.shared.webView = webView
    }

    private func loadApp() {
        guard let port = LocalHTTPServer.shared.start(),
              let url = URL(string: "http://127.0.0.1:\(port)/index.html") else {
            showFatal("本地资源服务启动失败，请重新打开 App")
            return
        }
        webView.load(URLRequest(url: url))
    }

    /// 从后台回到前台时调用，交给页面判断是否需要重新验证
    func notifyResume() {
        guard let webView = webView else { return }
        webView.evaluateJavaScript("window.__nativeResume && window.__nativeResume()", completionHandler: nil)
    }

    private func showFatal(_ message: String) {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = message
        label.textColor = .white
        label.font = .systemFont(ofSize: 15, weight: .medium)
        label.numberOfLines = 0
        label.textAlignment = .center
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24)
        ])
    }

    // MARK: - 文件保存 / 打开 / 分享（对齐 Android 的 saveFile / openFile / shareFile）

    private var lastSavedURL: URL?

    fileprivate func saveFileToIndex(name: String, mime: String, base64: String) {
        guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters), !data.isEmpty else {
            showAlert("保存失败：内容为空")
            return
        }
        let fm = FileManager.default
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let dir = docs.appendingPathComponent("Index", isDirectory: true)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let safe = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Index_\(Int(Date().timeIntervalSince1970)).bin" : name
            let url = dir.appendingPathComponent(safe)
            try data.write(to: url, options: .atomic)
            lastSavedURL = url
            presentShare([url])
        } catch {
            showAlert("保存失败：\(error.localizedDescription)")
        }
    }

    fileprivate func presentShare(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let av = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        if let pop = av.popoverPresentationController {
            pop.sourceView = view
            pop.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.maxY - 90, width: 1, height: 1)
            pop.permittedArrowDirections = []
        }
        present(av, animated: true)
    }

    fileprivate func showAlert(_ text: String) {
        let a = UIAlertController(title: nil, message: text, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "好", style: .default))
        present(a, animated: true)
    }

    // MARK: - 原生消息分发

    fileprivate func handle(message: [String: Any]) {
        let cmd = (message["cmd"] as? String) ?? ""
        let args = (message["args"] as? [Any]) ?? []

        func str(_ index: Int) -> String {
            guard index < args.count else { return "" }
            if let s = args[index] as? String { return s }
            if let n = args[index] as? NSNumber { return n.stringValue }
            return ""
        }
        func bool(_ index: Int) -> Bool {
            guard index < args.count else { return false }
            if let b = args[index] as? Bool { return b }
            if let n = args[index] as? NSNumber { return n.boolValue }
            return false
        }

        switch cmd {
        case "chat":
            ChatClient.shared.chat(reqId: str(0), payloadJSON: str(1))
        case "cancel":
            ChatClient.shared.cancel(reqId: str(0))
        case "test":
            ChatClient.shared.test(reqId: str(0), baseUrl: str(1), apiKey: str(2), model: str(3))
        case "keepAlive":
            ChatClient.shared.setKeepAlive(bool(0))
        case "clearCache":
            ChatClient.shared.clearCache()
        case "cacheSize":
            break
        case "saveFile":
            saveFileToIndex(name: str(0), mime: str(1), base64: str(2))
        case "openFile", "shareFile":
            if let u = lastSavedURL { presentShare([u]) }
            else { showAlert("还没有可打开的文件，先生成或保存一个") }
        default:
            break
        }
    }
}

// MARK: - WKScriptMessageHandler

private final class MessageProxy: NSObject, WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        DispatchQueue.main.async {
            WebViewController.current?.handle(message: body)
        }
    }
}

// MARK: - WKNavigationDelegate

extension WebViewController: WKNavigationDelegate {

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // 注入原生缓存大小（供「设置 → 存储与缓存」显示）
        let json = ChatClient.shared.cacheSizeJSON()
        let script = "window.__iosCacheSize = \(jsLiteral(json));"
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        // 站外链接交给系统浏览器
        let isLocal = url.host == "127.0.0.1" || url.scheme == "about"
        if navigationAction.navigationType == .linkActivated && !isLocal {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    private func jsLiteral(_ text: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: text, options: .fragmentsAllowed),
              let string = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return string
    }
}

// MARK: - WKUIDelegate（文件选择 / 弹窗）

extension WebViewController: WKUIDelegate {

    // Xcode 27 / iOS 27 SDK 将 WKOpenPanelParameters 标为 iOS 18.4+，
    // 低版本系统退回 WKWebView 默认的文件选择行为。
    @available(iOS 18.4, *)
    func webView(_ webView: WKWebView,
                 runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping ([URL]?) -> Void) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = parameters.allowsMultipleSelection
        picker.delegate = self
        filePickers[ObjectIdentifier(picker)] = completionHandler
        present(picker, animated: true)
    }

    func webViewDidClose(_ webView: WKWebView) {}
}

// MARK: - UIDocumentPickerDelegate

extension WebViewController: UIDocumentPickerDelegate {

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let handler = filePickers.removeValue(forKey: ObjectIdentifier(controller))
        handler?(urls.isEmpty ? nil : urls)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        let handler = filePickers.removeValue(forKey: ObjectIdentifier(controller))
        handler?(nil)
    }
}
