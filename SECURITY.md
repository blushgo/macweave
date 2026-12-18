# 安全与隐私 · Security and privacy

## 连接前

只在自己管理或获准操作的 Mac 之间使用。发送端的录屏和辅助功能权限覆盖登录会话，客户端可以看到符合条件的窗口并操作其中的应用。**能以该用户身份登录 SSH 的人，可能也能启动已获授权的发送端。** MacWeave 没有第二套配对机制，也没有逐个应用的共享白名单。

- 仅向可信设备和账户开放 SSH。确认主机指纹，妥善保管密钥。不要把网络地址、私钥或 SSH 配置提交到仓库。
- 连接前关闭敏感窗口。窗口最小化、切到其他空间或放到后台均不能替代访问控制。
- 远端锁屏会暂停同步，已验证的客户端可以保持连接并在解锁后自动恢复。若希望解锁后仍停止共享，请在本机点击「断开连接」或退出客户端。
- 客户端绑定指定的本机 IPv4 地址。实际网络路径由系统路由决定。填写雷雳网桥地址后，仍应在系统中确认所用接口。
- 需要停止共享时，从客户端断开。若要撤销后续访问，移除发送端的录屏和辅助功能权限，并检查该 SSH 账户的授权密钥。

## 主屏共享

「同时共享主屏桌面和 Dock」默认关闭。开启后，有权登录该 SSH 用户的客户端可以看到和操作当前主屏，包括桌面文件、可见的通知、Dock 和菜单栏。独立窗口的筛选与菜单隐藏规则无法遮住整屏中的这些内容。桌面失焦时仍会低频传输预览。要停止整屏共享，请关闭桌面窗口。要对后续连接关闭此功能，请在发送端取消勾选并点「完成」，然后断开当前会话。此偏好由登录用户控制，无法限制已有此账号 shell 权限的人。

## 数据范围

可选的 [MacWeave Display](docs/headless-display.md) 独立于远控会话。只有主动运行 `bash Tools/display-login.sh enable` 才会安装当前用户的显示登录项。它只创建虚拟屏，无需录屏或辅助功能权限。

会话通过系统 OpenSSH 传输窗口画面、标题、布局、菜单、焦点信息和交互事件。客户端发送物理按键、修饰键及指针事件。标记为「仅预览」的窗口仍可能有画面。应用尝试遮蔽能识别的最近项目与服务子菜单，无法覆盖所有语言和自定义菜单。

简体拼音的候选条也可能包含个人信息。输入时，发送端会单独发送与当前应用匹配的小型浮动窗口画面。匹配依赖系统窗口层级和位置，同一应用的相似浮层也可能被识别为候选条。

本机配置只包含用户名和两个 IPv4 地址。应用没有保存会话画面、菜单或按键的功能，不新增网络监听端口，也不安装登录项。系统级日志、崩溃报告和其他应用的行为不由 MacWeave 控制。

## Sharing the desktop

Sharing the primary display is opt-in. When enabled, the connected viewer can see and operate the current desktop, Dock, menu bar, notifications and content omitted by individual window filters. A background desktop still receives periodic previews. Close the desktop viewer to stop that stream. Disable the option on the host and disconnect to end sharing across sessions. An account preference cannot restrict someone who already has shell access as that user.

## Before connecting

The optional [display login script](docs/headless-display.md#english) installs a per-user LaunchAgent only when explicitly enabled. It starts the virtual display owner without starting a remote session.

Use MacWeave only on machines you own or have permission to control. Screen Recording and Accessibility are powerful, session-wide grants. **A user with SSH access to the authorized account may be able to start the host.** There is no second pairing step or per-app sharing list. Limit SSH access, verify host keys and close sensitive windows before connecting.

The session includes pixels, window titles, geometry, menus, focus, pointer and keyboard events. Preview-only windows can still expose content. During Simplified Pinyin input, the host also sends images of the candidate strip. Another small panel from the same app with matching geometry and window level could appear there. The app does not record session contents, install a login item or start an additional network listener. Binding a source address does not enforce a physical network route. To revoke access, review both macOS permissions and authorized SSH keys.

## When the host locks

An authenticated viewer can wait while the host is locked. Sharing pauses on lock and resumes automatically after unlock. Disconnect or quit the viewer to prevent automatic resumption.

## Reporting issues

For public issues, use synthetic windows and remove personal details. Do not include credentials, host addresses, real window titles, screenshots of private data or instructions that would expose other users. For security issues, use GitHub's private reporting option if available. Otherwise request a private contact channel without publishing sensitive details.
