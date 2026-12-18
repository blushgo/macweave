<p align="center"><img src="docs/icon.png" width="104" height="104" alt="MacWeave"></p>

<h1 align="center">MacWeave</h1>

<p align="center"><strong>Multiple Macs. One workspace.</strong></p>
<p align="center"><a href="README.md">简体中文</a> · English · <a href="LICENSE">MIT</a></p>

Keep your editor open on one Mac and place a browser from another Mac next to it. The browser runs on the other machine. MacWeave presents each shareable window as an AppKit window on your local Mac, with its own position, size and full-screen Space.

> **Experimental.** Use two Macs you control. All eligible windows are shared automatically, including some windows outside the active Space. Closing a window or selecting a menu item acts on the remote app. Try a disposable document first.

## Build

Use two Apple silicon Macs running macOS 15 or newer, with the intended users signed in. Unlock both Macs for initial setup. Building requires Xcode and the macOS SDK. The apps use Objective-C and system frameworks. The current UI is in Simplified Chinese.

```sh
git clone https://github.com/blushgo/macweave.git
cd macweave
bash Tools/test.sh
bash Tools/build.sh
```

The script produces locally signed, unnotarized bundles in `build/`. To build on each Mac separately, pass `host` or `client` to the build script.

Signing defaults to ad hoc. Set `MACWEAVE_SIGN_IDENTITY` in your local environment to use an existing personal signing identity for all bundles. To install a build, quit that component and run `bash Tools/install.sh host` on the host or `bash Tools/install.sh client` on the client. The installer verifies the bundle and prints the backup path when replacing a previous version. To roll back, quit the app, move the new copy aside and put the backup at the original app path. Login items and permissions are managed separately.

