# 安全与隐私 · Security and privacy

简体中文 · [English](#english)

## 连接前

只在自己管理或获准操作的 Mac 之间使用。发送端的录屏和辅助功能权限覆盖登录会话，客户端可以看到符合条件的窗口并操作其中的应用。**能以该用户身份登录 SSH 的人，可能也能启动已获授权的发送端。** MacWeave 没有第二套配对机制，也没有逐个应用的共享白名单。

- 仅向可信设备和账户开放 SSH。确认主机指纹，妥善保管密钥。不要把网络地址、私钥或 SSH 配置提交到仓库。
- 连接前关闭敏感窗口。窗口最小化、切到其他空间或放到后台均不能替代访问控制。
- 远端锁屏会暂停同步，已验证的客户端可以保持连接并在解锁后自动恢复。若希望解锁后仍停止共享，请在本机点击「断开连接」或退出客户端。
- 客户端绑定指定的本机 IPv4 地址。实际网络路径由系统路由决定。填写雷雳网桥地址后，仍应在系统中确认所用接口。
- 需要停止共享时，从客户端或发送端菜单栏的 MacWeave 断开。默认断开时不会锁定远端 Mac。若开启「主动断开时锁定远程 Mac」，在客户端手动断开后请检查锁定结果。掉线、退出应用及 Host 主动停止均不请求锁定。若要撤销后续访问，移除发送端的录屏和辅助功能权限，并检查该 SSH 账户的授权密钥。

主动查找会通过 Bonjour 浏览本地网络上的 SSH 服务。服务名和地址只用于选择。设备名称和控制端自报名称均不能证明身份。连接仍需校验主机密钥。多台设备可同时保持连接，后台也会接收预览。要停止某一台的共享，请断开它。切换设备会取消旧设备的自动解锁倒计时和未完成的传送，已发送的数据无法撤回。

## 锁屏交互

默认只等待。远端明确开启锁屏交互和主屏共享、排除列表为空时，已认证的客户端会在前台自动请求系统登录进程的画面。设备列表中所选设备的只读预览和独立锁屏窗口都可能唤醒远端显示器，并在本机显示远端账户名称、头像和锁屏提示。预览不接收键鼠输入，也不触发自动解锁。切走或换设备时清空预览，后台客户端会等到切回前台再请求。默认须本人在独立窗口中启用键盘。认证始终由远程 macOS 完成。

**自动解锁默认关闭。** 开启后，能使用本机已解锁会话的人可能直接打开远端桌面。工作机与个人机之间尤其应考虑这项风险。密码只在本机菜单明确设置，写入用户默认的本地文件钥匙串。自动读取不要求每次再次验证身份。稳定的应用签名很重要。自动解锁的偏好设置只保留开关、随机标识、钥匙串路径摘要和连接绑定摘要。

每次仅对同一远端账号、两端地址及 SSH 主机密钥生效，要求主机严格校验、远端已登录、系统锁屏交互已授权、画面有效且系统安全输入可用。无法核实条件时请手动操作。无法保证系统输入框为空或推断所有键盘布局。若密码已变，可能产生一次失败的系统登录。提交后 8 秒内未收到对应票据的解锁确认会暂停自动解锁。确认表示系统随后解锁，无法证明一定是该密码通过了验证。开机磁盘解锁、注销及切换用户不在支持范围内。

先从本机菜单「连接时自动解锁…」关闭并删除密码，再删除偏好或卸载。若原钥匙串锁定，请解锁后重试删除。若已更换默认钥匙串或丢失偏好，请在原钥匙串中核对并移除服务 `io.github.blushgo.macweave.client.unlock.v1` 的对应条目。

**信任两台设备和 SSH 账户之后再启用。** 物理键码和修饰键会经 SSH 传输，两端软件都能接触这些敏感数据。客户端的「启用键盘」是本机防误触措施，不能限制自行实现协议的客户端。请核对真实登录界面，避免在共享、录屏或不可信环境下输入。切走窗口、画面超时或提交后需重新启用键盘。关闭窗口后恢复等待，彻底停止会话请断开。可在 Host 取消勾选锁屏交互并重连。

## 主屏共享

「共享主屏桌面和程序坞」默认关闭。开启后，有权登录该 SSH 用户的客户端可以看到和操作当前主屏，包括桌面文件、可见的通知、Dock 和菜单栏。独立窗口的筛选与菜单隐藏规则无法遮住整屏中的这些内容。桌面失焦时仍会低频传输预览。要停止整屏共享，请关闭桌面窗口。要对后续连接关闭此功能，请在发送端取消勾选并点「完成」，然后断开当前会话。此偏好由登录用户控制，无法限制已有此账号 shell 权限的人。

在已解锁的桌面会话中，系统安全输入会暂停远程按键和输入法切换。Host 只允许不带快捷键修饰的鼠标操作，并核对普通窗口、进程和实际命中的控件。拒绝文本框、受保护控件、菜单、浮层以及无法确认的目标。自绘控件的识别依赖应用提供的辅助功能信息。此限制不遮盖视频，也不会关闭系统安全输入。锁屏登录使用独立的授权流程。

客户端的「同步远程窗口」是显示偏好。两端更新后，关闭它会停发独立窗口画面和菜单，桌面输入仍需核对焦点窗口和进程标识。已共享的主屏画面仍可能包含应用、通知和系统弹窗。要限制可见范围，请在 Host 调整共享授权。

## 数据范围

启用程序坞入口时，客户端按需接收远程应用图标。客户端只在内存中处理图标像素。入口是已签名组件的临时副本，文件名含应用名和远端用户名，不含文稿标题。入口退出时清理副本。系统历史可能保留名称，强制结束所有进程后也可能留下临时文件。

Host 中的排除列表按完整 Bundle ID 匹配，忽略大小写。非空时暂停整个主屏共享并略过身份不明的应用。修改后请断开重连。不同 Bundle ID 的辅助进程需要分别排除。其他应用转述的内容、菜单和截图仍可能暴露敏感信息。请在共享前核对范围。排除列表无法限制同一 SSH 用户直接操作自己的文件或更改偏好。

应用名和 Bundle ID 可用于本机程序坞。退出客户端或远端锁屏会关闭入口，系统仍可能保留最近使用的项目。剪贴板、文件和应用声音分别默认关闭。Host 放开某项后，获准的 SSH 客户端能够请求相应数据。自带客户端还要求手动选择，其他客户端未必有相同确认步骤。传送纯文本会替换接收方的剪贴板。文件上传到远端收件箱，下载只接收发件箱中唯一的非隐藏文件。已经保存的文件不会随断开连接自动删除。声音可能包含同一应用所有窗口的对话或媒体。

可选的 [MacWeave Display](docs/headless-display.md) 独立于远控会话。只有主动运行 `bash Tools/display-login.sh enable` 才会安装当前用户的显示登录项。它只创建虚拟屏，无需录屏或辅助功能权限。

会话通过系统 OpenSSH 传输窗口画面、标题、布局、菜单、焦点信息和交互事件。客户端发送物理按键、修饰键及指针事件。标记为「仅预览」的窗口仍可能有画面。应用尝试遮蔽能识别的最近项目与服务子菜单，无法覆盖所有语言和自定义菜单。

简体拼音的候选条也可能包含个人信息。输入时，发送端会单独发送与当前应用匹配的小型浮动窗口画面。匹配依赖系统窗口层级和位置，同一应用的相似浮层也可能被识别为候选条。

设备列表保存本地标识、显示名称、账户短名称、两端 IPv4、收藏顺序和默认设备。原有单设备文件保留以便回退。客户端经 SSH 发送本机主机名供 Host 在菜单栏显示。共享开关、排除列表和程序坞偏好分别保留在各自 Mac 的用户设置中。应用没有保存会话画面、菜单或按键的功能，不新增网络监听端口，也不安装登录项。系统级日志、崩溃报告和其他应用的行为不由 MacWeave 控制。

## 报告问题

公开提交问题时，请使用合成的测试窗口并去掉个人信息。不要附上凭据、主机地址、真实窗口标题、含隐私数据的截图，或会暴露其他用户的操作步骤。安全问题请优先使用 GitHub 的私密报告功能。如不可用，请先请求私下联系的方式，不要公开敏感细节。

## English

### Before connecting

Use MacWeave only on machines you own or have permission to control. Screen Recording and Accessibility are powerful, session-wide grants. **A user with SSH access to the authorized account may be able to start the host.** There is no second pairing step. Limit SSH access, verify host keys and close sensitive windows before connecting.

Nearby search browses local Bonjour SSH services on demand. A service name or a viewer-reported host name is only a label. Verify SSH host keys independently. The device list stores display names, account names, IPs, local identifiers, order, favorites and the default device. Background sessions still receive previews. Disconnect to stop sharing.

### When the host locks

The selected device can show a read-only preview of the filtered system login process while the device list is in front. This uses the same host permissions as the lock viewer and may wake the display and reveal account details. The host issues no keyboard tickets for this view. Leaving the list or changing devices clears the preview. Viewing it never starts automatic unlock.

An authenticated viewer can wait while the host is locked. Sharing pauses on lock and resumes automatically after unlock. Disconnect from either end or quit the viewer to prevent automatic resumption. Manual disconnect can optionally request a lock if desktop sharing and lock interaction are allowed. This is off by default. Check the result before relying on it.

Lock screen viewing and keyboard control require a separate host opt-in, desktop sharing and an empty exclusions list. With those settings, the connected client requests a filtered HEVC stream of the system login process while its lock window is in the foreground. Both peers must advertise lock video support. The host checks the capture time and the client waits for a matching or newer frame in the same stream before enabling input. Losing focus clears the video and retires queued input. This can wake the display and show account information and lock messages. The initial foreground wake holds off idle display sleep for at most 20 seconds. Closing the viewer, losing focus or ending the view releases this hold early. Video refreshes do not renew it. Background clients wait until activated. Manual keyboard forwarding requires a separate action. Authentication remains with macOS.

**Automatic unlock is off by default.** Enabling it gives anyone using the unlocked viewer a potential path into the remote desktop. Only a local menu action enrolls the password in the default local file keychain. Reads can occur without a user-presence prompt. Use stable code signing. Preferences hold only an enabled flag, a hash of the keychain path and an identifier containing a random UUID and a digest of the endpoints, login account and authenticated SSH host key.

The viewer requires a matching connection, a signed-in locked session, a fresh system frame and secure input. It cannot guarantee the password field is empty or identify every layout. A changed password may cause one failed login. Without an unlock event matching the submission ticket within eight seconds the feature pauses. A matching event confirms delivery followed by an unlock. It cannot establish which authentication method succeeded. Preboot disk unlock, logout and switching users are outside its scope.

Remove the item from the viewer menu before uninstalling or clearing preferences. If deletion fails, unlock the original keychain and retry. If the default keychain changed or preferences were lost, check the original keychain for the corresponding `io.github.blushgo.macweave.client.unlock.v1` item.

Trust both Macs and the SSH account before enabling this option. Physical keys and modifiers travel over SSH and both endpoints handle sensitive input. The viewer's keyboard button prevents accidental input in that viewer only. A different client could request the same capability. Check the real system prompt and stop if feedback is missing. Focus loss, stale frames and submission disarm the keyboard. Close the window to wait, or disconnect to end the session. Disable the option on the host and reconnect to revoke it.

### Sharing the desktop

Sharing the primary display is opt-in. When enabled, the connected viewer can see and operate the current desktop, Dock, menu bar, notifications and content omitted by individual window filters. A background desktop still receives periodic previews. Close the desktop viewer to stop that stream. Disable the option on the host and disconnect to end sharing across sessions. An account preference cannot restrict someone who already has shell access as that user.

In an unlocked session, secure input pauses remote keys and input source changes. The host permits unmodified pointer events only after checking the ordinary window, process and hit element. It rejects text fields, protected controls, menus, overlays and ambiguous targets. Custom controls depend on the accessibility information provided by their app. This does not mask video or turn off system protection. Lock screen login has separate checks.

Window sync is a viewer preference. Updated peers stop sending individual window images and menus when it is off. Desktop input still checks the focused window and process IDs. The shared desktop can still show apps, notifications and dialogs. Limit access through the host sharing controls.

### Data handling

Host exclusions match bundle IDs exactly, ignoring case. Reconnect to apply changes. Custom exclusions suspend the whole desktop. Separate helpers and content visible in other applications can still expose data. App names may appear in the Dock and system history. The host separately opts in to application audio, clipboard and file transfer. The included viewer requires manual actions, but any trusted SSH client can request enabled capabilities. Audio may include every window of the selected app. Clipboard transfers replace the destination text. Files are sent to `~/MacWeave/Inbox` or retrieved from the single visible file in `~/MacWeave/Outbox`. Saved files persist after disconnect.

The session includes pixels, window titles, geometry, menus, focus, pointer and keyboard events. Preview-only windows can still expose content. During Simplified Pinyin input, the host also sends images of the candidate strip. Another small panel from the same app with matching geometry and window level could appear there. The app does not record session contents, install a login item or start an additional network listener. Binding a source address does not enforce a physical network route. To revoke access, review both macOS permissions and authorized SSH keys.

Dock entries use temporary copies of signed local helpers named after the remote application and device. Document titles are excluded from these filenames. The viewer handles remote icon pixels in memory. The copies are removed on exit, though system history can retain names and a forced shutdown can leave temporary files.

The optional [display login script](docs/headless-display.md#english) installs a per-user LaunchAgent only when explicitly enabled. It starts the virtual display owner without starting a remote session.

### Reporting issues

For public issues, use synthetic windows and remove personal details. Do not include credentials, host addresses, real window titles, screenshots of private data or instructions that would expose other users. For security issues, use GitHub's private reporting option if available. Otherwise request a private contact channel without publishing sensitive details.
