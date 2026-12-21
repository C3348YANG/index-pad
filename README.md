# Index · iPad 版（1.7.2.R）

基于 **Index 1.6.2**（versionCode 44，Android / WebView 版）的同一份 `index.html` 构建的（iOS 侧多几处：相册选择面板、签名剩余天数、导出合并按钮） **iPad 原生壳**，功能与手机版完全一致，界面按 iPad 做了双形态适配：

| 形态 | 布局 |
| --- | --- |
| **竖屏** | 手机版单列界面（顶栏 + 消息区 + 底部输入框），会话列表以左侧抽屉滑出 |
| **横屏** | 类 DeepSeek 双栏：左侧常驻会话栏（品牌头、新对话、搜索框、按「今天 / 昨天 / 7 天内 / 30 天内 / 更早」分组的会话列表、底部账号与运行时长），右侧主对话区 |

顶栏左侧的汉堡按钮在横屏下变为「折叠 / 展开侧栏」，在竖屏下仍是「打开会话抽屉」。

---

## 一、先看这里：为什么没有直接给你一个 .ipa

> **iOS 应用必须用 Xcode（macOS + iOS SDK）编译，Windows 上无法生成可安装的 ipa。**
> 这不是配置问题，是苹果工具链的硬限制：`ipa` 里的可执行文件是 ARM64 的 Mach-O，只能由 Apple 的 clang + iOS SDK 产出。

所以本目录交付的是**完整、可直接编译的 Xcode 工程**，并附了三条能真正装到 `陈奕昂的 iPad`（iPad Air 11 英寸 M3 / iPadOS 27.2.1）上的路径：

### 路径 A：GitHub Actions 云构建（推荐，无 Mac 也能做）

1. 新建一个 GitHub 仓库，把 `ipad/` 目录整个推上去；
2. 仓库 → **Actions** → 左侧选 **Build iOS IPA** → **Run workflow**；
3. 约 5–8 分钟后，在本次运行页面底部下载 `IndexPad-unsigned-ipa` 产物，得到 `IndexPad-unsigned.ipa`；
4. 用爱思助手自签安装（见下方「路径 C」第 3 步）。

工作流文件：`.github/workflows/build-ios.yml`（`macos-14` + Xcode 15，编译未签名 ipa）。

### 路径 B：Mac 本地构建

```bash
cd ipad
bash build.sh
# 产物：ipad/IndexPad-unsigned.ipa
```

依赖：Xcode 15+、XcodeGen（`brew install xcodegen`，脚本会自动装）。

### 路径 C：爱思助手有线安装（拿到 ipa 后）

1. iPad 用数据线连电脑，打开爱思助手，等待设备识别；
2. 爱思助手 → **应用** → 右上角 **导入** → 选择 `IndexPad-unsigned.ipa`；
   （或者：**工具箱 → IPA 签名** → 添加 ipa → 填 Apple ID → 签名）
3. 未签名 ipa 不能直接装，需要**自签**：
   - 爱思助手「IPA 签名」：用你自己的 Apple ID 签名，7 天有效；
   - 或 **Sideloadly**（Windows 可用）：拖入 ipa → 填 Apple ID → Start；
4. 安装完成后，在 iPad 上 **设置 → 通用 → VPN 与设备管理** 里信任对应证书；
5. 打开 App 即可。

> 自签的应用 **7 天后会掉签**，需要重新签名安装（聊天记录和配置存在 App 沙盒里，重装会清空；如需长期使用，建议用付费开发者账号签名，有效期 1 年）。

---

## 二、目录结构

```
ipad/
├── README.md                       ← 本文件
├── project.yml                     ← XcodeGen 工程描述（生成 IndexPad.xcodeproj）
├── build.sh                        ← macOS 一键构建未签名 ipa
├── .github/workflows/build-ios.yml ← GitHub Actions 云构建
├── web/                            ← 前端（与 Android 版同源，已做 iPad 适配）
│   ├── index.html                  ← 全部业务逻辑（单文件）
│   └── katex/                      ← 数学公式离线包
└── IndexPad/                       ← 原生层（Swift）
    ├── Info.plist                  ← 包名 / 版本 / 方向 / ATS
    ├── AppDelegate.swift
    ├── SceneDelegate.swift
    ├── WebViewController.swift      ← WKWebView 宿主 + 文件选择 + 消息分发
    ├── ChatClient.swift             ← SSE 流式转发 / 测试连接 / 保活 / 缓存
    ├── CropViewController.swift     ← 选图后的裁剪框（拖动 / 缩放 / 三分线）
    ├── LocalHTTPServer.swift        ← 127.0.0.1 静态资源服务（保证安全上下文）
    └── Assets.xcassets/            ← App 图标、主题色、启动背景
```

