import Foundation
import CoreFoundation
import UIKit
import WebKit

/// 与 JS 端 `NativeChat` 对应的原生实现。
///
/// JS 通过 `window.webkit.messageHandlers.index.postMessage({cmd, args})` 发起调用，
/// 原生通过 `evaluateJavaScript` 回调下列全局函数（与 Android 版完全同名）：
/// - `window.__nativeChunk(id, delta, reasoning)`
/// - `window.__nativeUsage(id, prompt, completion, total)`
/// - `window.__nativeDone(id)`
/// - `window.__nativeError(id, msg)`
/// - `window.__nativeTest(id, ok, model, err)`
final class ChatClient: NSObject {

    static let shared = ChatClient()

    private static let userAgent: String = {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.6.1"
        return "Mozilla/5.0 (iPad; CPU OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) IndexPad/\(v)"
    }()

    private var session: URLSession!
    private let lock = NSLock()
    private var states: [Int: StreamState] = [:]          // taskIdentifier -> 状态
    private var tasksById: [String: URLSessionDataTask] = [:]  // 请求 id -> 任务
    private var flushTimer: Timer?

    weak var webView: WKWebView?

    private var bgTask: UIBackgroundTaskIdentifier = .invalid

    // MARK: - 状态

    /// 单次请求里允许逐级去掉的参数（接口不认时降级重试）
    struct RequestFlags {
        var usage = true
        var thinking = true
        var tools = true
    }

    private final class StreamState {
        let reqId: String
        /// 能力记忆的键（接口主机 + 模型）与本轮用户开关，收尾时用于回写
        var capKey = ""
        var userThink = true
        var capThink = true
        var buffer = Data()
        var pendingDelta = ""
        var pendingReason = ""
        var httpStatus = 0
        var errorBody = ""
        var fatalError: String?
        /// 诊断用：发出时间 / 首个字节时间 / 累计字节数
        let startedAt = Date()
        var firstByteAt: Date?
        var bytes = 0
        /// 已解析出的正文字符数（含思考），用来发现「HTTP 200 但什么都没吐」
        var chars = 0
        /// 真正通过 __nativeChunk 送到页面的字符数（1.6.7 新增）。
        /// 判空必须用这个而不是 chars：只回 tool_calls 时 chars 是 0，但页面拿到了工具调用；
        /// 上游只吐 role / finish_reason / usage 时两端都是 0 —— 统一按「页面实际收到多少」判定。
        var emittedChars = 0
        /// 最近 1KB 原始流：空响应时把服务端到底发了什么带进日志
        var rawTail = Data()
        var flags = RequestFlags()
        var retry: ((RequestFlags) -> Void)?
        /// 流式 tool_calls：按 index 拼 name / arguments
        var toolCalls: [Int: (name: String, args: String)] = [:]

        init(reqId: String) { self.reqId = reqId }
    }

    private override init() {
        super.init()
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 300
        cfg.timeoutIntervalForResource = 900
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpShouldUsePipelining = false
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }

