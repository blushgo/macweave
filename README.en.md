<p align="center"><img src="docs/icon.png" width="104" height="104" alt="MacWeave"></p>

<h1 align="center">MacWeave</h1>

<p align="center"><strong>Multiple Macs. One workspace.</strong></p>
<p align="center"><a href="README.md">简体中文</a> · English · <a href="docs/architecture.md">How it works (Chinese)</a> · <a href="SECURITY.md#english">Security and privacy</a> · <a href="CHANGELOG.md#english">Changelog</a> · <a href="LICENSE">MIT</a></p>

## Overview

Keep your editor open on one Mac and place a browser from another Mac next to it. The browser keeps running on the other machine. You can move it locally, type Chinese, use its app menus or give it its own full-screen Space. You can also open the remote main display as a whole desktop.

MacWeave connects to several Macs at once over SSH. Shareable windows appear automatically after connecting, without adding apps one by one.

| Component | Runs on | Role |
| --- | --- | --- |
| `MacWeave.app` | Your Mac | Manages devices, shows remote windows and the desktop, forwards keyboard and pointer input. |
| `MacWeave Host.app` | Each remote Mac | Started by the client over SSH. Captures windows and performs actions. |
| `MacWeave Display.app` | Remote Mac, optional | Keeps a virtual main display on a Mac without a monitor. |

> **Experimental.** Try it first on two Macs you control, with disposable documents. All eligible windows are shared, including some background windows. Closing a window, typing or choosing a menu item acts on the real remote app.

The user interface is in Simplified Chinese. This README gives each label in Chinese, with a translation where it helps.

## Quick start

Use two Apple silicon Macs running macOS 15 or newer, with the intended users signed in. Unlock both Macs for initial setup. Building requires Xcode, the macOS SDK and the command line tools. The apps use only Objective-C and system frameworks.

### 1. Check SSH

The remote account must allow SSH. On your Mac, verify the host key with the owner and check that key-based login works without prompts. For a direct Thunderbolt cable, use the Thunderbolt Bridge IPv4 address of each Mac. Replace the documentation addresses and user name below.

```sh
ssh -T -b 192.0.2.1 -o BatchMode=yes -o StrictHostKeyChecking=yes \
  -o ClearAllForwardings=yes -o ForwardAgent=no -o ForwardX11=no \
  -o ProxyCommand=none -o ControlPath=none remoteuser@192.0.2.2 true
```

Continue only when the command succeeds. If host verification fails, check the fingerprint on the remote Mac. MacWeave never accepts an unknown host, enables Remote Login or unlocks anything on your behalf.

### 2. Build and install

```sh
git clone https://github.com/blushgo/macweave.git
cd macweave
bash Tools/test.sh
bash Tools/build.sh
```

The apps appear in `build/`, locally signed and not notarized. To build on each Mac separately, run `bash Tools/build.sh host`, `client` or `display`.

| Mac | App | Install and first run |
| --- | --- | --- |
| Remote | `MacWeave Host.app` | Run `bash Tools/install.sh host`, or copy it to `~/Applications/` of the SSH user and keep the exact name. Open it once and allow Screen Recording and Accessibility under **System Settings → Privacy & Security**. |
| Local | `MacWeave.app` | Run `bash Tools/install.sh client`, or copy it to `~/Applications/`. Allow Local Network access when asked. |

`Tools/install.sh` installs only the named component on the current Mac after checking its signature and bundle identifier. Quit the app before updating. The script keeps the previous version and prints the backup path. To roll back, quit the app, move the new copy aside and put the backup at the original path with the original name. The installer never launches apps, changes login items or grants permissions. Rebuilding may require granting permissions again.

### 3. Add a device and connect

1. Open MacWeave and click **添加设备** (Add Device) or **＋** in the top-left corner.
2. Click **查找附近** (Find Nearby) to pick an SSH service, or type a remote IPv4 address. Enter the remote account short name, optionally change the device name, and click **保存** (Save). Discovery only fills in the form. The first connection still requires the SSH check above.
3. Double-click the device to connect. Each shareable remote window appears on your Mac.

The client picks the local IPv4 on the most specific directly connected subnet, preferring Thunderbolt Bridge on ties. Use **高级…** (Advanced) to choose it yourself. The saved address is kept on retry and never switches to another interface.

### 4. Optional: share the whole desktop