---

## 三、技术架构

```
┌──────────────────────────────────────────────────────┐
│ WKWebView（http://127.0.0.1:47821/index.html，固定端口）      │
│   index.html：聊天 UI / Markdown / KaTeX / 多配置 / 锁屏 │
└───────────────┬──────────────────────────────────────┘
                │ postMessage({cmd, args})
┌───────────────▼──────────────────────────────────────┐
│ ChatClient（URLSession + SSE 解析）                    │
│   · chat()      流式转发，按 45 ms 节流推给 JS           │
│   · test()      测试连接                              │
│   · cancel()    中断请求                              │
│   · keepAlive() 生成期间不熄屏 + 后台任务续命            │
│   · cacheSize() / clearCache()                       │
└──────────────────────────────────────────────────────┘
```

### 为什么用本地 HTTP 服务器而不是 `loadFileURL` / 自定义 scheme

`file://` 和自定义 scheme 都**不是安全上下文**（`window.isSecureContext === false`），会导致：

- `crypto.subtle` 不可用 → TOTP 校验（Authenticator 锁）失效；
- `navigator.clipboard` 不可用 → 复制按钮降级；
- `localStorage` 在部分 iOS 版本上不稳定。

而 `http://127.0.0.1:<port>` 被视为安全上下文，上述能力全部正常，行为与 Android 版的 `https://appassets.androidplatform.net` 完全一致。服务器只监听本机回环地址，不对外暴露。

### 与 Android 版的差异

| 项目 | Android | iPad |
| --- | --- | --- |
| 页面源 | `https://appassets.androidplatform.net`（`shouldInterceptRequest`） | `http://127.0.0.1:47821`（`NWListener`，固定端口） |
| JS 桥 | `window.AndroidChat`（`@JavascriptInterface`） | `window.webkit.messageHandlers.index` |
| 回调函数 | `__nativeChunk/Usage/Done/Error/Test` | 同名，完全一致 |
| 保活 | 前台服务 + `PARTIAL_WAKE_LOCK` | `beginBackgroundTask` + `isIdleTimerDisabled` |
| TOTP | 原生 HMAC-SHA1 | 走 JS WebCrypto（安全上下文下可用） |
| 文件选择 | `onShowFileChooser` | `UIDocumentPickerViewController` |
| 横竖屏 | `screenOrientation="portrait"` 锁定 | iPad 四方向全支持 |

前端代码里 `AndroidChat` 的调用已统一收敛到 `nativeCall() / nativeRead() / nativeTotpCheck()` 三个函数，**同一份 `index.html` 同时兼容 Android 与 iOS**：Android 走 `window.AndroidChat` 同步接口，iOS 走 `WKScriptMessageHandler`（`cmd` + `args`）。

Swift 侧支持的命令：`chat` / `cancel` / `test` / `keepAlive` / `clearCache` / `cacheSize` / `saveFile` / `openFile` / `shareFile` / `pickPhoto`（1.3.5 新增）/ `fetchText`（1.4.0 新增，供 `web_fetch` 工具抓网页）/ `signingInfo` / `statusBarDark`（1.6.0 新增，状态栏文字跟随页面主题）/ `diag`（1.6.1 新增，页面事件转原生日志）。

1.3.5 新增相册能力：点输入框左侧 ＋ 弹出网页层「相册（图片）/ 文件（文本、文档等）」面板——相册走原生 `PHPickerViewController`（多选、不需要相册权限），选完先逐张弹裁剪框（拖框移动、拖四角/四边缩放、三分线，可「完成裁剪 / 跳过裁剪 / 取消」），裁完按「无损优先」策略编码（长边 ≤ 2560px，PNG 能装进 1.8 MB 就无损、装不下退 JPEG 95/93/90）后以 base64 回传 `window.__nativePhotos()` 进附件栏；文件仍走 `UIDocumentPickerViewController`。

首页版本号下方会显示「签名有效期还剩 X 天」：原生读取 `embedded.mobileprovision` 的 `ExpirationDate` 注入 `window.__iosSigning`，7 天内变黄、过期变红；无描述文件（未签名调试包）时不显示。

其中 `saveFile` 是 1.3.4 新增：把 Base64 落盘到 App 沙盒的 `Documents/Index/`，然后弹系统分享面板，可直接「存储图像」到相册或「存储到文件」。`openFile` / `shareFile` 复用最后一次保存的文件。

