# 无外接显示器的 Mac

MacWeave Display 让无头 Mac 在本机图形用户登录后拥有一块虚拟主屏。它向系统申请 2560 × 1440 点、5120 × 2880 像素、60 Hz 的 HiDPI 模式。窗口、菜单与输入仍由 MacWeave Host 按需处理。断开远控只会释放本轮使用的临时扩展屏，主屏由独立的登录进程持有。

## 安装和检查

仅在需要该主屏的远端 Mac 上执行。先确认能够通过其他方式管理这台 Mac。切换显示器可能改变窗口排列。已有的实体屏、镜像屏、多屏布局或未知的虚拟屏会阻止本组件建屏。

1. 在源码根目录执行 `bash Tools/build.sh display`。若在另一台 Mac 上编译，请把生成的应用和 `Tools/display-login.sh` 复制给目标用户。
2. 运行 `bash Tools/install.sh display`，或将 `build/MacWeave Display.app` 放到该用户的 `~/Applications/`，保持名称不变。需要更新时先停用旧登录项。
3. 在已登录的目标用户下运行以下命令。无需管理员权限。

```sh
bash Tools/display-login.sh enable
bash Tools/display-login.sh status
system_profiler SPDisplaysDataType
```

检查进程为 running，显示器名称为 MacWeave Display，模式为 5120 × 2880，界面看起来像 2560 × 1440，刷新率为 60 Hz。还应在客户端连接、切换全屏、退出全屏、断开和重连后核对主屏。实际视频帧率需要通过动态内容单独测量。

如果原来唯一的屏幕是识别到的 TailRemote 5K 虚拟屏，新屏会先作为独立扩展屏创建。确认两块都达到预期模式且没有镜像后，再通过原工具移除它自己的虚拟屏。新屏成为唯一主屏后，先验证连接和重连，再决定是否卸载旧工具。组件不会自行停用或卸载第三方应用。

## 停用和限制

```sh
bash Tools/display-login.sh disable
```

命令会停止显示进程并移除当前用户的 `~/Library/LaunchAgents/io.github.blushgo.macweave.display.plist`。若不再使用，可随后将应用移到废纸篓。无实体屏时系统可能恢复到较低的回退分辨率。

- 登录项仅在该用户的 Aqua 会话运行。它不启动远控服务，不监听网络，不申请录屏或辅助功能权限。
- 进程无法代替用户登录、解锁系统或解锁 FileVault。锁屏后，MacWeave Host 拒绝建立远控会话。显示器休眠期间可能暂时显示为非活动状态。
- 虚拟显示器依赖非公开的 macOS 接口及实测的显示器标识。若系统不提供预期能力，组件可能退出或无法选定 5K 模式。请保留其他管理方式。
- 登录时运行一次。若有外接显示器导致启动检查退出，随后拔掉显示器时需要重新启动组件。

## English

MacWeave Display maintains a virtual desktop for an already signed-in user. It requests 2560 × 1440 points with a 5120 × 2880 backing surface at 60 Hz. The host's temporary full-screen displays are independent. Actual video throughput can be lower.

1. Build with `bash Tools/build.sh display`. Run `bash Tools/install.sh display`, or place `MacWeave Display.app` in the host user's `~/Applications/`.
2. In the host user's GUI session, run `bash Tools/display-login.sh enable`. The script creates a per-user LaunchAgent and starts the display owner. No remote control service starts at login.
3. Check `bash Tools/display-login.sh status` and `system_profiler SPDisplaysDataType`. Verify the mode across connect, full screen, disconnect and reconnect.
4. Run `bash Tools/display-login.sh disable` before removing or replacing the app. Removing the only display can rearrange windows.

The app skips physical monitors, mirrored screens, existing multi-display setups and unknown display types. When migrating from a recognized single TailRemote 5K virtual screen, check the second display before retiring the original through its own app. macOS private interfaces and fallback display identifiers may change. Keep another way to manage the Mac. This process cannot sign in or unlock the Mac and requires no capture, input or network permissions.

[使用说明](../README.md) · [English README](../README.en.md)
