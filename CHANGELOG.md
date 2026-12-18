# 更新记录 · Changelog

简体中文 · [English](#english)

## 0.4.0

MacWeave 的第一个发布版本。之前的 0.1–0.3 只是源码中的版本号，没有单独发布过。

### 要求与安装

- 两台 Apple 芯片 Mac，macOS 15 或更新版本，远端已开启 SSH 并能用密钥免交互登录。
- 从源码构建：`bash Tools/test.sh` 后运行 `bash Tools/build.sh`，再用 `bash Tools/install.sh host|client|display` 安装到各台 Mac。应用为本地临时签名，未经公证。
- 请同时更新两端。协议版本仍为 1，新功能在握手时按能力协商，对端是旧版时会关闭或回落到原有行为。

### 自 0.3.1 以来的变化

- **快捷键行为变化**：远程桌面获得焦点时，⌘W、⌘Q、⌘H 发给远端，分别关闭远端当前窗口、退出或隐藏远端前台应用，不再关闭桌面窗口或退出 MacWeave。在「设置 → 键鼠」关闭「将 ⌘ 组合键发送到远程 Mac」可恢复由本机处理。独立窗口中的 ⌘Q、⌘H 仍留在本机。（[#20]）
- 修复：远端启用安全输入时，仍可用鼠标点击通过校验的普通窗口来切换应用。密码框、系统弹窗和菜单仍被拒绝。（[#19]）
- README 按使用顺序重写，英文版补齐快捷键和设置说明；客户端源码拆分整理，行为不变。（[#21]）

### 包含的功能

- **远程窗口**：远端每个可共享窗口在本机显示为独立窗口，可移动、缩放、使用应用菜单和红黄绿按钮，并映射到本机全屏空间。前台窗口使用硬件 HEVC 视频，后台窗口轮流更新预览。（[#1]、[#2]、[#6]）
- **程序坞入口**：远程应用出现在本机程序坞和 ⌘Tab 中，显示远端的真实图标和 MacWeave 角标，所有设备合计最多 24 个。（[#6]、[#8]）
- **远程桌面**：可选共享远端主屏，在独立的全屏窗口中显示，包括菜单栏和 Dock。可关闭窗口同步、只看桌面；后台完成连接时不抢焦点。（[#5]、[#12]、[#14]、[#16]）
- **多台 Mac**：设备列表、附近设备查找、按设备保存的设置；可同时连接多台，选中的设备使用实时视频。（[#17]）
- **原生设置**：客户端设置窗口（⌘,），远端菜单栏显示当前会话和共享模式。（[#13]）
- **输入**：ABC 与简体拼音同步，远端拼音候选条跟随编辑窗口。（[#2]）
- **远端锁屏**：锁屏时保持连接，解锁后自动恢复窗口（[#4]）。可选的锁屏交互：在独立窗口中查看系统锁屏并用键盘解锁（[#7]、[#9]、[#11]、[#15]），设备列表中的只读锁屏预览（[#18]），以及可选的钥匙串自动解锁（[#10]）。可选择在主动断开时请求锁定远端（[#17]）。
- **可选数据**：手动传送纯文本剪贴板和单个文件、收听当前应用的声音，排除指定应用。全部默认关闭，需在远端分别允许。（[#6]）
- **无外接显示器的 Mac**：可选的 MacWeave Display 维持 2560 × 1440 HiDPI、60 Hz 的虚拟主屏。（[#3]）

### 升级须知

- 早于 0.3.0 的单设备配置会在首次启动时导入为默认设备，原 `Endpoint.plist` 保留供回退。
- 重新构建后，系统可能要求重新授予屏幕录制和辅助功能权限。
- 请留意上面的 ⌘W、⌘Q、⌘H 变化。习惯在桌面中用 ⌘Q 退出客户端时，请改用「MacWeave → 退出 MacWeave」。

### 已知限制

这是实验版本。MacWeave 使用了非公开的窗口、空间和虚拟显示接口，系统升级可能影响这些功能。不支持注销后登录、重启后首次登录和 FileVault 启动解锁。更多见 README 的「当前边界」和 [SECURITY.md](SECURITY.md)。

## English

### 0.4.0

The first MacWeave release. Versions 0.1–0.3 existed only as version numbers in the source and were never released.

#### Requirements and installation

- Two Apple silicon Macs running macOS 15 or newer. The remote Mac allows SSH with key-based login and no prompts.
- Build from source: run `bash Tools/test.sh`, then `bash Tools/build.sh`, and install with `bash Tools/install.sh host|client|display` on each Mac. Apps are signed ad hoc and are not notarized.
- Update both ends together. The protocol version is still 1. Newer features are negotiated during the handshake and turn off or fall back when the other end is older.

#### Changes since 0.3.1

- **Shortcut change**: with the remote desktop focused, ⌘W, ⌘Q and ⌘H go to the remote Mac. They close the current remote window, or quit or hide the frontmost remote app, instead of closing the desktop window or quitting MacWeave. Turn off **将 ⌘ 组合键发送到远程 Mac** (send ⌘ shortcuts to the remote Mac) under **设置 → 键鼠** to keep them local. In app windows, ⌘Q and ⌘H stay local. ([#20])
- Fix: during remote secure input, you can still click verified ordinary windows to switch apps. Password fields, system dialogs and menus stay blocked. ([#19])
- Rewritten READMEs, with shortcut and settings tables in English. Client sources reorganized without behavior changes. ([#21])

#### Features

- **Remote windows**: each shareable remote window becomes a local window you can move, resize, control through its menus and traffic-light buttons, and place in a local full-screen Space. The foreground window uses hardware HEVC video. Background windows get periodic previews. ([#1], [#2], [#6])
- **Dock entries**: remote apps appear in the local Dock and ⌘Tab with their real icons and a MacWeave badge, up to 24 across all devices. ([#6], [#8])
- **Remote desktop**: optionally share the remote main display in its own full-screen window, including the menu bar and Dock. Turn off window sync to see only the desktop. Background connections do not take focus. ([#5], [#12], [#14], [#16])
- **Multiple Macs**: a device list, nearby discovery and per-device settings. Connect to several Macs at once. The selected one sends live video. ([#17])
- **Native settings**: a client settings window (⌘,) and a remote menu bar item showing the session and sharing mode. ([#13])
- **Input**: ABC and Simplified Pinyin sync, with the remote candidate strip next to the editing window. ([#2])
- **Remote lock screen**: stay connected while locked and restore windows after unlock ([#4]). Optional lock screen interaction to view the system lock screen and unlock with the keyboard ([#7], [#9], [#11], [#15]), a read-only lock screen preview in the device list ([#18]) and optional Keychain unlock ([#10]). Optionally request a remote lock on manual disconnect ([#17]).
- **Optional data**: manual clipboard text and single-file transfer, app audio and app exclusions. All off by default and allowed separately on the remote Mac. ([#6])
- **Macs without a monitor**: optional MacWeave Display keeps a 2560 × 1440 HiDPI, 60 Hz virtual main display. ([#3])

#### Upgrade notes

- Single-device settings from before 0.3.0 are imported as the default device on first launch. The original `Endpoint.plist` is kept for rollback.
- After rebuilding, macOS may ask again for Screen Recording and Accessibility permissions.
- Note the ⌘W, ⌘Q and ⌘H change above. To quit the client from the desktop, use **MacWeave → 退出 MacWeave**.

#### Known limitations

This is an experimental release. MacWeave uses private macOS interfaces for windows, Spaces and virtual displays, and macOS updates can break them. Logout, first login after restart and FileVault preboot are not supported. See the README limitations and [SECURITY.md](SECURITY.md#english).

[#1]: https://github.com/blushgo/macweave/pull/1
[#2]: https://github.com/blushgo/macweave/pull/2
[#3]: https://github.com/blushgo/macweave/pull/3
[#4]: https://github.com/blushgo/macweave/pull/4
[#5]: https://github.com/blushgo/macweave/pull/5
[#6]: https://github.com/blushgo/macweave/pull/6
[#7]: https://github.com/blushgo/macweave/pull/7
[#8]: https://github.com/blushgo/macweave/pull/8
[#9]: https://github.com/blushgo/macweave/pull/9
[#10]: https://github.com/blushgo/macweave/pull/10
[#11]: https://github.com/blushgo/macweave/pull/11
[#12]: https://github.com/blushgo/macweave/pull/12
[#13]: https://github.com/blushgo/macweave/pull/13
[#14]: https://github.com/blushgo/macweave/pull/14
[#15]: https://github.com/blushgo/macweave/pull/15
[#16]: https://github.com/blushgo/macweave/pull/16
[#17]: https://github.com/blushgo/macweave/pull/17
[#18]: https://github.com/blushgo/macweave/pull/18
[#19]: https://github.com/blushgo/macweave/pull/19
[#20]: https://github.com/blushgo/macweave/pull/20
[#21]: https://github.com/blushgo/macweave/pull/21