---

## 四、功能清单（与手机版 1.6.1 一致）

- 诊断日志（1.6.1 iPad）：设置 → 存储与缓存 → **导出诊断日志**，把「发送 / 请求体规模（含图片张数与 base64 体积）/ 原生回调 / HTTP 状态 / 首字节耗时 / 错误 / 内存告警 / 页面重载」合并成一个 txt 并弹系统分享。页面事件同时转发到原生落盘（`Documents/Index/diag-native.log`），WebContent 被回收也不丢现场；日志**不含 API Key，也不含聊天正文**。
- 流式对话（定稿区 + 打字区，逐字出现不闪烁）
- Markdown 渲染（标题 / 列表 / 引用 / 表格 / 代码块 + 一键复制）
- KaTeX 离线数学公式（`$…$`、`$$…$$`、`\(…\)`、`\[…\]`）
- 多套模型配置（可添加、随时切换，内置智谱 / 硅基流动 / DeepSeek / 通义 / OpenAI 预设）
- 图片与文本文件多模态发送（可选相册里的图片，无需相册权限；1.3.6 起无损优先压缩）
- 首页显示签名剩余有效期（读取描述文件到期日）
- 多会话管理（草稿与附件按对话隔离）
- 生成期间不熄屏 + 后台保活
- 实时用时与 token 用量
- 部分复制（按句点选）/ 重新生成（旧回答保留为历史）
- Authenticator 锁（每次打开 / 1·3·5·8·12·24 小时）
- 深浅色主题
- 存储与缓存管理
- 创作工作台：图像生成与编辑、docx/xlsx/pptx/pdf/md/txt/csv/html 生成与解析、图片旋转裁剪调色水印、离线 ZIP 打包
- 思考过程：回答上方「正在深度思考 → 已深度思考」可折叠，逐条记忆展开状态
- 工具调用：内置 10 个本地工具（时间、计算、列附件、读附件、二维码、图片网格、图片编辑、网页抓取、写文件、表单填写），模型发起调用后本机真实执行并回填结果，最多 3 轮
- 对话内改图：模型先出百分比网格定位，再按坐标打码/裁剪，结果图显示在回答里，点图保存
- 密钥隐藏：查看密钥、改间隔、重生成、关验证都要先过动态码，上锁时 DOM 里不留二维码与密钥
- 生成中切走不打断：会话列表标「生成中」，切回自动补齐内容
- 对话导出 Markdown（1.3.7）：抽屉顶栏导出按钮 → 预览 / 保存 / 分享
- 请求自动带推理开关（1.3.7）：按模型名选字段，接口不认时自动去掉重试
- 连续输错延时递增（1.3.7）：前 4 次只提示，第 5 次起 30 秒、逐次翻倍、封顶 5 分钟
- 顶栏精简为「菜单 / 模型名 / 导出 / 新对话」，「创作工作台 · 深色模式 · 设置」收进抽屉底部「更多」
- 接口能力记忆（1.3.8）：某家接口对 `tools` / `stream_options` / 推理开关报错后按「主机 + 模型」记在本地，下次直接按记下的组合发，省掉那次重试；设置页可查看摘要与一键清除
- 修复创作工作台分段按钮不显示选中态（1.3.8）
- 锁屏去掉星形图标与渐变方块（1.3.8）
- 其他符号面板（1.4.0）：输入框上方「其他符号」按钮，分类含「最近 / 常用 / 8 个固定分类」，记住上次分类，长按符号 520ms 加入 / 移出常用
- 密钥加密落盘（1.4.0）：Android 走 Keystore；**iPad 没有系统密钥库，按设计退回明文保存**，设置页「安全验证」底部会如实写明当前环境未加密
- 带图前检测模型 vision 能力（1.4.0）：名字像纯文本模型或接口记忆说不收图时先弹确认，避免白等一轮
- 网页抓取 / 写文件 / 表单填写（1.4.0）：分别对应原生 `fetchText`、`Documents/Index` 落盘 + 分享面板、网页表单弹窗
- 清除按钮改描边式（1.6.0）：浅色下白底红字红边，深浅色都是同一套 `.btn-clear`
- 会话多选批量删除（1.6.0）：抽屉「多选」→ 勾选 → 底部批量删除
- 新 App 图标（1.6.0）：白底 + 黑三条杠，与抽屉 `.side-logo` 同款，替代此前的蓝紫渐变
- 时段问候语（1.6.0）：欢迎页按当前时间选一句问候，进入 App 后固定不闪变
- 裁剪界面跟随深浅色（1.6.1）：浅色白底 + 深字 + 黑底白字「完成裁剪」，深色黑底 + 白字 + 白底黑字主按钮，蓝色主按钮与深色固定底全部删除；弹裁剪前先读一次 `data-theme`，状态栏文字同步
- 添加内容面板去紫（1.6.1）：`.src-sheet` 的图标线条由品牌蓝改中性文字色（深色下 `#f2f3f6`），顺手清掉 `.sym-tab.on`、`.sel-actions .primary`、`.new-chat-btn` 三处残留的蓝紫渐变
- 修「思考中概率退出、没有答复」（1.4.0 起 iPad 专属）：思考过程改为增量追加 + 80ms 节流 + DOM 只留尾部 2.4 万字；WebContent 被系统回收时原生化重载并把未完成的回答标注为「被系统中断」；内存告警时先自我瘦身
- **修「发一条就退出、回来只剩空白气泡」**（1.6.0 iPad 专属）：流式边收边存 + 增量渲染 + 图片不重复占内存，详见下方「1.6.0 稳定性」

