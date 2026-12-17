# 窗口是如何同步的

MacWeave 的两端分别负责本地窗口和远端应用。远端应用持有真实文稿和窗口状态，本机窗口展示画面并把操作送回远端。窗口清单、控制消息和视频共用一个 SSH 会话。

```mermaid
flowchart LR
  subgraph Client["本机 · MacWeave"]
    View["AppKit 窗口与菜单"]
    Decoder["HEVC 解码与预览"]
    Decoder --> View
  end
  subgraph Host["远端 · MacWeave Host"]
    Catalog["窗口清单与焦点"]
    Input["辅助功能与输入"]
    Capture["ScreenCaptureKit 采集"]
    Catalog --> Capture
    Input --> Catalog
  end
  View -->|操作| Link["OpenSSH"]
  Link -->|请求| Input
  Catalog -->|清单和菜单| Link
  Capture -->|视频与预览| Link
  Link --> Decoder
  Link --> View
```

## 一次连接

1. [Endpoint](../Sources/Client/Endpoint.m) 校验本地配置。[Link](../Sources/Client/Link.m) 将参数传给系统 SSH，指定源地址并启用非交互登录、严格主机校验，关闭转发和连接复用。远端执行的是固定命令。
2. [Bridge](../Sources/Host/Bridge.m) 通过 Launch Services 在图形会话中启动发送端，以独立临时目录内的两条命名管道转接标准输入和输出。目录仅对当前用户开放，正常退出时移除管道与目录。另一个独占锁限制每个用户同时只有一条会话。
3. [发送端入口](../Sources/Host/main.m) 核对协议版本、登录状态与两项权限。连接中定期检查锁屏、权限和心跳。结束时停止采集、释放按键与临时显示器。
4. [Catalog](../Sources/Host/Catalog.m) 将 ScreenCaptureKit 窗口与辅助功能对象按窗口 ID 对齐，生成窗口清单、父子关系和当前焦点。客户端按窗口 ID 管理 [AppKit 窗口](../Sources/Client/Windows.m)，进程 ID 变化时丢弃旧对象。
5. [Input](../Sources/Host/Input.m) 再次检查焦点和目标。鼠标按下前还检查命中位置。[菜单操作](../Sources/Host/Menu.m) 逐级核对索引、标题、可用状态和当前焦点。远端应用可能在检查后改变界面，所以操作重要文稿前仍要确认目标。

## 画面与全屏

[Capture](../Sources/Host/Capture.m) 优先给前台窗口分配硬件 HEVC 编码器。帧大小按窗口点数计算，最长边不超过 5120 像素，总量不超过 5120 × 2880，并取偶数尺寸。其他窗口轮流更新 JPEG 预览，不为每个窗口各开一条 5K 视频流。

[Wire](../Sources/Common/Wire.h) 定义 40 字节小端包头。控制信息使用 JSON。视频携带窗口 ID、流序号和 HEVC 参数集。[Decoder](../Sources/Client/Decoder.m) 在切换目标时等待关键帧，客户端过滤旧画面，再将解码结果提交给显示层。

[Displays](../Sources/Host/Displays.m) 保留远端已有全屏布局。由本机请求进入全屏时，若远端初始只有一块 2560 × 1440 点、5120 × 2880 像素、60 Hz 的非镜像主屏，并且启用了独立空间，可以按需申请最多两块临时屏。条件不满足时使用普通全屏。系统空间切换仍可能有动画。

## 如何复测

运行 `bash Tools/test.sh` 和 `bash Tools/build.sh`。自动检查不登录其他设备、不授予系统权限、不录制桌面。下列行为需要两台设备实测。

| 步骤 | 应观察到 |
| --- | --- |
| 远端打开两个无敏感信息的空白文稿，再启动客户端 | 两个窗口分别出现，菜单能区分目标。 |
| 交替点选两个文稿，分别输入短文本 | 只有选中的远端文稿发生变化。切回本机应用后输入留在本机。 |
| 在两端启用 ABC 和简体拼音，再用本机快捷键切换 | 已获得焦点的远端窗口能跟随切换。检查候选框位置和最终字符。 |
| 拖动、调整大小、最小化、还原 | 远端同步相应操作。用测试文稿核对红色按钮只关闭目标窗口。 |
| 让一个窗口全屏，四指滑动切换，再退出全屏 | 检查空间预览、目标窗口、输入焦点和临时屏回收。 |
| 在前台连续滚动，再打开连接状态 | 区分视频尺寸、显示层提交速率和显示器实际刷新率。 |
| 断开后重新连接 | 远端应用仍运行，客户端重新枚举窗口。 |

[返回使用说明](../README.md)
