<p align="center"><img src="docs/icon.png" width="104" height="104" alt="MacWeave"></p>

<h1 align="center">MacWeave · 融窗</h1>

<p align="center"><strong>Two Macs. One workspace.</strong></p>
<p align="center">简体中文 · <a href="README.en.md">English</a> · <a href="docs/architecture.md">工作原理</a> · <a href="LICENSE">MIT</a></p>

在本机写代码，把另一台 Mac 上的浏览器放到编辑器旁边。浏览器仍在远端运行，你可以在本机移动它、输入中文、使用应用菜单，或者把它放进独立的全屏空间。

MacWeave 通过 SSH 连接两台 Mac。连接后自动列出可共享窗口，不用逐个添加应用。

> **实验版本。** 建议先在两台自己管理的 Mac 上用空白文稿试用。连接会共享所有符合条件的窗口，包括部分后台窗口。关闭窗口、输入和执行菜单都会改变远端应用的实际状态。

## 快速开始

准备两台已登录、已解锁的 Apple 芯片 Mac，系统为 macOS 15 或更新版本。构建机需要 Xcode、macOS SDK 和命令行工具。项目使用 Objective-C 和系统框架，无需安装第三方运行库。

### 1. 验证连接

远端须已允许目标用户使用 SSH，本机须已验证远端主机指纹，并能通过密钥免交互登录。使用雷电直连时，分别取两台 Mac 上「雷雳网桥」的 IPv4 地址。以下地址和用户名是示例，请替换为实际值。

```sh
ssh -T -b 192.0.2.1 -o BatchMode=yes -o StrictHostKeyChecking=yes \
  -o ClearAllForwardings=yes -o ForwardAgent=no -o ForwardX11=no \
  -o ProxyCommand=none -o ControlPath=none remoteuser@192.0.2.2 true
```

命令成功退出后再继续。若提示主机身份校验失败，先在远端核对指纹。MacWeave 不会替你接受未知主机、开启远程登录或解锁系统。

### 2. 构建并放置两端应用

```sh
git clone https://github.com/blushgo/macweave.git
cd macweave
bash Tools/test.sh
bash Tools/build.sh
```

| 在哪台 Mac 上操作 | 从 `build/` 复制 | 首次设置 |
| --- | --- | --- |
| 远端，运行应用 | `MacWeave Host.app` | 放入该 SSH 用户的 `~/Applications/`，保持原名。打开后在「隐私与安全性」中允许屏幕录制和辅助功能。 |
| 本机，显示窗口 | `MacWeave.app` | 放入 `~/Applications/`。系统询问时允许本地网络访问。 |

也可以在两台 Mac 上分别运行 `bash Tools/build.sh host` 和 `bash Tools/build.sh client`。构建脚本仅生成本地临时签名，不执行安装。重新构建后如系统再次要求授权，请检查指向已安装版本的权限项。

### 3. 打开 MacWeave

如果还想看到**完整桌面**，在远端打开 MacWeave Host，勾选「同时共享主屏桌面和 Dock」，点「完成」并重新连接。客户端会把远端当前主屏作为独立的全屏空间打开，同时继续同步应用窗口。共享范围包含主屏上可采集的桌面文件、菜单栏、Dock、通知和其他内容。请先阅读[安全与隐私](SECURITY.md)。如果主屏正在显示全屏应用，桌面会显示该应用所在的空间。

首次点「设置连接…」，填写**远程用户名、本机 IPv4、远程 IPv4**，然后点「保存并连接」。以后打开客户端会自动连接。需要更换设备时先断开，再打开「MacWeave → 连接设置…」。

| 操作 | 效果 |
| --- | --- |
| 点另一个窗口 | 首次点击可能只切换焦点。等两端焦点一致后再输入。 |
| 拖动标题栏空白处或右下角 | 调整远端窗口位置或大小。 |
| 红色、黄色、绿色按钮 | 在远端关闭、最小化或切换全屏。用「远程窗口」菜单还原。 |
| ⌃⌘F / 四指滑动 | 切换全屏 / 在本机已建立的全屏空间之间移动。 |
| ⌃空格 | 使用本机的系统输入法快捷键。两端都需启用 ABC 和简体拼音。 |
| 在全屏桌面点远端 Dock | 打开或唤回应用，继续停留在桌面。可共享的新窗口会加入「远程窗口」菜单。 |
| 在「远程窗口」中选应用 | 切到它的独立窗口。也可以回到本机普通桌面，查看同步的窗口。 |
| ⇧⌘D / ⌘W | 返回远端桌面 / 在桌面获得焦点时只关闭桌面窗口。⌃⌘F 在桌面中仅切换本地全屏。 |
| ⌘, / ⌘Q | 查看连接状态 / 退出客户端。远端应用继续运行。 |

## 当前边界

- 前台窗口使用一条硬件 HEVC 流，普通窗口也以 60 fps 为目标，按 2 倍像素采集，受 5K 像素预算约束。后台窗口轮流更新静态预览。状态页统计提交给显示层的帧数，实际画面受硬件、内容和网络影响。
- 已有全屏窗口可以映射到本机全屏空间。符合条件时，从本机新发起的全屏可以使用最多两块临时扩展屏。退出时 macOS 可能重新安排窗口。
- 独立窗口操作需要确认窗口身份和焦点。其他空间、动态菜单、浮层、部分弹窗和输入法候选框可能无法完整显示。桌面只共享当前主屏，不支持系统登录、锁屏交互和受保护内容。
- 使用了非公开的窗口标识、空间查询和虚拟显示接口。系统升级可能影响这些功能。当前不传输音频、剪贴板或文件。

配置文件位于 `~/Library/Application Support/MacWeave/Endpoint.plist`，只保存上述三项。卸载时先断开，撤销应用权限，再移除两端应用和本机配置。详见[安全与隐私](SECURITY.md)和[实现与双机检查步骤](docs/architecture.md)。

[MIT 许可证](LICENSE) · Mac 是 Apple Inc. 的商标。MacWeave 由社区独立开发，与 Apple 无隶属或赞助关系。