**iPad 版新增：**

- 横屏双栏（侧栏可折叠）
- 会话搜索（标题 + 正文全文匹配）
- 会话按时间分组
- 侧栏底部账号与运行时长
- 键盘弹出时视口自适应（`visualViewport`）
- 旋转 / 分屏切换时自动收拢抽屉状态

---

## 五、构建信息

| 项目 | 值 |
| --- | --- |
| Bundle ID | `cn.comate.indexpad` |
| 显示名称 | Index |
| 版本 | 1.7.2.R（Build 50） |
| 本次 ipa | `发布包/IndexPad-v1.7.2.R-unsigned.ipa`（构建中，Codemagic / GitHub Actions 云构建，未签名需自签） |
| 最低系统 | iOS 15.0 |
| 支持设备 | iPhone（仅竖屏）/ iPad（四方向） |
| 架构 | arm64 |

> 想改包名：改 `project.yml` 里的 `PRODUCT_BUNDLE_IDENTIFIER`。

---

### 1.3.6 ~ 1.6.0 在 iPad 上的落地方式

| 能力 | Android 1.6.0 | iPad 1.6.0 |
| --- | --- | --- |
| 对话导出 Markdown | 保存到 `下载/Index` + `ACTION_SEND` 分享 | 保存到 `Documents/Index` 后弹系统分享面板，因此面板上两个按钮合并为一个「保存 / 分享（系统面板）」 |
| 请求带推理开关 | `MainActivity.applyThinking` 按模型名选字段，400 时去掉重试 | `ChatClient.applyThinking` 同规则；tools → thinking → stream_options 逐个降级重试 |
| 连续输错延时 | 锁屏 + 密钥门共用 `comate.fail.v1` | 同一份 JS 逻辑，行为一致 |
| 接口能力记忆 | `MainActivity.doChat` 读 `payload.caps` 起跑，成功后回传 `__nativeCaps`，键为「主机\|模型」 | `ChatClient.chat` 同规则：`RequestFlags` 按记忆初始化，成功收尾时 `emitCaps` 回传；用户关掉的推理不写入记忆 |
| 相册选完裁剪 | 原生 `CropView` 逐张裁剪 | 原生 `CropViewController.swift` 里的 `CropView` 同逻辑：拖框移动、拖四角/四边缩放、三分线、48pt 最小尺寸；标题「裁剪 1 / 3」，按钮完成裁剪 / 跳过裁剪 / 取消（取消放弃整批） |
| 截图 | `MediaProjection` 截全屏 | **无此入口**：iOS 无对应 API，用系统截屏后从相册选 |
| 图片上传 | 原生 `ImagePrep` 三级策略 | `WebViewController.encodeEntry` 同策略：PNG 无损优先，装不下退 JPEG 95/93/90；裁剪后按同一策略编码 |
| 密钥加密 | Keystore `AES-256-GCM`（`seal` / `unseal`） | 无对应 API，`sealSecret` 原样存明文，设置页如实提示；iPad 上不做假加密 |
| 网页抓取 | `fetchText` → `HttpURLConnection`，限 512 KB | `ChatClient.fetchText` → `URLSession`（独立无 delegate 会话），限 512 KB，按 `Content-Type` 认 UTF-8 / GBK / GB18030 / Big5 |
| 写文件 | MediaStore 写「下载/Index」 | 沙盒 `Documents/Index` + 系统分享面板（可存到「文件」App） |
| 思考渲染 | 每帧重写整段（受 Android WebView 内存上限照顾，未见问题） | 增量追加 + 节流 + DOM 窗口 2.4 万字（iOS 上必须做，见下节） |
| 窗口色 | `setChromeColor` / `setDockColor` 直接改系统栏 | 无对应接口，原生窗口固定跟随页面底色，调用处自然跳过 |
| 状态栏文字 | 由系统按主题自动反色 | `statusBarDark` 命令通知原生切换 `.darkContent` / `.lightContent`（1.6.0） |

