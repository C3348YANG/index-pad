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

    private init() {
        var root = Bundle.main.resourceURL ?? Bundle.main.bundleURL
        root.appendPathComponent("web", isDirectory: true)
        webRoot = root
    }

    /// 启动监听并等待就绪；成功返回端口号，失败返回 nil
    @discardableResult
    func start() -> UInt16? {
        if port > 0 { return port }

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true

        guard let l = try? NWListener(using: params, on: .any) else { return nil }
        l.newConnectionHandler = { [weak self] conn in
            self?.accept(conn)
        }

        let sem = DispatchSemaphore(value: 0)
        var bound: UInt16?
        l.stateUpdateHandler = { state in
            switch state {
            case .ready:
                bound = l.port?.rawValue
                sem.signal()
            case .failed, .cancelled:
                sem.signal()
            default:
                break
            }
        }

        listener = l
        l.start(queue: queue)
        _ = sem.wait(timeout: .now() + 5)
        port = bound ?? 0
        return port > 0 ? port : nil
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
