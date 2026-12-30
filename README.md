# 世界OL iOS 自签壳 · 构建与重签说明

> 方案依据上级目录 `00-技术契约.md` §2：**WKWebView + 本机 127.0.0.1 HTTP 静态服务 + 内嵌 www**。
> 不使用 `file://`，不使用自定义 scheme。

## 1. 架构

```
WorldOL.app/
├── WorldOL                 # swiftc 编译的可执行壳
├── Info.plist
├── PkgInfo
└── www/                    # stage_ipa.py 从 APK 装配（壳编译产物里不含）
    ├── client/standalone.html
    ├── client/worldol-standalone.js
    ├── web/ data/ analysis/ saves/ ...
    └── ios/worldol-ios-patch.js
```

- 壳启动后在 `127.0.0.1` 上由系统分配随机端口起 HTTP 服务，根目录 = `Bundle.main/resourceURL/www`；
- WebView 加载 `http://127.0.0.1:<端口>/client/standalone.html`；
- 启动脚本（`atDocumentStart`）注入 `window.ZWKS.devid()` 与 `window.WZKIOS`；bridge 通道名 `wolSave` / `wolLog`。

## 2. 文件清单

| 路径 | 作用 |
|---|---|
| `Sources/main.swift` | `UIApplicationMain` 顶层启动 |
| `Sources/AppDelegate.swift` | 建窗口、根控制器、常亮屏幕 |
| `Sources/GameViewController.swift` | WKWebView 配置、注入脚本、bridge 注册、加载入口 |
| `Sources/LocalHTTPServer.swift` | 127.0.0.1 HTTP 静态服务：GET/HEAD、Range 206、MIME、缓存、穿越防护 |
| `Sources/SaveBridge.swift` | `wolSave` 存档导出分享面板 / `wolLog` 控制台日志 |
| `Sources/Keychain.swift` | Keychain 持久化 32 位大写设备号 |
| `Info.plist` | Bundle 标识、版本、方向、全屏、状态栏隐藏、ATS、图标 |
| `build_shell.sh` | macOS 上 `xcrun` + `swiftc` 编译壳并打 unsigned IPA |
| `.github/workflows/build-shell.yml` | GitHub Actions `macos-14` 编译并上传壳 IPA |
| `stage_ipa.py` | Windows 本机装配：壳 IPA + APK 内 www + 图标 + 补丁 → 成品 unsigned IPA |

## 3. 构建流程（重要：编译必须 macOS / GitHub Actions）

**Windows 上没有任何办法从零编译 iOS 壳**：本机没有 Swift 编译器，也不能装 Xcode。Windows 端只能对**已有 unsigned IPA** 做重签。

### 3.1 编译壳（macOS 或 GitHub Actions）

- 走 GitHub Actions（推荐，无需 Mac）：把本目录文件推到仓库后，工作流自动跑 `bash build_shell.sh`，在 Actions 页下载 artifact `worldol-shell-unsigned`（见 `UPLOAD.md`）。
- 或在 Mac 上：
  ```bash
  bash build_shell.sh
  # 产物：worldol-shell-unsigned.ipa（不含 www，很小）
  ```

### 3.2 Windows 装配成品 IPA

把下载的 `worldol-shell-unsigned.ipa` 放到本目录，然后：

```powershell
cd "C:\Users\象拔蚌\Doubao\chats\2026-11-12\new-chat-2\世界OL-iOS自签版\ios-shell"
python stage_ipa.py --dry-run   # 只读 APK：盘点 www 数量、校验注入、生成图标到临时目录
python stage_ipa.py             # 正式装配：worldol-ios-<ver>-unsigned.ipa
```

- 默认 APK：`D:\apkout\qrx\qrx210.apk`（只读，不改动）；
- 补丁 `../适配补丁/worldol-ios-patch.js` 缺失时只告警、不阻断；
- 装配产物约 350–500 MB（14,421 个文件，www 未压缩 464MB），并自动输出 `*.sha256` 与 `装配日志-<时间戳>.txt`；
- **本流程不含任何签名步骤、签名脚本或密钥**——只出 unsigned IPA。

### 3.3 签名与装机（拿到包的人自己处理）

我们这一侧**不签名、也不需要任何 Apple 账号**。unsigned IPA 交给使用者，由他选一种方式签：

| 方式 | 需要什么 | 有效期 | 掉签风险 | 免越狱 |
|---|---|---|---|---|
| TrollStore | 无账号，但固件须在 iOS 14.0b2–16.6.1 / 16.7 RC / 17.0 区间 | 永久 | 无 | 是 |
| 免费 Apple ID + Sideloadly/AltStore | 免费 Apple ID（非开发者账号）+ 一台电脑 | 7 天 | 有，需 7 天重签 | 是 |
| 付费开发者 $99/年 | 付费账号（Ad Hoc） | 1 年 | 低，年更 | 是 |
| 企业证书 / 代签服务 | 第三方渠道 | 不确定 | 高（随时清证书） | 通常 |