---

### 1.4.0 修的那个 bug：思考到一半「直接退出、没有答复」（1.6.0 已彻底修完）

**现象**：iPad 上发问后，回答区先出现「处理附件 / 正在深度思考」，过一会儿界面整个退走（或页面变空白），回来只有一条空回答，重发还是同样结果——概率性的，思考越长越容易撞上。

**定位**：

1. `index.html` 里的流式渲染每帧都执行 `thinkPre.textContent = bot.reasoning.slice(0, shownReason)`，即每 16ms 把整段思考重新赋给一个 `<pre>`。思考越长，单帧要复制的字符串和要重排的文本块越大，**耗时与内存随字数线性增长**；iPad 的 WebContent 内存配额比 Android WebView 紧，长思考时很快就到 jetsam 线。
2. WKWebView 的网页进程被系统回收后，`WebViewController` 没有实现 `webViewWebContentProcessDidTerminate`，页面不会重建，用户看到的就是「App 自己退走了」。
3. 会话落盘时没有写 `streaming` 标记，重新打开后那条回答既没有内容、也没有任何提示，等于「发出去就没下文」。

**修法（三层）**：

| 层 | 改动 |
| --- | --- |
| 降低压力 | `updateThink()` 改成只 `appendData` 新增字符（O(delta) 而不是 O(n)）；思考刷新节流到 80ms 一帧；DOM 里只保留尾部 24 000 字（`window.__thinkDomCap`），全文仍在数据里；面板重绘 `traceHTML` 走同一窗口 |
| 自我瘦身 | `didReceiveMemoryWarning` → 页面 `window.__lowMemory()`：思考窗口压到 8 000 字、放掉放大图副本 |
| 兜底恢复 | 原生实现 `webViewWebContentProcessDidTerminate`，60 秒内最多自动重载 3 次；`persist()` 写入 `streaming`，`loadSessions()` 里 `repairInterrupted()` 把被打断的回答补成「⚠️ 这条回答被系统中断了…可以重新生成」，并在运行记录里留一条「生成被系统中断」 |

也就是说：即使系统还是把页面收掉了，用户也不会再看到「空白 + 没有答复」，而是看到明确的中断说明并可以一键重新生成；大多数情况下，压力降下来之后根本不会再被回收。

---

### 1.6.0 稳定性：发一条就退出、回来只剩空白气泡

**现象**：iPad 上发送后，同一句话连着发三次，每次都在回答中途整个页面退走；重新打开看到三条一模一样的提问，每条后面跟着一个**空白灰气泡**——内容一个宇都没留下。不是偶发，是每发一条必现。

**三个叠在一起的根因**：

| # | 问题 | 后果 |
| --- | --- | --- |
| 1 | 流式过程中**从不写 localStorage**，只有「发送开始」和「结束」各 `persist()` 一次 | 进程被回收时，已经吐出来的一大段全部蒸发，只剩发送时存下的空 `content:""` 与 `streaming:true` |
| 2 | 发送与收尾都走 `renderThread()`，把**整屏历史**重新 `renderMarkdown` + KaTeX 渲染一遍 | 长会话带十几条公式回答时，峰值内存直接翻倍，此时恰好就是 WebContent 被回收的时刻 |
| 3 | 图片把完整 base64 写进 `data-zoom` 属性 | 同一张图的 base64 在 JS 数据与 DOM 属性里各一份；一张 1.5 MB 图就能把 `#thread` 的 innerHTML 从 122 KB 撑到 700 KB |

**修法**：

