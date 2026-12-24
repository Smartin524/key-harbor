<p align="center">
  <img src="Assets/AppIcon-source.png" width="144" alt="快捷虾 App Icon">
</p>

<h1 align="center">快捷虾 · KeyHarbor</h1>

<p align="center">
  用全局快捷键，在 macOS 上快速切换 App。<br>
  Switch between macOS apps instantly with global keyboard shortcuts.
</p>

<p align="center">
  <a href="#中文">中文</a> · <a href="#english">English</a>
</p>

---

<a id="中文"></a>

## 中文

快捷虾是一款原生 macOS 全局快捷键工具。它把常用 App 绑定到全局快捷键，让你无需寻找窗口、切换桌面或打开程序坞，按一次组合键即可打开或聚焦目标 App。

### 功能亮点

- **多显示器**：授权辅助功能后，按 App 快捷键会优先聚焦鼠标所在屏幕上未最小化的普通窗口。即使该 App 已在另一屏处于前台，也会先切换到本屏窗口。本屏没有可用窗口时，聚焦另一屏的原窗口。焦点和鼠标在同一屏时，再按才会隐藏 App 或关闭前台窗口。窗口位置保持不变。
- **快速切换 App**：目标 App 未运行时自动打开，已运行时切换并聚焦窗口。
- **可视化快捷键设置**：在键盘界面中直接查看绑定，双击按键即可选择 App。
- **显示与返回桌面**：同一个快捷键显示桌面，再按一次返回之前的前台 App。
- **随时唤起面板**：面板快捷键不受“暂停切换”影响，方便随时恢复或调整设置。按 `Esc` 或点击其他地方即可收起，`⌘Q` 退出。
- **可选修饰键**：可在 ⌥、⌃⌥、⌃⌥⌘ 和 Hyper（⌃⌥⇧⌘）之间切换，避免占用 ⌥ 输入的特殊字符。
- **冲突提示**：被其他 App 占用、注册失败的快捷键会在键盘上标红。
- **开机启动**：可在设置菜单中开启或关闭，默认不自动注册。
- **原生轻量**：使用 Swift、SwiftUI 和 AppKit 构建。

### 默认快捷键

| 快捷键 | 操作 |
| --- | --- |
| `Option + W` | 打开或切换到 WeChat |
| `Option + C` | 打开或切换到 ChatGPT |
| `Option + E` | 打开或切换到邮件 |
| `Option + M` | 打开或切换到音乐 |
| `Option + B` | 打开或切换到 Google Chrome |
| `Option + Space` | 显示桌面；再次按下返回之前的 App |
| `Option + Shift + Z` | 打开快捷虾设置面板 |

切换修饰键后，所有 App 绑定和显示桌面快捷键都会使用新的修饰键；面板快捷键始终是 `Option + Shift + Z`。

### 设置菜单

面板右下角的齿轮菜单提供：

- 启用/暂停切换快捷键
- 修饰键：⌥（默认）、⌃⌥、⌃⌥⌘、Hyper
- 再次按下已在前台的 App：隐藏 App（默认）或关闭前台窗口（需辅助功能权限）
- 开机启动开关
- 授权辅助功能
- 退出快捷虾

### 自定义绑定

打开设置面板后，双击键盘上的任意可绑定按键，然后选择一个 App。已绑定按键会直接显示 App 图标；选中按键后，可以通过底部的清除按钮移除绑定。

以下快捷键为系统功能保留，不能绑定给其他 App：

- `修饰键 + Space`：显示/返回桌面
- `Option + Shift + Z`：打开快捷虾面板
- `Option + Z`、`Option + T`：已被其他快捷键占用，键盘上以灰色显示（仅在修饰键为 ⌥ 时）

### 从源码安装

要求：macOS 26 或更高版本，以及 Xcode。

```bash
git clone https://github.com/Smartin524/KeyHarbor.git
cd KeyHarbor
bash Scripts/install_app.sh
```

安装脚本会构建 App、复制到 `/Applications/快捷虾.app` 并启动。之后可按 `Option + Shift + Z` 重新打开设置；在访达中再次打开快捷虾也会显示面板。作为登录项随开机启动时，面板不会自动弹出。

### 权限说明

打开、切换和隐藏 App 不需要“辅助功能”权限。授权后，快捷虾还可以在切换桌面后将目标窗口抬到最前；如果在设置菜单中选择了“关闭前台窗口”，再次按下快捷键时会关闭前台窗口。可通过设置菜单中的“授权辅助功能…”发起授权，或在 macOS 的“系统设置 → 隐私与安全性 → 辅助功能”中手动启用快捷虾。快捷虾不会在使用快捷键时主动弹出权限提示。

从源码重新构建会改变 ad-hoc 签名的身份，macOS 可能因此要求重新授权。使用稳定的 Developer ID 或 Apple Development 证书签名可以避免这一情况。

如本机已有代码签名证书，可在安装时指定稳定身份：

```bash
KEYHARBOR_SIGNING_IDENTITY="Apple Development: Your Name" bash Scripts/install_app.sh
```

如果系统要求确认开机启动，请前往“系统设置 → 通用 → 登录项”允许快捷虾（设置菜单中也有入口）。

配置保存在 `~/Library/Application Support/keyharbor/config.json`。如果文件损坏无法读取，快捷虾会把它备份为同目录下的 `config.corrupt-<时间>.json`，再恢复默认设置。

