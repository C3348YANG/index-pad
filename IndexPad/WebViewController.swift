import UIKit
import WebKit
import UniformTypeIdentifiers
import PhotosUI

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

    /// 系统内存吃紧：先让页面自己瘦身（压小思考区 DOM、放掉放大图），
    /// 尽量赶在 WebContent 被系统回收之前把内存降下来。
    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        DiagLog.shared.add("[原生] 收到内存告警")
        webView?.evaluateJavaScript("window.__lowMemory && window.__lowMemory()", completionHandler: nil)
    }

    override var prefersStatusBarHidden: Bool { false }
    /// 状态栏文字颜色跟随页面主题：1.6.0 起默认浅色底，白字会看不见。
    /// 页面切换明暗时通过 window.index.postMessage({cmd:"statusBarDark"}) 通知。
    private var pageIsLight = true
    override var preferredStatusBarStyle: UIStatusBarStyle {
        pageIsLight ? .darkContent : .lightContent
    }
    func setPageLight(_ light: Bool) {
        guard pageIsLight != light else { return }
        pageIsLight = light
        setNeedsStatusBarAppearanceUpdate()
    }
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

    /// 网页进程被系统回收后的重载计数（60 秒内最多重载 3 次，避免死循环）
    private var crashReloads: [Date] = []

    fileprivate func reloadAfterCrash() {
        DiagLog.shared.add("[原生] WebContent 被系统回收，准备重载页面")
        let now = Date()
        crashReloads = crashReloads.filter { now.timeIntervalSince($0) < 60 }
        guard crashReloads.count < 3 else {
            showFatal("页面被系统反复回收，请先关掉其他占用内存的 App，再重新打开 Index")
            return
        }
        crashReloads.append(now)
        loadApp()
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
        injectSigningInfo()
        webView.evaluateJavaScript("window.__nativeResume && window.__nativeResume()", completionHandler: nil)
    }

    // MARK: - 签名有效期（读 embedded.mobileprovision 的 ExpirationDate）

    fileprivate func injectSigningInfo() {
        guard let webView = webView else { return }
        let script = "window.__iosSigning = \(signingInfoJSON()); window.__iosSigningUpdated && window.__iosSigningUpdated();"
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    /// 返回 {"days": 剩余天数, "expires": "yyyy-MM-dd", "team": "..."}；取不到时返回 null
    private func signingInfoJSON() -> String {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let xmlStart = data.range(of: Data("<?xml".utf8)),
              let xmlEnd = data.range(of: Data("</plist>".utf8), options: [], in: xmlStart.lowerBound..<data.count)
        else { return "null" }
        let plistData = data.subdata(in: xmlStart.lowerBound..<xmlEnd.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil),
              let dict = plist as? [String: Any],
              let expiration = dict["ExpirationDate"] as? Date
        else { return "null" }

        let days = Int(ceil(expiration.timeIntervalSinceNow / 86400.0))
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone.current
        let expires = formatter.string(from: expiration)
        let team = dict["TeamName"] as? String ?? ""
        return "{\"days\": \(days), \"expires\": \(jsLiteral(expires)), \"team\": \(jsLiteral(team))}"
    }

    // MARK: - 相册选图（PHPicker：不需要相册权限）

    fileprivate func pickPhotos() {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 0            // 0 表示可多选
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker, animated: true)
    }

    private final class PickedBox {
        var items: [(index: Int, name: String, image: UIImage)] = []
    }

    // MARK: - 选图后的裁剪队列（对应 Android 的 showCropForNext / finishCrop / abortCrop）

    /// 待裁剪的图片队列（表头那张处理完再弹下一张）
    private var cropQueue: [(name: String, image: UIImage)] = []
    private var cropIndex = 0
    private var cropTotal = 0

    fileprivate func startCropFlow(_ images: [(name: String, image: UIImage)]) {
        cropQueue = images
        cropIndex = 0
        cropTotal = images.count
        presentNextCrop()
    }

    private func presentNextCrop() {
        guard !cropQueue.isEmpty else { return }
        // 相册选择器还没完全收起时稍后再试，否则 present 会被丢掉
        if presentedViewController != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.presentNextCrop()
            }
            return
        }
        let item = cropQueue[0]
        let name = item.name
        // 裁剪界面跟着页面当前的深/浅色走（之前写死深色底 + 蓝色主按钮）；
        // 弹之前先向页面读一次 data-theme，读不到就用记下的值
        readPageTheme { [weak self] light in
            guard let self = self, !self.cropQueue.isEmpty else { return }
            self.presentCrop(item: item, name: name, light: light)
        }
    }

    /// 向页面读一次 data-theme，同时同步状态栏样式
    private func readPageTheme(_ done: @escaping (Bool) -> Void) {
        guard let webView = webView else { done(pageIsLight); return }
        var finished = false
        let finish: (Bool) -> Void = { light in
            if finished { return }
            finished = true
            self.setPageLight(light)
            done(light)
        }
        webView.evaluateJavaScript("(document.documentElement.dataset.theme||'light')") { value, _ in
            if let s = value as? String {
                finish(s != "dark")
            } else {
                finish(self.pageIsLight)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            finish(self?.pageIsLight ?? true)
        }
    }

    private func presentCrop(item: (name: String, image: UIImage), name: String, light: Bool) {
        let vc = CropViewController(image: item.image, index: cropIndex, total: cropTotal, light: light)
        vc.onFinish = { [weak self, weak vc] cropped in
            guard let self = self else { return }
            let branch = vc?.branch ?? "done"
            self.dismiss(animated: true) {
                self.encodeAndSend(cropped, name: name, branch: branch)
                if !self.cropQueue.isEmpty { self.cropQueue.removeFirst() }
                self.cropIndex += 1
                self.presentNextCrop()
            }
        }
        vc.onCancel = { [weak self] in
            guard let self = self else { return }
            self.dismiss(animated: true) {
                self.cropQueue.removeAll()
                self.cropIndex = 0
                self.cropTotal = 0
            }
        }
        present(vc, animated: true)
    }

    /// 裁剪（或跳过）后的图压缩并发回页面，然后由调用方继续下一张
    private func encodeAndSend(_ image: UIImage, name: String, branch: String = "done") {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self, let entry = self.encodeEntry(image, name: name, branch: branch) else {
                DiagLog.shared.add("[原生] 图片编码失败 name=\(name) 分支=\(branch)")
                return
            }
            if let d = entry["dataUrl"] as? String {
                let mime = (entry["mime"] as? String) ?? "?"
                DiagLog.shared.add("[原生] 图片编码完成 name=\(name) 分支=\(branch)"
                                   + " 源=\(image.size.width * image.scale)×\(image.size.height * image.scale)"
                                   + " 出=\(entry["width"] ?? 0)×\(entry["height"] ?? 0)"
                                   + " mime=\(mime) 字节=\((entry["size"] as? Int) ?? 0) dataUrl=\(d.count) 字符"
                                   + " 长边档=\(entry["edge"] ?? 0) 质量=\(entry["quality"] ?? 0)"
                                   + " 头部=\(entry["head"] ?? "?") 魔数=\(String(d.prefix(28)))")
            }
            let payload: [[String: Any]] = [entry]
            DispatchQueue.main.async {
                guard let webView = self.webView,
                      let data = try? JSONSerialization.data(withJSONObject: payload),
                      let json = String(data: data, encoding: .utf8) else {
                    self.showAlert("图片读取失败，换个格式再试试")
                    return
                }
                webView.evaluateJavaScript("window.__nativePhotos && window.__nativePhotos(\(json));", completionHandler: nil)
            }
        }
    }

    // MARK: - 图片通道自检（1.6.7）

    /// 回答两个问题，都用真实编码器跑，不另写一套逻辑：
    /// ①「完成裁切」与「跳过裁切」出来的文件格式 / 编码是否不同；
    /// ② 同一张图换成无损 PNG，编码体积差多少（模型读取另由页面实测）。
    /// 结果写进原生日志，并回给页面显示。
    fileprivate func selfCheckImage(name: String, dataUrl: String) {
        guard let image = Self.imageFromDataURL(dataUrl) else {
            DiagLog.shared.add("[自检] 图片解码失败 name=\(name)")
            emitSelfCheck(["ok": false, "error": "图片解码失败"])
            return
        }
        let srcW = image.size.width * image.scale
        let srcH = image.size.height * image.scale
        DiagLog.shared.add("[自检] 开始 name=\(name) 源=\(Int(srcW))×\(Int(srcH))")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let flat = WebViewController.flatten(image)   // 相册取出后统一 scale=1 / orientation=up

            var rows: [[String: Any]] = []
            func row(_ label: String, _ branch: String, _ img: UIImage) {
                guard let e = self.encodeEntry(img, name: name, branch: branch) else {
                    rows.append(["label": label, "branch": branch, "error": "编码失败"])
                    return
                }
                rows.append([
                    "label": label,
                    "branch": branch,
                    "src": e["src"] ?? "?",
                    "mime": e["mime"] ?? "?",
                    "bytes": e["size"] ?? 0,
                    "width": e["width"] ?? 0,
                    "height": e["height"] ?? 0,
                    "edge": e["edge"] ?? 0,
                    "quality": e["quality"] ?? 0,
                    "head": e["head"] ?? "?",
                    "dataUrl": e["dataUrl"] ?? ""
                ])
            }

            row("跳过裁切", "skip", flat)
            row("完成裁切（框=整图）", "done-full", flat)
            // 真裁一次中心 72%，看的是「裁切会不会换格式」，顺带看档位变化
            let fullW = flat.size.width * flat.scale
            let fullH = flat.size.height * flat.scale
            let cw = floor(fullW * 0.72), ch = floor(fullH * 0.72)
            let r = CGRect(x: floor((fullW - cw) / 2), y: floor((fullH - ch) / 2), width: cw, height: ch)
            if let cg = flat.cgImage?.cropping(to: r) {
                row("完成裁切（中心 72%）", "done",
                    UIImage(cgImage: cg, scale: 1, orientation: .up))
            }

            // 无损 PNG 对照：iOS 页面层的 canvasLossless 产出物，用来比较体积与格式
            var pngRow: [String: Any] = ["label": "无损 PNG（对照）", "branch": "lossless",
                                         "src": "png", "mime": "image/png"]
            let budget = 1_800_000
            var pngOut: (Data, CGFloat, CGFloat)?
            for edge in [2200, 1800, 1500, 1200] {
                guard let img = self.whiteBacked(flat, maxSide: CGFloat(edge)),
                      let png = img.pngData() else { continue }
                pngOut = (png, img.size.width * img.scale, img.size.height * img.scale)
                if png.count <= budget { break }
            }
            if let p = pngOut {
                pngRow["bytes"] = p.0.count
                pngRow["width"] = Int(p.1.rounded())
                pngRow["height"] = Int(p.2.rounded())
                pngRow["head"] = Self.hexHead(p.0)
                pngRow["dataUrl"] = "data:image/png;base64," + p.0.base64EncodedString()
            } else {
                pngRow["error"] = "PNG 编码失败"
            }
            rows.append(pngRow)

            // 结论先判：两条裁切分支的 mime 与魔数是否一致
            // 只看 JPEG 行（PNG 是对照组，不参与「裁切分支是否一致」的判定）
            let jpegs = rows.filter { ($0["mime"] as? String) == "image/jpeg" }
            let jpegMimes = Set(jpegs.compactMap { $0["mime"] as? String })
            let jpegHeads = Set(jpegs.compactMap { $0["head"] as? String })
            var verdict = "完成裁切与跳过裁切走同一条编码：JPEG（魔数 " + (jpegHeads.first ?? "?") + "）"
            if jpegs.count < 2 {
                verdict = "JPEG 样本不足，未能比较"
            } else if jpegMimes.count > 1 || jpegHeads.count > 1 {
                verdict = "两条分支编码不一致，需要进一步确认"
            } else {
                verdict += "，格式不受裁切选择影响"
            }

            for r2 in rows {
                let label = (r2["label"] as? String) ?? "?"
                let branch = (r2["branch"] as? String) ?? "?"
                let srcKind = (r2["src"] as? String) ?? "?"
                let mime = (r2["mime"] as? String) ?? "?"
                let sizeText: String
                if let b = r2["bytes"] as? Int { sizeText = "\(b)" }
                else if let e = r2["error"] as? String { sizeText = e }
                else { sizeText = "-" }
                let width = (r2["width"] as? Int) ?? 0
                let height = (r2["height"] as? Int) ?? 0
                let edge = (r2["edge"] as? Int) ?? 0
                let quality = (r2["quality"] as? Double) ?? 0
                let head = (r2["head"] as? String) ?? "?"
                DiagLog.shared.add("[自检] " + label + " 分支=\(branch) 源=\(srcKind)"
                                   + " mime=\(mime) 字节=\(sizeText)"
                                   + " \(width)×\(height)"
                                   + " 长边档=\(edge) 质量=\(quality) 头=\(head)")
            }
            DiagLog.shared.add("[自检] 结论① " + verdict)

            self.emitSelfCheck(["ok": true, "name": name, "verdict": verdict,
                                "srcW": Int(srcW.rounded()), "srcH": Int(srcH.rounded()),
                                "rows": rows])
        }
    }

    /// 从 data URL 还原成 UIImage
    static func imageFromDataURL(_ s: String) -> UIImage? {
        guard let comma = s.firstIndex(of: ",") else { return nil }
        let b64 = String(s[s.index(after: comma)...])
        guard let data = Data(base64Encoded: b64) else { return nil }
        return UIImage(data: data)
    }

    /// 前 12 字节的十六进制：JPEG 应为 FF D8 FF，PNG 应为 89 50 4E 47
    static func hexHead(_ d: Data, count: Int = 12) -> String {
        d.prefix(count).map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    private func emitSelfCheck(_ payload: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.webView?.evaluateJavaScript("window.__selfCheck && window.__selfCheck(\(json));",
                                             completionHandler: nil)
        }
    }

    /// 与 Android 对齐：Android 多数情况把源文件（JPEG）原样发出去；
    /// iOS 拿不到原始文件 Data，这里统一重编码成「白底不透明 JPEG」。
    /// 之前优先 PNG，部分中转/视觉模型收到 PNG 会返回 HTTP 200 但正文为空（token 照扣）。
    private func encodeEntry(_ image: UIImage, name: String, branch: String = "done") -> [String: Any]? {
        let w = image.size.width * image.scale
        let h = image.size.height * image.scale
        guard w > 0, h > 0 else { return nil }

        let budget = 1_800_000
        var chosen: (data: Data, mime: String, w: CGFloat, h: CGFloat)?
        // 实际落在哪一档（1.6.7 起写进日志：自检要能比较两条分支的档位与体积）
        var chosenEdge = 0
        var chosenQuality = 0.0

        outer: for edge in [2200, 1800, 1500, 1200] {
            guard let img = whiteBacked(image, maxSide: CGFloat(edge)) else { continue }
            for q in [0.9, 0.85, 0.8] {
                guard let jpeg = img.jpegData(compressionQuality: q) else { continue }
                chosen = (jpeg, "image/jpeg", img.size.width * img.scale, img.size.height * img.scale)
                chosenEdge = edge
                chosenQuality = q
                if jpeg.count <= budget { break outer }
            }
        }
        guard let picked = chosen else { return nil }
        var entry: [String: Any] = [
            "name": name,
            // 1.6.7：把分支和编码路径一起带给页面，自检才能证明「两个按钮同一种编码」
            "branch": branch,
            "src": "whiteback-jpeg",
            "mime": picked.mime,
            "dataUrl": "data:\(picked.mime);base64," + picked.data.base64EncodedString(),
            "size": picked.data.count,
            "edge": chosenEdge,
            "quality": chosenQuality,
            "head": Self.hexHead(picked.data),
            "width": Int(picked.w.rounded()),
            "height": Int(picked.h.rounded())
        ]
        if let thumb = downscale(image, maxSide: 360),
           let thumbData = thumb.jpegData(compressionQuality: 0.7) {
            entry["thumb"] = "data:image/jpeg;base64," + thumbData.base64EncodedString()
        }
        return entry
    }

    /// 白底不透明缩放：JPEG 没有透明通道，先铺白再画，避免透明区发黑
    private func whiteBacked(_ image: UIImage, maxSide: CGFloat) -> UIImage? {
        let w = image.size.width, h = image.size.height
        guard w > 0, h > 0 else { return nil }
        let ratio = min(1, maxSide / max(w, h))
        let size = CGSize(width: max(1, floor(w * ratio)), height: max(1, floor(h * ratio)))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// 把方向/缩放统一成「scale = 1、orientation = up」，后续裁剪按像素坐标算
    static func flatten(_ image: UIImage) -> UIImage {
        if image.imageOrientation == .up && image.scale == 1 { return image }
        let w = image.size.width * image.scale
        let h = image.size.height * image.scale
        guard w > 0, h > 0 else { return image }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: w, height: h)
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private func downscale(_ image: UIImage, maxSide: CGFloat) -> UIImage? {
        let w = image.size.width, h = image.size.height
        guard w > 0, h > 0 else { return nil }
        let scale = maxSide / max(w, h)
        if scale >= 1 { return image }
        let size = CGSize(width: floor(w * scale), height: floor(h * scale))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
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
        guard var data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters), !data.isEmpty else {
            showAlert("保存失败：内容为空")
            return
        }
        // 导出诊断日志：把原生日志接在页面日志后面，用户只需发一个文件
        if name.hasPrefix("Index-诊断日志") {
            let native = DiagLog.shared.snapshot()
            var tail = "\n\n================ 原生日志（网络层 / 进程 / 内存） ================\n"
            if native.isEmpty {
                tail += "（原生日志为空：本次运行还没有网络请求或异常）\n"
            } else {
                tail += native + "\n"
            }
            if let more = tail.data(using: .utf8) { data.append(more) }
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
        case "fetchText":
            ChatClient.shared.fetchText(reqId: str(0), urlString: str(1))
        case "keepAlive":
            ChatClient.shared.setKeepAlive(bool(0))
        case "clearCache":
            ChatClient.shared.clearCache()
        case "cacheSize":
            break
        case "saveFile":
            saveFileToIndex(name: str(0), mime: str(1), base64: str(2))
        case "pickPhoto":
            pickPhotos()
        case "selfCheckImage":
            // 1.6.7 图片通道自检：用真实编码器比较「完成裁切 / 跳过裁切」与无损 PNG
            selfCheckImage(name: str(0), dataUrl: str(1))
        case "signingInfo":
            injectSigningInfo()
        case "diag":
            // 页面侧的关键事件（发送 / 请求体 / 原生回调 / 错误）转到原生日志落盘
            let extra = str(2)
            DiagLog.shared.add("[页面] " + str(0) + " " + str(1) + (extra.isEmpty ? "" : " | " + extra))
        case "statusBarDark":
            // 页面主题变了：浅色底要深色字，否则状态栏白字看不见
            setPageLight(!bool(0))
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
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let script = "window.__iosCacheSize = \(jsLiteral(json));"
            + " window.__iosVersion = \(jsLiteral(version + " (" + build + ")"));"
            + " window.__crashReloads = \(crashReloads.count);"
        webView.evaluateJavaScript(script, completionHandler: nil)
        // 首页展示签名剩余有效期
        injectSigningInfo()
    }

    /// WebContent 进程被系统回收（iPad 上长思考、内存吃紧时最常见）。
    /// 不处理的话页面会变成一片空白，用户看到的就是「思考到一半直接退出、没有回答」。
    /// 存储都在 localStorage 里，重载后页面会把写了一半的回答标成「被系统中断」。
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        DiagLog.shared.add("[原生] webViewWebContentProcessDidTerminate")
        reloadAfterCrash()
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

// MARK: - PHPickerViewControllerDelegate（系统相册）

extension WebViewController: PHPickerViewControllerDelegate {

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard !results.isEmpty else { return }

        let box = PickedBox()
        let lock = NSLock()
        let group = DispatchGroup()
        let stamp = Int(Date().timeIntervalSince1970)

        for (index, result) in results.enumerated() {
            let provider = result.itemProvider
            guard provider.canLoadObject(ofClass: UIImage.self) else { continue }
            let suggested = provider.suggestedName ?? "photo_\(stamp)_\(index)"
            let lower = suggested.lowercased()
            let name = (lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg")) ? suggested : suggested + ".jpg"
            group.enter()
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                defer { group.leave() }
                guard let image = object as? UIImage else { return }
                // 统一成 scale=1 / orientation=up，裁剪坐标才能直接当像素用
                let flat = WebViewController.flatten(image)
                lock.lock()
                box.items.append((index: index, name: name, image: flat))
                lock.unlock()
            }
        }

        group.notify(queue: .main) { [weak self] in
            guard let self = self else { return }
            let ordered = box.items
                .sorted { $0.index < $1.index }
                .map { (name: $0.name, image: $0.image) }
            guard !ordered.isEmpty else {
                self.showAlert("图片读取失败，换个格式再试试")
                return
            }
            // 逐张弹裁剪框（完成 / 跳过 / 取消），裁完再压缩回传
            self.startCropFlow(ordered)
        }
    }
}