| 方向 | 具体改动 |
| --- | --- |
| 不丢内容 | 新增流式草稿：`liveTrack()` / `liveSave()` 每 ≥ 900ms 把当前这条的 `content` / `reasoning` 尾巴写进 `comate.live.v1`（只存这一条，不序列化全部会话）；`liveRestore()` 在 `loadSessions()` 里先接回再判中断；收尾 `liveClear()` 清理 |
| 不重建整屏 | 新增 `renderAppendTail()`（发送时只把新消息接到末尾）与 `renderLastBot()`（收尾只替换末尾那一条），两者失败才回退到 `renderThread()` |
| 降序列化峰值 | 新增会话级缓存 `sessCache` + `sigOf()` 指纹，内容没变的会话直接复用上次的 JSON 字符串 |
| 降图片开销 | 新增 `zoomMap` 令牌表，DOM 属性里只存 `z12` 这种短串，真图留在 JS 内存；最多缓存 40 张 |
| 降合成压力 | 吐字期间给 `body` 挂 `.streaming`，关掉顶栏 / 输入区 / 抽屉的 `backdrop-filter` 与新消息淡入动画，收尾自动恢复 |
| 内存告警更积极 | `__lowMemory()` 追加：清令牌表、把超长回答的 DOM 截到尾部 12000 字、立即 `liveSave(true)` 落盘 |

**为什么不能只靠「自动重载」**：1.4.0 已经能在进程被回收后自动重载页面，但重载只能恢复已经落盘的数据。流式期间不落盘，重载回来就只有空壳——所以必须先解决「内容不丢」，再谈重载。

**验证**：模拟「推 40 段后进程被回收」，修复前 `content` 长度 0，修复后恢复 582 字正文 + 完整思考过程，末尾自动追加「回答被系统中断，以上是中断前已生成的部分」。

### 1.6.0 布局：横屏与竖屏

- **气泡宽度**：`.msg.bot .bubble` 是 flex 子项，原来只写了 `max-width:100%`，没有 `flex`，在 iPad 宽屏下会缩到文字内在宽度（实测只有 384px，而正文区有 820px），右侧一大片空白。补 `flex:1 1 auto` 后横屏 792px / 竖屏 652px，与正文区对齐。
- **左右安全区**：新增 `--safe-l` / `--safe-r`，横屏时顶栏、消息区、输入区都避开刘海与圆角。
- **状态栏**：1.6.0 默认浅色主题，而原生原本固定 `.lightContent`（白字），浅底白字几乎看不见。新增 `statusBarDark` 命令，页面切主题时通知原生换 `.darkContent` / `.lightContent`。

## 六、已知限制

| 项目 | 说明 |
| --- | --- |
| 无法在 Windows 出包 | 苹果工具链限制，必须走路径 A 或 B |
| 自签 7 天掉签 | 免费 Apple ID 签名的固有限制 |
| 后台保活 | iOS 无真正的前台服务，`beginBackgroundTask` 只有约 30 秒；切后台超过 30 秒后长回答可能中断（Android 版靠前台服务可长期保活） |
| 状态栏配色 | 1.6.0 起跟随页面主题自动反色（浅色底深字），不再是固定白字 |
| 分屏 / 台前调度 | 宽度 < 700pt 时自动退回单列布局；横屏时左右补 `safe-area-inset` 避开圆角 |
| 应用图标 | 1024 单尺寸，Xcode 自动生成其余规格 |
| 端口占用 | 本地服务固定用 47821（备用 47822–47825）。若这几个端口都被别的进程占用，会退回随机端口，此时读不到原配置（旧数据仍在，下次端口恢复即可见） |


---

## 七、更新记录

### 1.7.2.R（Build 50）· 图像链路整块对齐 1.4.0

与 Android 1.7.2.R 同源的处置：把前端图像实现按 1.4.0 原样重做，其余能力保留。逐函数核对确认**选图、压缩、裁剪、上传四环在 1.4.0 与 1.6.7 本就逐字相同**（`isImageFile` / `compressImage` / `nativeImagePicker` / `pickToolImage` / `loadImageEl` / `toolAttachments` / `visionGuard` / `editImageByOps` / `gridImageOf` / `msgHTML` 归一化行尾后全部一致），真正需要回退的只有下面三处。

