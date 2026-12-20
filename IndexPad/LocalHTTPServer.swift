import Foundation
import Network

/// 极简本地 HTTP 服务器：从 App 包的 web/ 目录提供静态资源。
///
/// 为什么不用 `loadFileURL` 或自定义 scheme：
/// - `file://` 与自定义 scheme 都不是安全上下文（secure context），`crypto.subtle`、`
///   navigator.clipboard` 会不可用；
/// - 而 `http://127.0.0.1:<port>` 被视为安全上下文，`localStorage` 也正常持久化，
///   这样前端代码与 Android 版（appassets.androidplatform.net）行为完全一致。
final class LocalHTTPServer {

    static let shared = LocalHTTPServer()

    private let queue = DispatchQueue(label: "cn.comate.index.http", qos: .userInitiated)
    private var listener: NWListener?
    private let webRoot: URL
    private(set) var port: UInt16 = 0

    /// 固定端口（必须固定，见下方说明）。
    ///
    /// WKWebView 的 localStorage / IndexedDB 按「scheme://host:port」这个三元组隔离存储。
    /// 早期版本用 `.any` 让系统随机分配端口，于是每次冷启动都是
    /// `http://127.0.0.1:53412`、`http://127.0.0.1:60127` …… 一个全新源，
    /// 上一轮写入的配置、会话记录、草稿全部读不到，表现为「重开 App 后模型配置和历史都没了」。
    /// 这里改为一组固定的高段端口（优先 47821），端口不变 → 源不变 → 数据一直在。
    private static let candidatePorts: [UInt16] = [47821, 47822, 47823, 47824, 47825]

    private init() {
        var root = Bundle.main.resourceURL ?? Bundle.main.bundleURL
        root.appendPathComponent("web", isDirectory: true)
        webRoot = root
    }

    /// 启动监听并等待就绪；成功返回端口号，失败返回 nil
    @discardableResult
    func start() -> UInt16? {
        if port > 0 { return port }

        // 1) 依次尝试固定端口，保证每次启动都落在同一个源上
        for candidate in Self.candidatePorts {
            if let p = bind(to: candidate) {
                port = p
                return p
            }
        }

        // 2) 固定端口全被占用（极少见：上一次的监听尚未释放，或其他进程抢用）。
        //    短暂等待后重试一轮，避免误退到随机端口而丢失存储连续性。
        Thread.sleep(forTimeInterval: 0.3)
        for candidate in Self.candidatePorts {
            if let p = bind(to: candidate) {
                port = p
                return p
            }
        }

        // 3) 兜底：仍然失败时退回系统随机端口。此时源会变化，
        //    配置与会话读不到（但旧数据不会被覆盖，等下次固定端口可用时即恢复）。
        if let p = bind(to: nil) {
            port = p
            return p
        }
        return nil
    }

    /// 在指定端口上绑定监听；`target` 为 nil 时由系统随机分配
    private func bind(to target: UInt16?) -> UInt16? {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true

        let nwPort: NWEndpoint.Port
        if let target = target {
            guard let p = NWEndpoint.Port(rawValue: target) else { return nil }
            nwPort = p
        } else {
            nwPort = .any
        }

        guard let l = try? NWListener(using: params, on: nwPort) else { return nil }
        l.newConnectionHandler = { [weak self] conn in
            self?.accept(conn)
        }

        let sem = DispatchSemaphore(value: 0)
        let box = PortBox()
        l.stateUpdateHandler = { state in
            switch state {
            case .ready:
                box.value = l.port?.rawValue
                sem.signal()
            case .failed, .cancelled:
                sem.signal()
            default:
                break
            }
        }

        l.start(queue: queue)
        _ = sem.wait(timeout: .now() + 3)

        guard let boundPort = box.value, boundPort > 0 else {
            l.cancel()
            return nil
        }
        // 成功时保留监听；替换前先释放旧实例
        listener?.cancel()
        listener = l
        DiagLog.shared.add("[原生] 本地服务监听 \(target == nil ? "随机端口（存储源变化）" : "固定端口") \(boundPort)")
        return boundPort
    }

    /// 供 stateUpdateHandler 闭包写回端口号的容器（避免闭包捕获 var 的并发告警）
    private final class PortBox {
        var value: UInt16?
    }

    func stop() {
        listener?.cancel()
        listener = nil
        port = 0
    }

    // MARK: - 连接处理

    private func accept(_ conn: NWConnection) {
        conn.start(queue: queue)
        readHeader(conn, buffer: Data())
    }

    private func readHeader(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, isComplete, error in
            guard let self = self else { conn.cancel(); return }
            var buf = buffer
            if let data = data, !data.isEmpty { buf.append(data) }

            if let range = buf.range(of: Data([13, 10, 13, 10])) {
                let head = String(data: buf.subdata(in: buf.startIndex..<range.lowerBound), encoding: .utf8) ?? ""
                self.respond(conn, head: head)
                return
            }
            if isComplete || error != nil || buf.count > (1 << 20) {
                conn.cancel()
                return
            }
            self.readHeader(conn, buffer: buf)
        }
    }

    private func respond(_ conn: NWConnection, head: String) {
        let firstLine = head.components(separatedBy: "\r\n").first ?? ""
        let parts = firstLine.components(separatedBy: " ")
        guard parts.count >= 2 else {
            conn.cancel()
            return
        }

        var path = parts[1]
        if let q = path.firstIndex(of: "?") {
            path = String(path[path.startIndex..<q])
        }
        path = path.removingPercentEncoding ?? path
        if path.isEmpty || path == "/" { path = "/index.html" }

        let rel = String(path.drop { $0 == "/" })
        let root = webRoot.standardizedFileURL
        let fileURL = root.appendingPathComponent(rel).standardizedFileURL

        guard fileURL.path.hasPrefix(root.path),
              let body = try? Data(contentsOf: fileURL) else {
            send(conn, status: "404 Not Found", contentType: "text/plain; charset=utf-8",
                 body: Data("Not Found".utf8))
            return
        }
        send(conn, status: "200 OK", contentType: Self.mimeType(for: rel), body: body)
    }

    private func send(_ conn: NWConnection, status: String, contentType: String, body: Data) {
        var head = "HTTP/1.1 \(status)\r\n"
        head += "Content-Type: \(contentType)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Cache-Control: no-store\r\n"
        head += "Connection: close\r\n\r\n"

        var out = Data(head.utf8)
        out.append(body)
        conn.send(content: out, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }

    private static func mimeType(for path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs":   return "text/javascript; charset=utf-8"
        case "css":         return "text/css; charset=utf-8"
        case "json":        return "application/json; charset=utf-8"
        case "svg":         return "image/svg+xml"
        case "png":         return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif":         return "image/gif"
        case "woff2":       return "font/woff2"
        case "woff":        return "font/woff"
        case "ttf":         return "font/ttf"
        case "wasm":        return "application/wasm"
        case "ico":         return "image/x-icon"
        default:            return "application/octet-stream"
        }
    }
}