For a headless host, [MacWeave Display](docs/headless-display.md#english) can maintain a 2560 × 1440 HiDPI desktop at 60 Hz across disconnects. Only the optional display component starts at GUI login, and only after explicit opt-in.

## Connect

1. On the **host**, confirm that the intended account has SSH access. On the **client**, verify the host key with the owner and check that key-based login works without prompts. Use the two Thunderbolt Bridge IPv4 addresses for a direct cable link. Replace the documentation addresses and username in this check.

   ```sh
   ssh -T -b 192.0.2.1 -o BatchMode=yes -o StrictHostKeyChecking=yes \
     -o ClearAllForwardings=yes -o ForwardAgent=no -o ForwardX11=no \
     -o ProxyCommand=none -o ControlPath=none remoteuser@192.0.2.2 true
   ```

2. Copy **MacWeave Host.app** to `~/Applications/MacWeave Host.app` in that host account. Keep the exact name. Open it to check Screen Recording and Accessibility under **System Settings → Privacy & Security**. The client will start the host for subsequent sessions.
3. Copy **MacWeave.app** to the client Mac and open it. Allow Local Network if prompted. Click **＋**. Choose an SSH service under **查找附近** or type a remote IPv4 address. Enter the remote account short name and optionally a display name. Click **保存**, then double-click the device to connect. The client chooses the most specific directly connected subnet, preferring Thunderbolt on ties. Use **高级…** to override the local IPv4. Saved connections keep that address on retry.

If the SSH check fails, resolve the connection or host identity issue first. MacWeave never accepts a new host key on your behalf. Rebuilding either app may require granting permissions again.

## Device window

The first upgrade imports your previous endpoint as the default device and preserves its preferences and unlock enrollment. New devices require manual connection by default. Right-click a row to choose a default, mark a favorite, change its position within its group, edit it or remove it. Only the default device can connect on launch.

The app menu, menu bar icon and Dock menu can switch devices. Each remote login session accepts a single viewer. A viewer can connect to multiple Macs. With both ends updated, the selected Mac supplies live video and the others send occasional previews. Switching releases held keys, closes the previous login viewer and cancels pending transfers and audio from that device. Each device has separate settings, retry state and optional Keychain enrollment.

Click the Dock icon while the client is running or choose **MacWeave → 主窗口**. Reopening the device window never starts a new connection. Double-click the device to connect or return to its desktop. You can also open an available desktop directly from the Dock menu. Closing the device window leaves the desktop running. Closing the desktop returns to the device window and keeps SSH connected.

If a connection or unlock finishes while MacWeave is in the background, the desktop opens behind your other windows once the first frame arrives. Select it or click **返回桌面** to resume live video and enter full screen if enabled.

The last video sample shows dimensions and the rate submitted to the display layer. It can remain unchanged while the desktop is idle or in preview. The SSH heartbeat round trip includes queuing on both ends and does not measure input-to-display latency.

## Native settings

Choose **MacWeave → 设置…** or press **Command-comma**. Common switches remain available in the menu. General manages the connection, launch behavior and optional automatic unlock. Display adjusts the live video size cap, frame rate target and bitrate preset. Defaults are native size up to 5K, 60 fps and balanced quality. Update both peers for live changes. These controls leave the physical display, previews and lock video unchanged.

Windows controls independent mirrors, Dock entries, whether to open the desktop on connection and whether it opens full screen. These last two choices are independent of connecting on launch. Keyboard and Mouse controls ABC/Pinyin synchronization, Command shortcuts and scroll direction. Sharing and Security shows host permissions and the current session's optional text and file transfers. Only the host can grant access. Disconnecting resets both transfer switches.

While connected, use **MacWeave** in the host menu bar to see the self-reported client name, elapsed time and sharing mode, open host settings or disconnect. Otherwise launch MacWeave Host directly. Reconnect after saving changes. Lock on manual disconnect is off by default. Enable it per device under **设置 → 通用**. Only choosing **断开连接** in an active session requests a lock. Check the result in the device window. This requires a compatible host, desktop sharing and lock screen interaction. Quitting the app, closing a desktop or losing the network does not request a lock.

## Optional desktop

To add a full desktop, open MacWeave Host on the remote Mac, check **共享主屏桌面和程序坞**, choose **完成**, and reconnect. This is off by default on the host. The viewer opens a full-screen Space for the current primary display, including its menu bar and Dock. Independent app windows stay available. The display can include notifications and other content outside those windows. Review [security and privacy](SECURITY.md) first.

Use **远程窗口** or Shift-Command-D to return to the desktop. With the desktop focused, Control-Command-F toggles local full screen and Command-W closes only that viewer.

Opening or restoring an app from the remote Dock keeps the full-screen desktop in front. Eligible windows automatically join the **远程窗口** menu. Pick a window there to switch to its independent viewer, or return to the local desktop to see those windows together.

## Work across windows

With both apps updated, you can connect while the signed-in host is locked, provided it is reachable and authorized. If it locks during a session, the client closes the mirrors and waits. Unlock the host to reconnect and refresh the window list automatically. Choose **断开连接** to cancel. Locking the client disconnects it.

**Lock screen interaction is off by default.** Update both Macs. The viewer uses the same hardware HEVC pipeline for the isolated login process, up to 2560 × 1440 at a target of 30 fps. Static screens may produce fewer frames. If either peer lacks video support, you can still wait for unlock. Review [the privacy implications](SECURITY.md#when-the-host-locks). Enable desktop sharing and **允许锁屏交互** in MacWeave Host, leave exclusions empty, save and reconnect. Select a connected, locked Mac in **我的设备** for a read-only preview of its system lock screen. Switching devices or leaving the list clears the preview. Double-click it or choose **查看锁屏** to open the interactive viewer. An explicit connection that qualifies for automatic unlock still opens the viewer for the countdown.

Verify the remote system prompt, account and keyboard layout before clicking **启用键盘**. Check that a test character appears as a dot and Delete removes it. Stop if there is no feedback. Return submits, Esc stops forwarding, and switching away also disables the keyboard. Manual input is never enrolled.

**Automatic unlock on connect is off by default.** Anyone with access to the unlocked viewer Mac may be able to unlock the remote session. Only enable it on trusted devices.

1. While connected, choose **MacWeave → 连接时自动解锁…**. Verify the account and address, enter the remote login password twice on the viewer and choose **保存到钥匙串并开启**. Requires an ABC or US layout and 1–128 printable ASCII characters.
2. Keep the viewer focused when you next connect to a locked Mac. If macOS restores the app or the viewer cannot verify a launch from Dock or Finder, click **连接远程 Mac** to connect. Press Esc or switch away to cancel the three-second countdown. A lock during use, a background connection or an automatic retry never triggers submission. Before waking the display, the foreground lock viewer prevents idle display sleep for up to 20 seconds. Leaving or closing the viewer or unlocking ends this protection early. After a confirmed automatic unlock, the new session has a separate 20-second limit while windows return. Disconnecting or locking again ends this early.
3. Without timely confirmation the option pauses. Check the system field before entering anything manually. To disable, change passwords or switch hosts, use **关闭并删除密码** in the same menu. Enroll again if needed.

MacWeave uses its existing SSH connection without Apple Screen Sharing. macOS may restrict capture or input. The client can keep waiting if either is unavailable. This feature requires an existing logged-in session and does not cover logout, first login after restart or FileVault preboot.

- Click a window to focus it. Input waits for matching focus on the host. Move by dragging an empty part of the title bar and resize from the bottom-right corner.
- Use the remote app menus or its red, yellow and green controls. **远程窗口** lists remote windows and restores minimized ones. **Control-Command-F** requests full screen. Switch local Spaces as usual.
- During secure input, the viewer displays **远端安全输入 · 键盘已暂停**. You can click a verified ordinary window outside text fields to switch apps. Password fields, system dialogs and unverifiable targets stay blocked. Keyboard and input source synchronization resume according to your preferences when secure input ends.
- Enable ABC and Simplified Pinyin on both Macs. Update both apps to see the host's compact horizontal Pinyin candidate strip next to the editing window. Use a number key to select a word, or click a candidate and press Space to confirm. Escape cancels composition. Expanded panels and third-party input methods may be unavailable.
- **Command-comma** opens settings. Choose **主窗口** for connection status. **断开连接** disconnects. **Command-Q** quits the client and leaves the host apps running.

The foreground window gets one hardware HEVC stream targeting 60 fps, up to a 5K pixel budget. Background windows receive periodic JPEG previews. The client reports frames submitted to the display layer. This measurement cannot establish the physical refresh rate or input latency.

Independent mirrors use local system shadows and the same rounded corners for previews and live video. Full-screen mirrors use square edges without shadows. Custom window shapes and decorations may differ slightly from the original.

To view just the desktop, uncheck **同步远程窗口** in the MacWeave menu. The client remembers the setting, which defaults to on. Turning sync off removes the mirrors and their local Dock entries and leaves the remote apps running. Re-enable sync to restore them without reconnecting. Desktop sharing requires the host's permission and an empty exclusion list. If no desktop is available, choose **开启窗口同步** in connection status.

Update both peers to stop sending per-window video, previews and menus while sync is off. Older hosts may still send them. The full desktop still includes content visible on the host's main display.

The Dock and ⌘Tab can show one entry per eligible remote app, up to 24 across all devices. Turn this off in the MacWeave menu. Quitting an entry hides it for the session and leaves the remote app running.

Look for the blue and purple MacWeave badge with two overlapping windows in the lower-right corner of each remote app icon. Hover for the app and device names. With both ends updated, icons come from the host even if the app is absent locally. A colored initial stands in when the icon is unavailable. Entries are temporary and close on disconnect. Avoid pinning them to the Dock.

Configure excluded bundle IDs on the host and reconnect. Any custom exclusion suspends whole-display sharing. Application audio, manual clipboard text (16 KiB) and individual files (1 MiB) require explicit opt-in on both ends. See [privacy and limits](SECURITY.md).

MacWeave uses private macOS interfaces for some window, Space and virtual display operations. Changes to macOS can break them. The desktop reflects the current Space on the primary display. The optional lock screen viewer is separate.

To uninstall, disable automatic unlock and delete its Keychain item for each device, disconnect, revoke app permissions, remove both apps and delete the client settings in `~/Library/Application Support/MacWeave/`, including `Devices.plist` and any legacy `Endpoint.plist`. See [security and privacy](SECURITY.md).

[MIT license](LICENSE). Mac is a trademark of Apple Inc. MacWeave is independent of Apple Inc. and is not endorsed by Apple.