- **追问不再剔除历史图片**：删掉 `buildPayload` 的 `opts` 参数与「这条消息原带的 N 张图片本次未随请求发送」占位，早先消息里的图片一律照常进 `image_url`（1.4.0 行为）。
- **三层图片降级重试全部移除**：删掉「同 payload 原样重发一次」「去掉历史图重试」「连本轮图也去掉退成纯文本」三级链路，以及配套的 `hasTurnImages` / `hasHistoryImages` / `payloadHasImages` / `payloadImageCount` / `sameRetry` / `omitHistory` / `omitAll`。
- **放大图令牌表移除**：删掉 `zoomMap` / `zoomSeq` / `zoomToken`，缩略图的 `data-zoom` 重新直接存真实图片地址，点击时原样读取，不再出现「这张图的预览已释放，重发一次即可查看」。
- **设置页同步收口**：「追问时重发历史图片」开关及其 `comate.reimg.v1` 配置项一并删除。
- **保留不变**：诊断日志与导出、上下文体积胶囊与超额拦截、工具调用轮数上限、接口能力记忆、流式回收保护与中断补丁、空响应提示、导出面板、横竖屏适配、玻璃强度。
- **版本号**：页面 `APP_VERSION` 显式带 `R`（`1.7.2.R`）；`Info.plist` 的 `CFBundleShortVersionString` 只能是数字点分，故写 `1.7.2`，Build 号 49 → 50。

### 1.6.7（Build 49）· 空响应定位工具 + 图片通道自检

针对「发图后 HTTP 200 但页面一个字都没收到」的定位版，不改故障判定，只把判定依据做可见、把丢掉的证据留下来。

- **判空口径改了**：原来原生用「解析到的字符数为 0」判空，页面只看「实际送达的字符数」。上游只发 `role` / `finish_reason` / `usage`，或只发 `tool_calls` 时，两边必然打架，同轮出现两条互斥日志（原生「结束 正常」、页面「chunk 0」）。现在原生按 `emittedChars == 0` 判定，与实际送达一致。
- **只回工具调用单列一类**：`tools` 非空但正文为空时不再算空响应，工具照常交给页面执行，日志记「只回了工具调用（无正文）：tools=N」。
- **结束行信息补齐**：`logEnd` 增加 `chars= / emitted= / tools= / pending 剩余= / 未成行=`，一次就能看出「收了多少字节、解析出多少字符、真正送给页面多少」。
- **流尾残行不再是黑洞**：原来 `didComplete` 不处理缓冲区里没有换行的最后一行，SSE 若省略结尾 `\n\n` 整段 `data:` 会被吞掉。现在补解析一次并记字节数。
- **空响应留原始证据**：空响应分支把最近 300 字节服务端原文写进诊断日志（`raw=` 前缀，换行转义成一行的形式），能直接分辨是网关错误页、空壳 SSE，还是只有 `usage`。
- **完全相同的请求自动重发一次**：带图空响应时，先用同一份 payload 原样再发一遍（故障是概率性的，重发成本远低于降级），仍空才走原两级降级。
- **设置 → 存储与缓存 → 图片通道自检**：点一下跑两组实测。①裁切分支：用真实编码器分别按「跳过裁切 / 完成裁切（框=整图）/ 中心裁切」编一遍，比对 mime 与文件魔数，判断裁切选择是否改变格式。②无损对照：同一张图 JPEG 与无损 PNG 各发一次，看模型是否都读得到。结果写进诊断日志，可随日志一起导出。
- 裁剪分支显式标注 `done` / `done-full` / `skip`，随附件一起带给页面，便于把日志里的每次上传对上具体操作。

### 1.6.5（Build 47）· 追问默认不重发历史图片

1.6.4 真机对照：把图改成白底 JPEG 之后，**去掉历史图片、只留本轮这张**的请求能正常出解析（两条都成了）；但只要请求里带着早先消息里的图片，就是 HTTP 200 空正文。所以历史图片属于「必然失败项」，不该每次都先失败一次再降级。

- `buildPayload` 默认省略早先消息里的图片，只在最后一条用户消息里保留。省略的图换成一句「这条消息原带的 N 张图片本次未随请求发送」。
- 设置 → 模型配置 新增开关「追问时重发历史图片」，**默认关**；打开后行为回到 1.6.3（先带历史图，空了再降级）。
- 原有的两级降级保留：去历史图 → 再去本轮图（纯文本）。

### 1.6.4（Build 46）· 图片改白底 JPEG，空响应两级降级

真机对照（同一张题图、同一时间）：**安卓正常出解析，iOS 每次空正文**（13.1 s、3 809 tokens）。差异在编码路径：

| | 图片来源 | 实际发出 |
| --- | --- | --- |
| 安卓 | `compressImage` 若原图 ≤ 1.8 MB 且是 jpeg/png/webp，**原图直传** | 多半是原图 JPEG |
| iOS（1.3.7–1.6.3） | 拿不到原文件 Data，`encodeEntry` 优先无损 PNG（长边 2560） | 基本一定是 PNG |