### 开发与测试

```bash
# Debug 构建
swift build

# 单元测试（等同于 swift test）
bash Scripts/test.sh

# 打包本机可运行的 App
bash Scripts/package_app.sh
open dist/快捷虾.app
```

版本号取自最新的 `vX.Y.Z` git tag（可用 `KEYHARBOR_VERSION` 覆盖），构建号为提交数。当前版本使用本机 ad-hoc 签名，尚未包含 App Store 发布、公证或正式 Developer ID 签名流程。

---

<a id="english"></a>

## English

KeyHarbor is a native macOS global-shortcut utility that binds frequently used apps to keyboard shortcuts. Open or focus an app with one key combination—without hunting for windows, switching Spaces, or reaching for the Dock.

### Highlights

- **Instant app switching**: Launch an app when it is closed, or activate and focus it when it is already running.
- **Visual shortcut editor**: See bindings on a keyboard layout and double-click a key to select an app.
- **Desktop toggle**: Show the desktop and return to the previous foreground app with the same shortcut.
- **Always-available panel**: The panel shortcut remains active while app-switching shortcuts are paused. Press `Esc` or click elsewhere to dismiss it, `⌘Q` to quit.
- **Choose your modifier**: Switch between ⌥, ⌃⌥, ⌃⌥⌘ and Hyper (⌃⌥⇧⌘) so ⌥-typed special characters stay available.
- **Conflict warnings**: Shortcuts that fail to register because another app owns them are outlined in red.
- **Launch at login**: Opt in or out from the settings menu; nothing is registered automatically.
- **Native and lightweight**: Built with Swift, SwiftUI, and AppKit.

### Default shortcuts

| Shortcut | Action |
| --- | --- |
| `Option + W` | Open or switch to WeChat |
| `Option + C` | Open or switch to ChatGPT |
| `Option + E` | Open or switch to Mail |
| `Option + M` | Open or switch to Music |
| `Option + B` | Open or switch to Google Chrome |
| `Option + Space` | Show the desktop; press again to return to the previous app |
| `Option + Shift + Z` | Open the KeyHarbor settings panel |

Changing the modifier applies to every app binding and the desktop shortcut; the panel shortcut always stays `Option + Shift + Z`.

### Settings menu

The gear menu in the panel's bottom-right corner offers:

- Enable/pause switching shortcuts
- Modifier: ⌥ (default), ⌃⌥, ⌃⌥⌘, Hyper
- Pressing the shortcut of the frontmost app again: hide the app (default) or close its front window (requires Accessibility)
- Launch at login
- Grant Accessibility access
- Quit KeyHarbor

### Customize bindings

Open the settings panel, double-click any bindable key on the keyboard, and select an app. Bound keys display the app icon directly. Select a key and use the clear button at the bottom to remove its binding.

The following shortcuts are reserved and cannot be assigned to another app:

- `Modifier + Space`: Show/return from the desktop
- `Option + Shift + Z`: Open the KeyHarbor panel
- `Option + Z`, `Option + T`: Taken by other shortcuts and shown greyed out (only with the ⌥ modifier)

### Install from source

Requirements: macOS 26 or later and Xcode.

```bash
git clone https://github.com/Smartin524/KeyHarbor.git
cd KeyHarbor
bash Scripts/install_app.sh
```

The install script builds the app, copies it to `/Applications/快捷虾.app`, and launches it. Press `Option + Shift + Z` to reopen the settings panel at any time, or open the app again from Finder. When launched as a login item, the panel stays hidden.

### Permissions

With Accessibility enabled, app shortcuts prefer an existing, non-minimized standard window on the display under the pointer, even when the app is active on another display. Windows stay in place. Without a local candidate, the original window receives focus on its own display. Repeat-key actions apply when the pointer and focused window share a display.

Opening, switching, and hiding apps do not require Accessibility permission. Once granted, KeyHarbor can also raise the target window after moving between Spaces, and—if you choose “close front window” in the settings menu—close the front window when a shortcut is pressed again. Use **Grant Accessibility…** in the settings menu, or enable KeyHarbor under **System Settings → Privacy & Security → Accessibility**. KeyHarbor never opens the permission prompt while handling a shortcut.

Rebuilding from source changes the app's ad-hoc signing identity, so macOS may require permission again. Signing with a stable Developer ID or Apple Development certificate prevents this.

If a code-signing certificate is available, provide its stable identity during installation:

```bash
KEYHARBOR_SIGNING_IDENTITY="Apple Development: Your Name" bash Scripts/install_app.sh
```

If macOS asks you to approve launch at login, enable KeyHarbor under **System Settings → General → Login Items** (the settings menu links there too).

Configuration lives in `~/Library/Application Support/keyharbor/config.json`. If that file cannot be read, KeyHarbor moves it aside as `config.corrupt-<timestamp>.json` before falling back to defaults.

### Build and test

```bash
# Debug build
swift build

# Unit tests (wraps swift test)
bash Scripts/test.sh

# Package a locally runnable app
bash Scripts/package_app.sh
open dist/快捷虾.app
```

The version comes from the latest `vX.Y.Z` git tag (override with `KEYHARBOR_VERSION`) and the build number is the commit count. The current release uses a local ad-hoc signature. App Store distribution, notarization, and Developer ID signing are not included yet.