终端用户版说明见上级目录 `用户自签安装说明.md`。

## 4. 分发限制

- IPA 只能装到「被某份证书/描述文件覆盖」的设备上，**不是发给谁都能直接装**；
- 对方要装，只能自己签（上表任一方式），或把对方 UDID 加进你的 Ad Hoc 描述文件；
- 本仓库/交付物**不含**任何证书、描述文件、p12 或签名脚本。

## 5. Swift 自查清单（含行号，最低 iOS 14.0）

| 检查项 | 位置 | 说明 |
|---|---|---|
| ATS / 本地网络放行 | `Info.plist` `NSAppTransportSecurity`：`NSAllowsArbitraryLoads=false`、`NSAllowsLocalNetworking=true`；`LocalHTTPServer.swift` 第 20 行绑定 `127.0.0.1` | 放行环回，`https://worldol.pages.dev` 激活联网不受影响 |
| Range(206) | `LocalHTTPServer.swift` 第 150–173 行解析 `bytes=start-end`（含后缀 `bytes=-N`）；第 172 行置 206；第 184–185 行 `Content-Range`；第 204–214 行 416 兜底 | 音频/视频分段播放 |
| 端口不硬编码 | `LocalHTTPServer.swift` 第 19–21 行 `.any` 端口 + `requiredLocalEndpoint`；第 27 行取 `listener.port?.rawValue`；`GameViewController.swift` 第 77 行拼 `127.0.0.1:<端口>` | 启动后取真实端口再 load |
| 注入脚本时机 | `GameViewController.swift` 第 53–55 行 `WKUserScript(..., injectionTime: .atDocumentStart, forMainFrameOnly: true)`；第 48–52 行脚本内容与契约 §2.4 一致 | `__wolIOSShell` / `WZKIOS` / `ZWKS` |
| Keychain 设备号 | `Keychain.swift` 第 15–23 行生成 UUID 去横杠转大写；第 26–41 行读；第 43–58 行写（重复则 `SecItemUpdate`）；service = bundle id | 重装/清缓存不变 |
| 分享面板 | `SaveBridge.swift` 第 28–52 行：`wolSave` 解 data URL 写临时目录 → `UIActivityViewController`；完成后删临时文件；`wolLog` 第 19–22 行 `print` | 通道名 `wolSave` / `wolLog` 未改 |
| 全屏布局 | `GameViewController.swift` 第 64–67 行 WebView 铺满、`bounces=false`、`contentInsetAdjustmentBehavior=.never`；第 85–87 行隐藏状态栏；第 89–91 行仅竖屏；`Info.plist` `UIRequiresFullScreen` / `UIStatusBarHidden` / `UISupportedInterfaceOrientations` | 无 storyboard |
| iOS 14 API 可用性 | 仅用 UIKit / WebKit / Network / Security / Foundation；`NWListener`/`NWConnection`/`WKWebView`/`UIActivityViewController`/`Keychain` 均为 iOS 12+；未调用已弃用 API（未用 `keyWindow` 等） | 目标 `-target arm64-apple-ios14.0` |
| 目录穿越防护 | `LocalHTTPServer.swift` 第 93–103 行百分号解码后拒绝 `..`；第 106–111 行标准化后前缀校验 | 防越出 www 根 |
| MIME / 缓存 | `LocalHTTPServer.swift` 第 250–275 行 MIME 表（含 webp/gif/jpeg/ico/bin/city）；第 277–285 行图片/音频 `max-age=86400`，其余 `no-store` | 对齐契约 §2.2 |
| JS 对话框（alert/confirm/prompt） | `GameViewController.swift` `WKUIDelegate` 扩展：alert 第 103–112 行、confirm 第 114–126 行、prompt 第 128–144 行 | 不实现会静默挂起、页面卡死 |
| 文件选择（存档导入 `<input type=file>`） | `GameViewController.swift` 第 146–154 行 `UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)`；第 161–169 行回调回传选中 URL / 取消回 `nil` | 存档导入走此通道 |
| 导航白名单 | `GameViewController.swift` `WKNavigationDelegate` 扩展：第 176–195 行仅放行 `127.0.0.1` 与 `about:`；其它 http(s) 用 `UIApplication.shared.open` 交 Safari 后 `.cancel` | 避免壳内吃外链白屏 |

## 6. 待真机验证的点（本机无法编译，需装机后确认）

1. Egret WebGL 场景正常进图、切场景不黑屏；
2. IndexedDB 存档持久化：杀进程重进存档还在；localStorage 兜底正常；
3. 音频/视频 Range 播放不卡住；
4. 存档导出（`wolSave`）分享面板能落盘到「文件」；
5. 激活门：新机出机器码、联网激活成功、离线 7 天宽限；
6. 游戏内 confirm/alert 弹窗正常弹出、点确定后流程继续；存档导入文件选择器能选文件并读回；
7. 横竖屏、刘海/安全区、常亮屏幕表现；
8. 31 MB `official-v305.json` 等大文件加载无异常。
