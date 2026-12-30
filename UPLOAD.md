# 上传 GitHub 并下载壳 IPA 指南（本机无 git，全程网页版）

本机没有 git，也不用装命令行工具。编译壳在 GitHub Actions 的 `macos-14` runner 上跑，本机只做装配与重签。

## 1. 需要上传到仓库的文件（小文件，不含 www / APK / 成品 IPA）

| 仓库路径 | 说明 |
|---|---|
| `Sources/main.swift` | 启动入口 |
| `Sources/AppDelegate.swift` | 应用委托 |
| `Sources/GameViewController.swift` | WebView / 对话框 / 文件选择 / 导航白名单 |
| `Sources/LocalHTTPServer.swift` | 本机 HTTP 静态服务 |
| `Sources/SaveBridge.swift` | `wolSave` / `wolLog` bridge |
| `Sources/Keychain.swift` | 设备号 Keychain |
| `Info.plist` | 壳配置 |
| `build_shell.sh` | 编译脚本（LF 换行） |
| `.github/workflows/build-shell.yml` | Actions 工作流（路径必须一字不差） |

`stage_ipa.py` 留在本机 Windows 用，**不用上传**；APK、`www/`、成品 IPA 体积几百 MB，也**不要传**。

## 2. 网页版新建仓库并上传

1. 打开 https://github.com 登录自己的账号，点右上角 `+` → `New repository`。
2. 仓库名填 `worldol-ios-shell`，选 **Private**（私有）；**不要**勾选 `Add a README file`、不要加 `.gitignore` / license；点 `Create repository`。
3. 进入仓库，点 `Add file` → `Upload files`。
4. 按下面顺序拖文件（网页版会按文件所在目录自动建文件夹；先传 `Sources/` 里的 6 个 swifts，再传根目录 `Info.plist`、`build_shell.sh`，最后传工作流文件）：
   - 把 6 个 `Sources/*.swift` 拖进去；
   - 把 `Info.plist`、`build_shell.sh` 拖到根目录；
   - 工作流文件要放到 `.github/workflows/` 下：网页版上传时在文件名框输入完整相对路径 `.github/workflows/build-shell.yml`，GitHub 会自动建目录。
5. 页面底部 `Commit changes` 直接提交到 `main` 分支。

> 注意：`build_shell.sh` 必须是 LF 换行（本仓库文件已是 LF）；若以后在 Windows 编辑器里改过，提交前确认不要存成 CRLF，否则 runner 上会报 `bash: \r: command not found`。

## 3. 触发编译

- 工作流带 `on: push` 与 `workflow_dispatch`：提交到 `main` 后会自动跑一次；
- 若没自动触发：仓库顶部 `Actions` 标签 → 左侧选 `build-shell` → 右上角 `Run workflow` → 选 `main` → `Run workflow` 手动触发。

## 4. 下载壳 IPA artifact

1. 进 `Actions` → 点最近一次成功（绿色 ✓）的 workflow run；
2. 页面下方 `Artifacts` 区下载 `worldol-shell-unsigned`（zip 包）；
3. 解压得到 `worldol-shell-unsigned.ipa`，放回本机目录：
   `C:\Users\象拔蚌\Doubao\chats\2026-11-12\new-chat-2\世界OL-iOS自签版\ios-shell\`
4. 然后在本机跑装配：
   ```powershell
   cd "C:\Users\象拔蚌\Doubao\chats\2026-11-12\new-chat-2\世界OL-iOS自签版\ios-shell"
   python stage_ipa.py --dry-run
   python stage_ipa.py
   ```
   产出 `worldol-ios-<ver>-unsigned.ipa`，再用 Sideloadly / AltStore / 爱思按自己 Apple ID 重签装机。

## 5. 常见问题

- **Actions 里看不到工作流**：检查工作流文件路径是否为 `.github/workflows/build-shell.yml`，且 YAML 缩进没乱；
- **artifact 下载不到**：免费账号 artifact 保留 30 天，过期需重新跑一次 `Run workflow`；
- **改了 Swift 代码**：每次提交后等 Actions 跑完，重新下载新的壳 IPA 再装配，不要拿旧壳包套新 www。
