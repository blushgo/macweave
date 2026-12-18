<p align="center"><img src="docs/icon.png" width="104" height="104" alt="MacWeave"></p>

<h1 align="center">MacWeave · 融窗</h1>

<p align="center"><strong>Two Macs. One workspace.</strong></p>
<p align="center">简体中文 · <a href="README.en.md">English</a> · <a href="docs/architecture.md">工作原理</a> · <a href="LICENSE">MIT</a></p>

在本机写代码，把另一台 Mac 上的浏览器放到编辑器旁边。浏览器仍在远端运行，你可以在本机移动它、输入中文、使用应用菜单，或者把它放进独立的全屏空间。

MacWeave 通过 SSH 连接两台 Mac。连接后自动列出可共享窗口，不用逐个添加应用。

> **实验版本。** 建议先在两台自己管理的 Mac 上用空白文稿试用。连接会共享所有符合条件的窗口，包括部分后台窗口。关闭窗口、输入和执行菜单都会改变远端应用的实际状态。

## 快速开始

准备两台已登录的 Apple 芯片 Mac，系统为 macOS 15 或更新版本。首次设置时请解锁两台 Mac。构建机需要 Xcode、macOS SDK 和命令行工具。项目使用 Objective-C 和系统框架，无需安装第三方运行库。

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

无外接显示器的远端 Mac 可单独安装 [MacWeave Display](docs/headless-display.md)。它在用户登录后维持 2560 × 1440 HiDPI、60 Hz 的虚拟主屏，断开远控时保留桌面。构建不会自动启用登录项。

### 3. 打开 MacWeave

首次点「设置连接…」，填写**远程用户名、本机 IPv4、远程 IPv4**，然后点「保存并连接」。以后打开客户端会自动连接。需要更换设备时先断开，再打开「MacWeave → 连接设置…」。

**远程 Mac 已锁屏时也可以连接。** 两端都更新后，只要远端用户已登录、网络可达且权限有效，客户端会显示「远程 Mac 已锁屏」。使用中远端锁屏也会收起窗口并等待。远端解锁后会自动重新连接并同步窗口。点击「断开连接」可取消等待。本机锁屏会断开连接。MacWeave 不显示系统锁屏，也不代为解锁。

| 操作 | 效果 |
| --- | --- |
| 点另一个窗口 | 首次点击可能只切换焦点。等两端焦点一致后再输入。 |
| 拖动标题栏空白处或右下角 | 调整远端窗口位置或大小。 |
| 红色、黄色、绿色按钮 | 在远端关闭、最小化或切换全屏。用「远程窗口」菜单还原。 |
| ⌃⌘F / 四指滑动 | 切换全屏 / 在本机已建立的全屏空间之间移动。 |
| ⌃空格 | 使用本机的系统输入法快捷键。两端都需启用 ABC 和简体拼音。 |
| ⌘, / ⌘Q | 查看连接状态 / 退出客户端。远端应用继续运行。 |

使用系统简体拼音时，远端的横排候选条会跟随当前编辑窗口。按数字键选词，或单击候选再按空格确认，按 Esc 取消。候选由远端输入法生成。请同时更新两端应用。

## 当前边界

- 前台窗口使用一条硬件 HEVC 流，普通窗口也以 60 fps 为目标，按 2 倍像素采集，受 5K 像素预算约束。本机镜像窗口关闭了额外的系统阴影，以减少多窗口合成开销。后台窗口轮流更新静态预览。状态页统计提交给显示层的帧数，实际画面受硬件、内容和网络影响。
- 已有全屏窗口可以映射到本机全屏空间。符合条件时，从本机新发起的全屏可以使用最多两块临时扩展屏。退出时 macOS 可能重新安排窗口。
- 只有能确认窗口身份和焦点的窗口才可交互。其他空间、动态菜单、浮层、部分弹窗、展开的候选面板和第三方输入法可能无法完整显示。系统登录界面、受保护内容和整张桌面不在支持范围内。
- 使用了非公开的窗口标识、空间查询和虚拟显示接口。系统升级可能影响这些功能。当前不传输音频、剪贴板或文件。

配置文件位于 `~/Library/Application Support/MacWeave/Endpoint.plist`，只保存上述三项。卸载时先断开，撤销应用权限，再移除两端应用和本机配置。详见[安全与隐私](SECURITY.md)和[实现与双机检查步骤](docs/architecture.md)。

[MIT 许可证](LICENSE) · Mac 是 Apple Inc. 的商标。MacWeave 由社区独立开发，与 Apple 无隶属或赞助关系。