    /// 不带 delegate 的会话：这类一次性请求只走 completionHandler，
    /// 有 delegate 的 session 在实现了 didReceive data 之后，completion 里的 data 可能是空的。
    private lazy var plainSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 60
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: cfg)
    }()

    // MARK: - 对外接口

    /// 发起流式对话
    func chat(reqId: String, payloadJSON: String) {
        guard let data = payloadJSON.data(using: .utf8),
              let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            emitError(reqId, "请求数据解析失败")
            return
        }

        let baseUrl = (payload["base_url"] as? String) ?? ""
        let apiKey = (payload["api_key"] as? String) ?? ""
        let model = (payload["model"] as? String) ?? ""
        let systemPrompt = (payload["system_prompt"] as? String) ?? ""
        let temperature = (payload["temperature"] as? Double) ?? 0.7
        let messages = (payload["messages"] as? [[String: Any]]) ?? []
        let tools = (payload["tools"] as? [[String: Any]]) ?? []
        // 页面上的「请求时开启推理」开关（1.3.7）
        let wantThinking = (payload["thinking"] as? Bool) ?? true
        // 图片自检的实测请求会带一个小上限：只为验证「这张图读不读得到」，不必花大 token
        let maxTokens = (payload["max_tokens"] as? Int) ?? 0

        // 上次学到的「这家接口不认哪些字段」：直接从被剔除的状态起跑，省掉那次 400
        let caps = (payload["caps"] as? [String: Any]) ?? [:]
        let capKey = Self.capKey(baseUrl: baseUrl, model: model)
        var initial = RequestFlags()
        if let v = caps["tools"] as? Bool { initial.tools = v }
        if let v = caps["usage"] as? Bool { initial.usage = v }
        var capThink = true
        if let v = caps["thinking"] as? Bool { capThink = v }
        initial.thinking = capThink && wantThinking
        var remembered: [String] = []
        if !initial.tools { remembered.append("tools") }
        if !initial.usage { remembered.append("stream_options") }
        if !capThink { remembered.append("推理开关") }
        if !remembered.isEmpty {
            emitTrace(reqId, "沿用上次记忆，本次直接不带 " + remembered.joined(separator: " / "))
        }

        // 诊断：图片到底有没有进入请求体（这一步在 iPad 上最容易出问题）
        var imageCount = 0
        var imageChars = 0
        for m in messages {
            guard let parts = m["content"] as? [[String: Any]] else { continue }
            for p in parts where (p["type"] as? String) == "image_url" {
                imageCount += 1
                imageChars += ((p["image_url"] as? [String: Any])?["url"] as? String)?.count ?? 0
            }
        }
        let host = URL(string: normalizeBase(baseUrl))?.host ?? baseUrl
        let toolDesc = tools.isEmpty ? "无" : "\(tools.count) 个"
        let imgDesc = imageCount > 0 ? "（base64 \(imageChars) 字符）" : ""
        DiagLog.shared.add("chat 开始 req=\(reqId) 模型=\(model) 主机=\(host) 消息=\(messages.count) 条"
                           + " 图片=\(imageCount) 张" + imgDesc + " 工具=" + toolDesc)

        let url = normalizeBase(baseUrl)
        // 与 Android 一致：tools / stream_options / thinking 逐个降级重试，最多四轮
        let makeBody: (RequestFlags) -> Data = { [weak self] flags in
            self?.buildBody(model: model, system: systemPrompt, messages: messages,
                            temperature: temperature, tools: tools,
                            flags: flags, wantThinking: wantThinking,
                            maxTokens: maxTokens) ?? Data()
        }
        var start: ((RequestFlags) -> Void)!
        start = { [weak self] flags in
            guard let self = self else { return }
            self.sendStream(reqId: reqId, url: url, apiKey: apiKey,
                            body: makeBody(flags), flags: flags, makeBody: start,
                            capKey: capKey, userThink: wantThinking, capThink: capThink)
        }
        start(initial)
    }

    /// 取消一个正在进行的请求
    func cancel(reqId: String) {
        lock.lock()
        let task = tasksById.removeValue(forKey: reqId)
        if let task = task {
            states.removeValue(forKey: task.taskIdentifier)
        }
        lock.unlock()
        if task != nil { DiagLog.shared.add("用户取消 req=\(reqId)") }
        task?.cancel()
        stopFlushTimerIfIdle()
    }

    /// 测试连接（非流式）
    func test(reqId: String, baseUrl: String, apiKey: String, model: String) {
        guard let url = URL(string: normalizeBase(baseUrl)) else {
            emitTest(reqId, ok: false, model: "", error: "接口地址无效")
            return
        }
        let body: [String: Any] = [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
            "messages": [["role": "user", "content": "hi"]],
            "max_tokens": 8,
            "stream": false
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: []) else {
            emitTest(reqId, ok: false, model: "", error: "请求构造失败")
            return
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = data
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))",
                     forHTTPHeaderField: "Authorization")
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")

        let task = plainSession.dataTask(with: req) { [weak self] data, response, error in
            guard let self = self else { return }
            if let error = error {
                self.emitTest(reqId, ok: false, model: "", error: Self.describe(error))
                return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            if (200..<300).contains(code) {
                var name = ""
                if let d = text.data(using: .utf8),
                   let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
                    name = (obj["model"] as? String) ?? ""
                }
                self.emitTest(reqId, ok: true, model: name, error: "")
            } else {
                self.emitTest(reqId, ok: false, model: "", error: Self.errorMessage(text, code: code))
            }
        }
        task.resume()
    }

    /// 网页抓取（tool `web_fetch` 用）：只支持 http/https，限 512 KB，按 Content-Type 猜编码
    func fetchText(reqId: String, urlString: String) {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            emitText(reqId, ok: false, text: "", error: "地址无效，需要 http 或 https 开头的网址")
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 30
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml,application/json,text/plain;q=0.9,*/*;q=0.8",
                     forHTTPHeaderField: "Accept")

        let task = plainSession.dataTask(with: req) { [weak self] data, response, error in
            guard let self = self else { return }
            if let error = error {
                self.emitText(reqId, ok: false, text: "", error: Self.describe(error))
                return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                let body = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                self.emitText(reqId, ok: false, text: "", error: Self.errorMessage(body, code: code))
                return
            }
            let limited = Data((data ?? Data()).prefix(512 * 1024))
            let charset = Self.charset(from: (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type"))
            let text = String(data: limited, encoding: charset)
                ?? String(data: limited, encoding: .utf8)
                ?? ""
            if text.isEmpty {
                self.emitText(reqId, ok: false, text: "", error: "页面没有返回可读文本（可能是图片、脚本或需要登录）")
                return
            }
            self.emitText(reqId, ok: true, text: text, error: "")
        }
        task.resume()
    }

    /// 生成期间保持后台存活 + 不熄屏
    func setKeepAlive(_ on: Bool) {
        DispatchQueue.main.async { [weak self] in
            UIApplication.shared.isIdleTimerDisabled = on
            guard let self = self else { return }
            if on {
                guard self.bgTask == .invalid else { return }
                self.bgTask = UIApplication.shared.beginBackgroundTask(withName: "cn.comate.index.chat") { [weak self] in
                    self?.endBackground()
                }
            } else {
                self.endBackground()
            }
        }
    }

    /// 缓存占用（JSON 字符串）
    func cacheSizeJSON() -> String {
        let cache = URLCache.shared
        let bytes = cache.currentDiskUsage + cache.currentMemoryUsage
        return "{\"bytes\":\(max(0, bytes))}"
    }

    /// 清理临时缓存（不动 localStorage 里的记录与配置）
    func clearCache(completion: (() -> Void)? = nil) {
        URLCache.shared.removeAllCachedResponses()
        let types = WKWebsiteDataStore.allWebsiteDataTypes().filter {
            $0 != WKWebsiteDataTypeLocalStorage && $0 != WKWebsiteDataTypeIndexedDBDatabases
        }
        WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: .distantPast) {
            DispatchQueue.main.async { completion?() }
        }
    }

    // MARK: - 流式请求

    private func sendStream(reqId: String,
                            url: String,
                            apiKey: String,
                            body: Data,
                            flags: RequestFlags = RequestFlags(),
                            makeBody: ((RequestFlags) -> Void)? = nil,
                            capKey: String = "",
                            userThink: Bool = true,
                            capThink: Bool = true) {
        guard let u = URL(string: url) else {
            emitError(reqId, "接口地址无效")
            return
        }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.httpBody = body
        DiagLog.shared.add("POST \(u.host ?? "") 请求体=\(body.count) 字节"
                           + " flags(tools=\(flags.tools) usage=\(flags.usage) thinking=\(flags.thinking))")
        if body.isEmpty {
            DiagLog.shared.add("警告：请求体为空，JSON 序列化可能失败")
        }
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream, application/json", forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))",
                     forHTTPHeaderField: "Authorization")
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")

        let task = session.dataTask(with: req)

        lock.lock()
        let state = StreamState(reqId: reqId)
        state.flags = flags
        state.retry = makeBody
        state.capKey = capKey
        state.userThink = userThink
        state.capThink = capThink
        states[task.taskIdentifier] = state
        tasksById[reqId] = task
        lock.unlock()

        startFlushTimer()
        task.resume()
    }

    private func buildBody(model: String,
                           system: String,
                           messages: [[String: Any]],
                           temperature: Double,
                           tools: [[String: Any]],
                           flags: RequestFlags,
                           wantThinking: Bool,
                           maxTokens: Int = 0) -> Data {
        var out: [[String: Any]] = []
        let sys = system.trimmingCharacters(in: .whitespacesAndNewlines)
        if !sys.isEmpty {
            out.append(["role": "system", "content": sys])
        }
        for m in messages {
            var item: [String: Any] = [:]
            let role = (m["role"] as? String) ?? "user"
            item["role"] = role
            // 多模态：content 为数组时原样透传（文本 + image_url）
            if let arr = m["content"] as? [[String: Any]] {
                item["content"] = arr
            } else if let s = m["content"] as? String {
                item["content"] = s
            } else {
                item["content"] = ""
            }
            // function calling：assistant 的 tool_calls、tool 的结果回填
            if let tcs = m["tool_calls"] as? [[String: Any]], !tcs.isEmpty {
                item["tool_calls"] = tcs
            }
            if let tcid = m["tool_call_id"] as? String, !tcid.isEmpty {
                item["tool_call_id"] = tcid
            }
            if role == "tool", let name = m["name"] as? String, !name.isEmpty {
                item["name"] = name
            }
            out.append(item)
        }

        var body: [String: Any] = [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
            "messages": out,
            "stream": true,
            "temperature": temperature
        ]
        if wantThinking && flags.thinking {
            Self.applyThinking(&body, model: model)
        }
        if maxTokens > 0 {
            body["max_tokens"] = maxTokens
        }
        if flags.usage {
            body["stream_options"] = ["include_usage": true]
        }
        if flags.tools && !tools.isEmpty {
            body["tools"] = tools
            body["tool_choice"] = "auto"
        }
        return (try? JSONSerialization.data(withJSONObject: body, options: [])) ?? Data()
    }

    /// 各厂商的推理开关字段不一样，按模型名挑一个塞进请求体（与 Android `applyThinking` 一致）
    private static func applyThinking(_ body: inout [String: Any], model: String) {
        let m = model.lowercased()
        // 模型自带推理的不加
        if m.contains("reasoner") || m.contains("thinking") || m.contains("deepseek")
            || m.hasPrefix("o1") || m.hasPrefix("o3") || m.hasPrefix("o4") || m.contains("qwq") {
            return
        }
        if m.contains("gpt-5") || m.contains("gpt5") || m.contains("gemini") {
            body["reasoning_effort"] = "medium"
            return
        }
        if m.contains("claude") || m.contains("anthropic") {
            body["thinking"] = ["type": "enabled", "budget_tokens": 2048]
            return
        }
        if m.contains("glm") || m.contains("chatglm") || m.contains("zhipu")
            || m.contains("kimi") || m.contains("moonshot")
            || m.contains("doubao") || m.contains("seed") || m.contains("ark")
            || m.contains("hunyuan") || m.contains("step") || m.contains("minimax") {
            body["thinking"] = ["type": "enabled"]
            return
        }
        // Qwen / 硅基流动 / vLLM 等走 OpenAI 兼容扩展
        body["enable_thinking"] = true
    }

    private static func badFlag(_ text: String, mentions: [String]) -> Bool {
        let t = text.lowercased()
        let hit = mentions.contains { t.contains($0) }
        let bad = ["not support", "unsupported", "invalid", "unknown", "unrecognized",
                   "unexpected", "extra", "400"].contains { t.contains($0) }
        return hit && bad
    }

    private static func toolsUnsupported(_ text: String) -> Bool {
        badFlag(text, mentions: ["tools", "tool_choice", "function calling", "functions"])
    }

    private static func thinkingUnsupported(_ text: String) -> Bool {
        badFlag(text, mentions: ["thinking", "reasoning", "enable_thinking"])
    }

    private static func usageUnsupported(_ text: String) -> Bool {
        let t = text.lowercased()
        return t.contains("stream_option") || t.contains("include_usage")
    }

    // MARK: - 行解析

    private func consume(line: String, state: StreamState) {
        guard line.hasPrefix("data:") else { return }
        let raw = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
        if raw.isEmpty { return }
        if raw == "[DONE]" { return }

        guard let data = raw.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return
        }

        // 服务端在流里返回错误
        if let err = obj["error"], !(err is NSNull) {
            if let dict = err as? [String: Any], let msg = dict["message"] as? String {
                state.fatalError = msg
            } else {
                state.fatalError = "\(err)"
            }
            return
        }

        // 顶层 usage（最后一个 chunk 常见）
        if let usage = obj["usage"] as? [String: Any] {
            emitUsageIfNeeded(state.reqId, usage)
        }

        guard let choices = obj["choices"] as? [[String: Any]], let first = choices.first else { return }

        let deltaDict = (first["delta"] as? [String: Any]) ?? (first["message"] as? [String: Any])
        if let deltaDict = deltaDict {
            let content = (deltaDict["content"] as? String) ?? ""
            let reasoning = (deltaDict["reasoning_content"] as? String)
                ?? (deltaDict["reasoning"] as? String) ?? ""
            accumulateToolCalls(deltaDict["tool_calls"] as? [[String: Any]], state: state)
            if !content.isEmpty || !reasoning.isEmpty {
                // pendingDelta 会被主队列的 flush 读取，统一加锁
                lock.lock()
                state.pendingDelta += content
                state.pendingReason += reasoning
                state.chars += content.count + reasoning.count
                lock.unlock()
            }
        }

        if let usage = first["usage"] as? [String: Any] {
            emitUsageIfNeeded(state.reqId, usage)
        }
    }

    private func emitUsageIfNeeded(_ reqId: String, _ usage: [String: Any]) {
        let prompt = (usage["prompt_tokens"] as? Int) ?? 0
        let completion = (usage["completion_tokens"] as? Int) ?? 0
        let total = (usage["total_tokens"] as? Int) ?? (prompt + completion)
        guard total > 0 else { return }
        emit("window.__nativeUsage(\(jsString(reqId)),\(prompt),\(completion),\(total))")
    }

    // MARK: - 节流刷新（45ms，与 Android 一致）

    private func startFlushTimer() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.flushTimer == nil else { return }
            let timer = Timer(timeInterval: 0.045, repeats: true) { [weak self] _ in
                self?.flushAll()
            }
            RunLoop.main.add(timer, forMode: .common)
            self.flushTimer = timer
        }
    }

    private func stopFlushTimerIfIdle() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            let idle = self.states.isEmpty
            self.lock.unlock()
            guard idle else { return }
            self.flushTimer?.invalidate()
            self.flushTimer = nil
        }
    }

    private func flushAll() {
        lock.lock()
        let all = Array(states.values)
        lock.unlock()
        for state in all {
            flush(state: state)
        }
    }

    private func flush(state: StreamState) {
        lock.lock()
        let delta = state.pendingDelta
        let reason = state.pendingReason
        state.pendingDelta = ""
        state.pendingReason = ""
        if !delta.isEmpty || !reason.isEmpty {
            state.emittedChars += delta.count + reason.count
        }
        lock.unlock()
        guard !delta.isEmpty || !reason.isEmpty else { return }
        emit("window.__nativeChunk(\(jsString(state.reqId)),\(jsString(delta)),\(jsString(reason)))")
    }

    // MARK: - 回调注入

    private func emit(_ js: String) {
        DispatchQueue.main.async { [weak self] in
            self?.webView?.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    private func emitError(_ reqId: String, _ message: String) {
        emit("window.__nativeError(\(jsString(reqId)),\(jsString(message)))")
    }

    private func emitTrace(_ reqId: String, _ text: String, bad: Bool = false) {
        emit("window.__nativeTrace(\(jsString(reqId)),\(jsString(text)),\(bad ? "true" : "false"))")
    }

    /// 流式 tool_calls 按 index 拼 name / arguments（App 只展示，不执行）
    private func accumulateToolCalls(_ calls: [[String: Any]]?, state: StreamState) {
        guard let calls = calls, !calls.isEmpty else { return }
        lock.lock()
        for call in calls {
            let idx = (call["index"] as? Int) ?? 0
            var entry = state.toolCalls[idx] ?? (name: "", args: "")
            if let fn = call["function"] as? [String: Any] {
                if let n = fn["name"] as? String, !n.isEmpty { entry.name = n }
                if let a = fn["arguments"] as? String { entry.args += a }
            }
            state.toolCalls[idx] = entry
        }
        lock.unlock()
    }

    private func emitToolCalls(_ state: StreamState) {
        lock.lock()
        let entries = state.toolCalls.keys.sorted().compactMap { state.toolCalls[$0] }
        state.toolCalls.removeAll()
        lock.unlock()
        guard !entries.isEmpty else { return }
        let arr: [[String: Any]] = entries.map { (entry: (name: String, args: String)) -> [String: Any] in
            return ["name": entry.name, "args": entry.args]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: arr),
              let json = String(data: data, encoding: .utf8) else { return }
        emit("window.__nativeTools(\(jsString(state.reqId)),\(json))")
    }

    private func emitDone(_ reqId: String) {
        emit("window.__nativeDone(\(jsString(reqId)))")
    }

    /// 回写接口能力：tools / usage 用最终值；thinking 只在用户开着时才采信接口结论
    private func emitCaps(_ state: StreamState) {
        guard !state.capKey.isEmpty else { return }
        let think = state.userThink ? state.flags.thinking : state.capThink
        let payload: [String: Any] = [
            "key": state.capKey,
            "tools": state.flags.tools,
            "usage": state.flags.usage,
            "thinking": think
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: []),
              let json = String(data: data, encoding: .utf8) else { return }
        emit("window.__nativeCaps(\(jsString(state.reqId)),\(json))")
    }

    /// 记忆键：接口主机名 + 模型名（与 Android `capKey`、页面 `capsKey` 保持一致）
    static func capKey(baseUrl: String, model: String) -> String {
        var host = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = host.range(of: "://") { host = String(host[r.upperBound...]) }
        if let i = host.firstIndex(of: "/") { host = String(host[..<i]) }
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return (host + "|" + m).lowercased()
    }

    private func emitText(_ reqId: String, ok: Bool, text: String, error: String) {
        emit("window.__nativeText(\(jsString(reqId)),\(ok ? "true" : "false"),\(jsString(text)),\(jsString(error)))")
    }

    /// Content-Type 里的 charset → String.Encoding；认得 GBK/GB18030，其余按 UTF-8
    private static func charset(from contentType: String?) -> String.Encoding {
        guard let ct = contentType?.lowercased() else { return .utf8 }
        if ct.contains("gb18030") || ct.contains("gbk") || ct.contains("gb2312") {
            let cf = CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            return String.Encoding(rawValue: cf)
        }
        if ct.contains("big5") {
            let cf = CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.big5.rawValue))
            return String.Encoding(rawValue: cf)
        }
        return .utf8
    }

    private func emitTest(_ reqId: String, ok: Bool, model: String, error: String) {
        emit("window.__nativeTest(\(jsString(reqId)),\(ok ? "true" : "false"),\(jsString(model)),\(jsString(error)))")
    }

    private func endBackground() {
        guard bgTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(bgTask)
        bgTask = .invalid
    }

    // MARK: - 工具

    private func jsString(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed),
              let text = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return text
    }

    private func normalizeBase(_ base: String) -> String {
        var b = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while b.hasSuffix("/") { b.removeLast() }
        if b.isEmpty { b = "https://api.openai.com/v1" }
        if b.hasSuffix("/chat/completions") { return b }
        return b + "/chat/completions"
    }

    private static func errorMessage(_ raw: String, code: Int) -> String {
        guard !raw.isEmpty else { return "HTTP \(code)" }
        if let data = raw.data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            if let err = obj["error"] as? [String: Any], let m = err["message"] as? String, !m.isEmpty {
                return "HTTP \(code) · \(m)"
            }
            if let m = obj["message"] as? String, !m.isEmpty {
                return "HTTP \(code) · \(m)"
            }
        }
        let text = raw.count > 300 ? String(raw.prefix(300)) : raw
        return "HTTP \(code) · \(text)"
    }

    private static func describe(_ error: Error) -> String {
        let ns = error as NSError
        switch ns.code {
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
            return "域名解析失败，检查网络或接口地址"
        case NSURLErrorTimedOut:
            return "连接超时，接口地址可能不通"
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted:
            return "SSL 证书校验失败"
        case NSURLErrorCancelled:
            return "已取消"
        default:
            let msg = ns.localizedDescription
            return msg.isEmpty ? "网络请求失败（\(ns.code)）" : msg
        }
    }
}

// MARK: - URLSessionDataDelegate

extension ChatClient: URLSessionDataDelegate {

    func urlSession(_ session: URLSession,
                    dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        lock.lock()
        let state = states[dataTask.taskIdentifier]
        if let state = state {
            state.httpStatus = (response as? HTTPURLResponse)?.statusCode ?? 0
        }
        lock.unlock()
        if let state = state {
            let type = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? ""
            DiagLog.shared.add("响应 req=\(state.reqId) status=\(state.httpStatus) type=\(type)")
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        let state = states[dataTask.taskIdentifier]
        lock.unlock()
        guard let state = state else { return }
        if state.firstByteAt == nil {
            state.firstByteAt = Date()
            let ms = Int(Date().timeIntervalSince(state.startedAt) * 1000)
            DiagLog.shared.add("首个字节 req=\(state.reqId) 耗时 \(ms)ms")
        }
        state.bytes += data.count
        // 留最近 1KB 原始流：空响应时它是唯一能说明「服务端到底发了什么」的证据
        state.rawTail.append(data)
        if state.rawTail.count > 1024 {
            state.rawTail.removeFirst(state.rawTail.count - 1024)
        }

        // 非 2xx：先攒起来，结束时统一作为错误信息返回
        if state.httpStatus != 0 && !(200..<300).contains(state.httpStatus) {
            if let text = String(data: data, encoding: .utf8) {
                state.errorBody += text
            }
            return
        }

        state.buffer.append(data)
        while let newline = state.buffer.firstIndex(of: 0x0A) {
            let lineData = state.buffer.subdata(in: state.buffer.startIndex..<newline)
            state.buffer.removeSubrange(state.buffer.startIndex...newline)
            guard var line = String(data: lineData, encoding: .utf8) else { continue }
            if line.hasSuffix("\r") { line.removeLast() }
            consume(line: line, state: state)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let state = states.removeValue(forKey: task.taskIdentifier)
        if let state = state {
            tasksById.removeValue(forKey: state.reqId)
        }
        lock.unlock()

        guard let state = state else { return }

        let ms = Int(Date().timeIntervalSince(state.startedAt) * 1000)
        let firstMs = state.firstByteAt.map { Int($0.timeIntervalSince(state.startedAt) * 1000) } ?? -1
        let firstDesc = firstMs < 0 ? "无（未收到任何内容）" : "\(firstMs)ms"
        // 流已结束但缓冲区里还剩没换行的残行：原来直接丢掉。
        // 服务端最后一个 data: 不带 \n 时，那一段就是整轮唯一的正文 —— 必须补解析一次。
        var residualBytes = 0
        if state.httpStatus == 0 || (200..<300).contains(state.httpStatus) {
            let rest = state.buffer
            residualBytes = rest.count
            state.buffer = Data()
            if !rest.isEmpty,
               let line = String(data: rest, encoding: .utf8)?
                   .trimmingCharacters(in: .whitespacesAndNewlines), !line.isEmpty {
                DiagLog.shared.add("收尾残行 req=\(state.reqId) \(rest.count) 字节，补解析一次")
                consume(line: line, state: state)
            }
        }
        // 判空依据要在同一时刻取：pendingLeft 取 flush 之前的（那时才是真正的「还没送出去」），
        // 其余取 flush 之后的（那才是页面最终能收到的）。
        lock.lock()
        let pendingLeft = state.pendingDelta.count + state.pendingReason.count
        lock.unlock()
        // 先把节流队列里的尾巴真的送给页面，再取快照 —— 否则「正常」这一行会少算最后一批
        flush(state: state)
        lock.lock()
        let parsedChars = state.chars
        let emittedChars = state.emittedChars
        let toolCount = state.toolCalls.count
        let bufferLeft = residualBytes   // 结尾没换行、已补解析的字节数
        let rawTail = String(data: state.rawTail.suffix(300), encoding: .utf8) ?? ""
        lock.unlock()
        func logEnd(_ result: String) {
            DiagLog.shared.add("结束 req=\(state.reqId) \(result) 状态=\(state.httpStatus)"
                               + " 总耗时=\(ms)ms 首字节=" + firstDesc
                               + " 收到=\(state.bytes) 字节"
                               + " chars=\(parsedChars) emitted=\(emittedChars)"
                               + " tools=\(toolCount) pending 剩余=\(pendingLeft) 未成行=\(bufferLeft)B")
        }

        // 取消
        if let error = error as NSError?, error.code == NSURLErrorCancelled {
            logEnd("已取消")
            stopFlushTimerIfIdle()
            return
        }
        // 网络错误
        if let error = error {
            flush(state: state)
            logEnd("网络错误：" + Self.describe(error))
            emitError(state.reqId, Self.describe(error))
            stopFlushTimerIfIdle()
            return
        }
        // HTTP 状态异常：tools → thinking → stream_options 逐个去掉重试
        if state.httpStatus != 0 && !(200..<300).contains(state.httpStatus) {
            let message = Self.errorMessage(state.errorBody, code: state.httpStatus)
            let raw = state.errorBody.isEmpty ? message : state.errorBody
            var flags = state.flags
            if flags.tools && Self.toolsUnsupported(raw) {
                flags.tools = false
                logEnd("HTTP 异常，降级去掉 tools 重试")
                emitTrace(state.reqId, "接口不支持工具调用参数，已去掉 tools 重试")
                state.retry?(flags)
                stopFlushTimerIfIdle()
                return
            }
            if flags.thinking && Self.thinkingUnsupported(raw) {
                flags.thinking = false
                logEnd("HTTP 异常，降级去掉推理开关重试")
                emitTrace(state.reqId, "接口不认推理开关，已自动去掉重试")
                state.retry?(flags)
                stopFlushTimerIfIdle()
                return
            }
            if flags.usage && Self.usageUnsupported(raw) {
                flags.usage = false
                logEnd("HTTP 异常，降级去掉 stream_options 重试")
                emitTrace(state.reqId, "接口不认 token 用量扩展，已自动去掉并重试")
                state.retry?(flags)
                stopFlushTimerIfIdle()
                return
            }
            logEnd("HTTP 异常：" + message)
            emitError(state.reqId, message)
            stopFlushTimerIfIdle()
            return
        }
        // 流内错误
        if let fatal = state.fatalError {
            logEnd("流内错误：" + fatal)
            emitError(state.reqId, fatal)
            stopFlushTimerIfIdle()
            return
        }

        // 2xx 但页面一个字都没收到（1.6.7 改口径）。
        // 原来用 state.chars 判定，而它统计的是「解析到的字符」：
        //   · 上游只发 role / finish_reason / usage 时 chars 也是 0；
        //   · 只发 tool_calls 时 chars 是 0，但页面其实拿到了工具调用，不算空。
        // 两种被混在一起，于是同轮出现两条互斥记录：原生「结束 正常」、页面「chunk 0 · 正文 0 字」。
        if emittedChars == 0 && toolCount == 0 {
            let hint = state.bytes == 0
                ? "接口没有任何返回（连接被服务端关闭）"
                : "接口返回了 \(state.bytes) 字节，但没有解析出正文"
            // 把服务端原样发了什么留在日志里 —— 一次就能确认是网关、是空壳 SSE，还是只发 usage
            DiagLog.shared.add("空响应原始流 req=\(state.reqId) pending=\(pendingLeft) 字符"
                               + " 未成行=\(bufferLeft)B raw="
                               + (rawTail.isEmpty ? "(空)" : rawTail
                                    .replacingOccurrences(of: "\r", with: "\\r")
                                    .replacingOccurrences(of: "\n", with: "\\n")))
            logEnd("空响应：" + hint)
            emitError(state.reqId, hint + "。可先试：新建对话、去掉图片重发，或换一个模型。")
            stopFlushTimerIfIdle()
            return
        }
        // 只回了工具调用、没有正文：不是空响应，工具要照常交给页面执行
        if emittedChars == 0 {
            logEnd("只回了工具调用（无正文）：tools=\(toolCount)")
            emitToolCalls(state)
            emitCaps(state)
            emitDone(state.reqId)
            stopFlushTimerIfIdle()
            return
        }
        logEnd("正常")
        emitToolCalls(state)
        // 本轮成功：把最终字段状态回给页面存起来（失败不记，避免把偶发故障固化）
        emitCaps(state)
        emitDone(state.reqId)
        stopFlushTimerIfIdle()
    }
}
