import Foundation

/// 轻量诊断日志：落在 `Documents/Index/diag-native.log`。
///
/// 为什么要有它：iPad 上出现过「消息发出去了、界面只有一行『处理附件』、始终没有回答」——
/// 这种情况要么是请求根本没发出去，要么是接口收了不吭声，光看界面分不清。
/// 页面侧的日志（`diag` 命令）会转发到这里，所以即使 WebContent 进程被系统回收，
/// 出事前的现场也还在原生这边；用户导出诊断日志时，两端日志会合并成同一个 txt。
final class DiagLog {

    static let shared = DiagLog()

    /// 文件上限：超过就砍掉前一半，只留最近的现场
    private let maxBytes = 512 * 1024

    private let queue = DispatchQueue(label: "cn.comate.index.diag", qos: .utility)
    private let url: URL?
    private let stampFormat: DateFormatter
    private let stampLock = NSLock()

    private init() {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        stampFormat = f

        let fm = FileManager.default
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
            url = nil
            return
        }
        let dir = docs.appendingPathComponent("Index", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("diag-native.log")
    }

    // MARK: - 写

    /// 时间戳（DateFormatter 不是线程安全的，这里加锁）
    private func stamp() -> String {
        stampLock.lock()
        defer { stampLock.unlock() }
        return stampFormat.string(from: Date())
    }

    /// 追加一行（线程安全、异步写盘，不阻塞调用方）
    func add(_ text: String) {
        let line = stamp() + " " + text + "\n"
        queue.async { [weak self] in
            guard let self = self, let url = self.url,
                  let data = line.data(using: .utf8) else { return }
            self.trimIfNeeded(url)
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(data)
                handle.closeFile()
            } else {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func trimIfNeeded(_ fileURL: URL) {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
              let size = attrs[.size] as? Int, size > maxBytes,
              let data = try? Data(contentsOf: fileURL) else { return }
        let keep = data.suffix(maxBytes / 2)
        try? Data(keep).write(to: fileURL, options: .atomic)
    }

    // MARK: - 读

    /// 取最近的日志文本（导出时调用；会先等排队的写入落盘）
    func snapshot(maxChars: Int = 400_000) -> String {
        var text = ""
        queue.sync {
            guard let url = self.url, let data = try? Data(contentsOf: url) else { return }
            let slice = data.count > maxChars ? data.suffix(maxChars) : data
            text = String(data: Data(slice), encoding: .utf8) ?? ""
        }
        return text
    }

    /// 清空日志文件（诊断结束后手动清理用）
    func clear() {
        queue.async { [weak self] in
            guard let self = self, let url = self.url else { return }
            try? FileManager.default.removeItem(at: url)
        }
    }
}