Only individual windows are shared by default. On the remote Mac, open MacWeave Host, check **共享主屏桌面和程序坞** (share main display and Dock), click **完成** (Done) and reconnect. The client opens the remote main display as a full-screen window, including its menu bar, Dock, desktop files and notifications. Read [security and privacy](SECURITY.md#sharing-the-desktop) first.

A remote Mac without a monitor can also use [MacWeave Display](docs/headless-display.md#english) for a 2560 × 1440 HiDPI, 60 Hz virtual main display after login. Its login item must be enabled separately. Building and installing never enable it.

## Using MacWeave

### Device window and multiple Macs

While the client runs, click its Dock icon or choose **MacWeave → 主窗口** (Main Window) to return to the device list. This never starts a connection. Double-click a device to connect, or to open or focus its desktop when connected. The menu bar icon, the **设备** (Devices) menu and the Dock menu also select devices.

- Right-click a device to edit it, mark it as a favorite, make it the default, move it within its group or remove it. Disconnect before editing or removing. Delete its automatic unlock enrollment before changing the address or account, or removing it.
- Only the default device can connect when MacWeave opens. New devices connect manually and need their own automatic unlock enrollment. After upgrading, the previous connection becomes the default device and keeps its preferences and enrollment.
- You can stay connected to several Macs. Each has its own desktop, windows, transfer settings and retry state. A remote login session accepts one client at a time. With both ends updated, the selected device sends live video and the others send occasional previews. Switching devices releases held keys, cancels pending transfers, stops audio and closes that device's lock screen window.
- The device window shows **最近送显** (latest video) and **SSH 往返** (SSH round trip). The first is the size and rate of the latest live video submitted to the display layer, and stays unchanged while idle or in preview. The second comes from heartbeats and includes queuing on both ends. Neither measures pointer or display latency.

### Remote desktop and windows

- Each shareable remote window is an ordinary window on your Mac. The first click may only move focus. Wait for both ends to agree before typing. Drag an empty part of the title bar or the bottom-right corner to move or resize the remote window. The red, yellow and green buttons close, minimize or toggle full screen on the remote Mac. The **远程窗口** (Remote Windows) menu lists all windows and restores minimized or hidden ones.
- By default the desktop opens after connecting and enters full screen. Turn either off per device. In the full-screen desktop, use the remote Dock to open or bring back apps. New windows join the **远程窗口** menu. When the main display shows a full-screen app, the desktop shows that app's Space.
- Closing the desktop returns to the device window and keeps SSH connected. Closing the device window leaves the desktop open. Only **断开连接** (Disconnect) ends the session.
- If a connection or unlock finishes while MacWeave is in the background, the desktop opens behind other windows once the first frame arrives. Click **返回桌面** (Back to Desktop) or select the desktop window to resume live video and enter full screen if enabled.
- **Desktop only**: uncheck **MacWeave → 同步远程窗口** (sync remote windows). Windows and their Dock entries close while the remote apps keep running. Check it again to restore them without reconnecting. With both ends updated, the host also stops sending per-window video, previews and menus. If no desktop is available, click **开启窗口同步** (turn on window sync) in the device window.

### Dock entries

Each remote app you can switch to gets an entry in the local Dock and ⌘Tab, up to 24 across all devices. Other windows remain available in the **远程窗口** menu. Each icon has a blue and purple MacWeave badge with two windows in its lower-right corner. Hover to see the app and device names. With both ends updated, the icon comes from the remote Mac even if the app is not installed locally. A colored initial stands in when it is unavailable.

Quitting an entry hides it for the current session and leaves the remote app running. All entries quit on disconnect, so avoid pinning them. Turn them off with **在程序坞中显示远程应用** (show remote apps in Dock) in the MacWeave menu.

### Input sources and secure input

- With ABC and Simplified Pinyin enabled on both Macs, switch input sources with your usual local shortcut and the focused remote window follows. The remote horizontal Pinyin candidate strip follows the editing window. Press a number key to choose a word, or click a candidate and press Space. Escape cancels.
- While the remote Mac uses secure input, the window shows **远端安全输入 · 键盘已暂停** (remote secure input, keyboard paused). You can still click outside text fields of ordinary windows to switch apps. Password fields, system dialogs and unverified targets stay blocked. Keyboard and input source sync resume when secure input ends.

### Clipboard, files and audio

All three are off by default. Allow each in MacWeave Host and reconnect.

- Plain text clipboard: in the **传送** (Transfer) menu, allow transfers for this session, then choose **发送本机剪贴板…** (send local clipboard) or **接收远程剪贴板…** (receive remote clipboard). Up to 16 KiB each time.
- Single files: allow them in the same menu, or drop one file on a window and confirm. Uploads go to `~/MacWeave/Inbox` on the remote Mac. To fetch a file, first place one file in the remote `~/MacWeave/Outbox`. Each file is limited to 1 MiB. Both switches turn off on disconnect.
- App audio: in an app window, choose **MacWeave → 收听当前应用的声音…** (listen to this app). This includes every window of the app. It stops when focus changes and never uses a microphone.

### When the remote Mac is locked

The client can stay connected while the remote user is signed in, the Mac is reachable and permissions remain valid. Locking closes the windows. After the remote Mac unlocks, the client reconnects and restores them. Click **断开连接** to stop waiting. Locking your own Mac also disconnects.

**Lock screen interaction is off by default.** Read [the privacy implications](SECURITY.md#when-the-host-locks) first and update both Macs.

1. In MacWeave Host on the remote Mac, turn on **共享主屏桌面和程序坞** and **允许锁屏交互** (allow lock screen interaction), keep the exclusion list empty, click **完成** and reconnect.
2. Select the locked Mac under **我的设备** (My Devices) for a read-only preview of its system lock screen. Double-click the preview or click **查看锁屏** (View Lock Screen) to open a separate lock screen window. Switching devices or leaving the window clears the preview.
3. Check the remote account, password field and keyboard layout, then click **启用键盘** (Enable Keyboard). For a first test, type an ordinary letter and delete it to confirm feedback. Return submits and Escape stops forwarding. Switching away or closing the window disables the keyboard. Manual input is never saved.

Lock screen video is up to 2560 × 1440 at a 30 fps target. Static screens may produce fewer frames. Without matching versions or video, you can still wait for the remote Mac to be unlocked. Logout, first login after restart and FileVault preboot are not supported.

**Automatic unlock on connect is off by default.** Anyone who can use your unlocked Mac may reach the remote desktop. Only enable it when you trust both Macs.

1. While connected, choose **MacWeave → 连接时自动解锁…** (automatic unlock on connect). Check the account and address, enter the remote login password twice and click **保存到钥匙串并开启** (save to keychain and enable). Requires an ABC or US keyboard layout and 1–128 printable ASCII characters.
2. When you next connect to the locked Mac yourself, keep the lock screen window in front. A three-second countdown precedes a single submission. Press Escape or switch away to cancel. A lock during use, a background connection or an automatic retry never submits. If macOS restored the app or the launch did not come from the Dock or Finder, click **连接远程 Mac** (Connect) first.
3. If automatic unlock pauses, check the remote password field and unlock manually. To turn it off, change the password or switch devices, choose **关闭并删除密码** (turn off and delete password) in the same menu.

### Disconnecting and locking

Click **断开连接** in the client, or choose **断开连接** from the MacWeave menu in the remote menu bar. Disconnecting does not lock the remote Mac by default. Under **设置 → 通用** (Settings → General), turn on **主动断开时锁定远程 Mac** (lock remote Mac on disconnect) for a device. It requests a lock only when you click **断开连接** in an unlocked session, and needs desktop sharing and lock screen interaction on the host. Check the result in the device window. Closing the desktop, losing the network, a host-side disconnect and quitting never request a lock.

### Limitations

- The foreground window uses one hardware HEVC stream targeting 60 fps, captured at 2× within a 5K pixel budget. Background windows receive periodic previews. Actual results depend on hardware, content and network.
- Windows use local system shadows. Full-screen windows have square edges without shadows. Custom window shapes and decorations may differ slightly from the original.
- Existing full-screen windows map to local full-screen Spaces. When eligible, full screen started from your Mac can use up to two temporary extended displays. macOS may rearrange windows on exit.
- The desktop covers the current Space of the main display only. Other Spaces, dynamic menus, overlays, some dialogs, expanded candidate panels and third-party input methods may not appear completely.
- MacWeave uses private macOS interfaces for window identifiers, Spaces and virtual displays. macOS updates can break them.

## Keyboard shortcuts

| Shortcut | Remote desktop | App window | Device window, settings and other local windows |
| --- | --- | --- | --- |
| ⌘, | Open settings | Open settings | Open settings |
| ⇧⌘D | — | Return to the remote desktop | Open or return to the remote desktop |
| ⌃⌘F | Toggle local full screen | Toggle full screen for the remote window | — |
| ⌘W | Close the current remote window | Sent to the remote app | Close that window |
| ⌘Q / ⌘H | Quit / hide the frontmost remote app | Quit / hide MacWeave | Quit / hide MacWeave |
| Other ⌘ shortcuts | Sent to the remote Mac | Sent to the remote Mac | Handled locally |
| ⌃Space | Switch the local input source. The remote Mac follows when sync is on | Same | Handled locally |
| Four-finger swipe | Move between local full-screen Spaces | Same | Same |

- With **将 ⌘ 组合键发送到远程 Mac** (send ⌘ shortcuts to the remote Mac) turned off under **设置 → 键鼠** (Settings → Keyboard and Mouse), every ⌘ shortcut stays local. In the desktop, ⌘W then closes the desktop window and ⌘Q quits MacWeave.
- From the remote desktop, quit the client with **MacWeave → 退出 MacWeave**. Close the desktop window with its red button or **远程窗口 → 关闭桌面窗口**. Remote apps keep running.
- Lock screen window: Return submits. Escape stops forwarding or cancels the automatic unlock countdown. Pinyin candidates: number keys choose, Escape cancels.

## Settings

Press **⌘,** or choose **MacWeave → 设置…** to open client settings. Settings are saved per device. Common switches are also in the MacWeave menu.

| Page | Contents |
| --- | --- |
| 通用 · General | Remote Mac address (editable while disconnected), connect when MacWeave opens (default device only), automatic unlock on connect, lock remote Mac on disconnect. |
| 显示 · Display | Live video size cap (native up to 5K, 4K, 2560 × 1440, 1920 × 1080), target frame rate (60 or 30 fps) and quality (balanced, detail, save bandwidth). Defaults are native size, 60 fps and balanced. With both ends updated, changes apply during a session. They do not change the remote display, previews or lock screen video. |
| 窗口 · Windows | Sync remote windows, show remote apps in the Dock, open the desktop after connecting, open the desktop in full screen. |
| 键鼠 · Keyboard and Mouse | Sync input sources, send ⌘ shortcuts to the remote Mac, reverse remote scrolling. |
| 共享与安全 · Sharing and Security | Manual clipboard and file transfer for this session, and the remote permission status for recording, desktop sharing and lock screen. |

Sharing can only be changed in MacWeave Host on the remote Mac, and applies after reconnecting. During a session the remote menu bar shows **MacWeave** with the client's self-reported name, elapsed time and sharing mode, plus host settings and disconnect. Otherwise open MacWeave Host directly.

| Host setting | Default | Notes |
| --- | --- | --- |
| Screen & System Audio Recording, Accessibility | Needs approval | System permissions required to connect. |
| 共享主屏桌面和程序坞 · share main display and Dock | Off | The client can see and operate the whole main display. |
| 允许锁屏交互 · allow lock screen interaction | Off | Requires desktop sharing. Allows viewing the lock screen and unlocking with the keyboard. |
| 允许收听应用声音 · allow app audio | Off | Includes every window of the app. |
| 允许传送纯文本剪贴板 · allow clipboard text | Off | Manual, up to 16 KiB. |
| 允许传送单个文件 · allow single files | Off | Up to 1 MiB, in `~/MacWeave/Inbox` and `~/MacWeave/Outbox`. |
| 排除应用 · excluded apps | Empty | Full bundle IDs, comma separated. Any exclusion pauses desktop sharing. |

The client keeps its device list in `~/Library/Application Support/MacWeave/Devices.plist`. The first upgrade imports the earlier `Endpoint.plist` and leaves it in place for rollback.

## Security and privacy

There is no second pairing step. Anyone who can sign in over SSH as that user may be able to start an authorized host. Close sensitive windows before connecting and limit SSH access to trusted devices. See [SECURITY.md](SECURITY.md#english) for desktop sharing, lock screen interaction, automatic unlock, data handling and reporting issues.

To uninstall, first turn off and delete the password under **连接时自动解锁…** for each device. Then disconnect, revoke the apps' system permissions and remove the apps and `~/Library/Application Support/MacWeave/`. If you enabled MacWeave Display, run `bash Tools/display-login.sh disable` first.

## Development and testing

| Directory | Contents |
| --- | --- |
| `Sources/Client` | `MacWeave.app` on your Mac. |
| `Sources/Host` | `MacWeave Host.app` on the remote Mac. |
| `Sources/Common` | Protocol, policy and UI helper headers shared by both. |
| `Sources/Display` | Optional `MacWeave Display.app`. |
| `Sources/Dock` | Dock entry helper app embedded in the client. |
| `Tests` | Each file is a standalone test program. |
| `Tools` | Build, test, install and experiment scripts. |

See the [source map](docs/architecture.md#源码地图) (Chinese) for each file's role. There is no Xcode project. The scripts call `xcrun clang` directly.

```sh
bash Tools/test.sh                   # unit tests and compiler checks for every target
bash Tools/build.sh [host|client|display|all]
```

- Signing defaults to ad hoc. Set `MACWEAVE_SIGN_IDENTITY` to use your own signing identity for every bundle, including the embedded helpers.
- In a signed-in GUI session, `MW_TEST_APPKIT=1 bash Tools/test.sh` also opens windows to check the settings, device window and desktop layouts.
- After the tests, `build/AutoUnlockTests --temporary-keychain` exercises keychain access in a temporary keychain and removes it.
- Automated tests never sign in to other Macs, grant permissions or record the screen. Two-Mac checks are listed in [如何复测](docs/architecture.md#如何复测) (Chinese).
- CI (`.github/workflows/macos.yml`) runs `Tools/test.sh` and `Tools/build.sh` on macOS 15 for every pull request.

[MIT license](LICENSE). Mac is a trademark of Apple Inc. MacWeave is independent of Apple Inc. and is not endorsed by Apple.