- **改**：`encodeEntry` 改为「白底不透明 JPEG」，长边 2200 起按 1800 / 1500 / 1200 逐级缩小，质量 0.9 / 0.85 / 0.8，控制在 1.8 MB 内；同时日志记录 `mime=` 与 dataUrl 头部，便于比对。
- **降级重试两级**：空响应时先去早先消息里的图片（保留本轮），仍空则连本轮也去掉、退成纯文本，并明确告诉用户「这张图这次没被接口接受」。
- `payload-body` 日志追加首图前缀（`data:image/jpeg;base64,` 之类），可直接判断格式是否对。

### 1.6.3（Build 45）· 带图请求返回空正文时自动去历史图重试

真机证据：同一个会话里带图提问后，之后每一句追问都是 2 秒结束、正文为空，但 usage 回来 2 092 tokens；在同一条目下新建对话问纯文本则正常。说明请求被服务端收下并计费，只是没有吐正文——和「上下文里带着图片」强相关。

- `buildPayload` 增加 `omitHistoryImages`：只保留最后一条用户消息的图片，早先消息里的图片换成一句文本占位（`这条消息原带的 N 张图片本次未随请求发送`），并计入日志 `payload-body · 省略历史图 N 张`。
- `runOneRound` 返回 `empty` 标记；`requestChat` 在「本轮空响应 + 上下文里确实有历史图片」时，自动去掉历史图片再试一次，界面上留一条「接口对图片没有返回内容 · 已去掉早先消息里的图片，只保留本轮图片重试一次」。
- 重试不占用工具轮次（`round--`），只降级一次，不会循环。

### 1.6.2（Build 44）· 空响应不再静默成功

- **原生侧**：`ChatClient` 统计本轮解析到的正文字符数。HTTP 2xx 但一个字符都没有、又没有工具调用时，改为回明确错误，并区分「一个字节都没收到（连接被服务端关掉）」和「收到了 N 字节但解析不出正文」。以前这里直接按成功结束，页面上只留一个空气泡，看不出任何原因。
- **页面侧兜底**：一轮结束后正文与思考都为空，气泡里直接给出三条可马上试的办法（新建对话 / 去掉图片重发 / 换模型），并写一条 `chat-empty` 日志。
- **日志**：新增 `payload-body`，记请求体体积与消息条数。历史里图片多时，能在日志里直接看到体积是否超限。

### 1.6.1（Build 43）· 图片消息没有回答：修两个真 bug + 加诊断日志

1. **存储降级不再毁掉内存里的图片**：`persist()` 遇到 localStorage 配额不足时，原来会就地清空 `attachments` 的 `dataUrl` 并标 `expired`。而它在发送前调用，刚发的图像立刻变成「（重发可识别）」，`buildPayload` 随后把它过滤掉，请求就退化成纯文字。现在降级只作用于「存储副本」，内存中的图片完整保留。
2. **发送锁**：准备阶段有 `await`（读能力记忆 / 确认弹窗），连点两下会各自入队一次，同一句话就会出现两条。
3. **诊断日志**：设置 → 存储与缓存 → 导出诊断日志，页面侧与原生日志合并成一个 txt。
4. **20 秒无响应提示**：请求发出后 20 秒一个字都没收到，会在消息上方标出来，不再只显示一行「处理附件」。


### 1.3.1（Build 2）— 修复「重开 App 后模型配置和历史记录消失」

**根因**：WKWebView 的 `localStorage` 按「协议 + 主机 + **端口**」三元组划分存储空间。
1.3.0 的本地服务用 `NWListener(using:on: .any)` 让系统**随机分配端口**，于是每次冷启动页面源都不同：

```
第 1 次启动 → http://127.0.0.1:53412  ← 在这里写入了配置和会话
第 2 次启动 → http://127.0.0.1:60127  ← 全新源，localStorage 是空的
第 3 次启动 → http://127.0.0.1:48890  ← 又是空的
```

数据并没有被删除，只是被隔离在各自的端口源下，页面再也读不到，表现出来就是「配置和聊天记录全丢」。

**修复**：`LocalHTTPServer` 改为**固定端口** 47821（被占用时按 47822–47825 顺序尝试），端口不变 → 源不变 → 配置、会话、草稿、锁屏设置、主题都会正常留在原地。

**升级须知**：

- 旧版本遗留在各随机端口下的数据无法迁移（源不同，JS 层面读不到），装 1.3.1 之后**需要重新填一次模型配置**，此后即长期保留；
- 重装 App（自签掉签后重新签名安装）仍会清空沙盒数据，这与本问题无关。
