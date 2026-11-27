# Adb Swift

A native macOS app for working with Android devices over ADB, written in SwiftUI.
It wraps `adb`, `scrcpy` and the Android emulator in a single window, and adds a menu bar icon
for the things you do all day: phone mirroring and clipboard sync.

Available in English and Spanish, with light and dark mode.

## Features

- **Menu bar icon**: pick the active device, turn mirroring, clipboard sync and screen recording on or off,
  copy a phone screenshot, install an APK, send files, open any app on the phone,
  open the link on your Mac clipboard on the phone, and move a USB device to Wi-Fi in one click.
- **Drop files to send them**: drop files on the main window or on the Dock icon (or use *Open With → Adb Swift* in Finder).
  APKs are installed; anything else is copied to the phone's *Download* folder.
- **Several phones at once**: with more than one device connected, the menu bar mirrors each one separately,
  and the docked control bar acts on the phone whose window is in front.
- **Screen recording**: records the phone screen (video only) to an MP4 on your Desktop and shows it in Finder when you stop.
- **One-click Wi-Fi**: with the phone plugged in by USB and on the same network, *Connect over Wi-Fi* switches adb to
  TCP/IP and connects, so you can unplug the cable.
- **Automation** (in Settings): open at login, notify when a device connects or disconnects,
  and start mirroring or clipboard sync automatically when a device connects.
- **One-click mirroring** via `scrcpy`, with a floating control bar docked to the mirroring window
  (back, home, recents, power, volume, notifications, quick settings, screenshot).
  USB and Wi-Fi keep separate quality profiles (resolution, bitrate, FPS, buffering).
- **Background clipboard sync**: two-way Mac ⇄ Android clipboard without opening a mirroring window.
  Items that password managers mark as concealed or transient are never sent to the phone.
- **Device manager**: USB and Wi-Fi devices, wireless pairing (`adb pair` / `adb connect`),
  switch to TCP/IP mode, start and wipe Android emulators (AVDs).
- **Overview**: model, Android version, CPU, screen, storage, memory, battery, Wi-Fi IP;
  root toggle, port forwarding (`adb forward` / `adb reverse`) and a remote control.
- **Files**: browse the device file system, upload and download with drag and drop, rename, delete, preview.
- **Applications**: list user and system apps, install APKs (drag and drop), uninstall, launch,
  force stop, clear data, enable or disable, export the APK.
- **Processes** and **Performance**: live process list with kill, and CPU / memory / temperature charts.
- **Logcat**: live log stream with level, tag and text filters, pause and export.
- **Shell**: interactive `adb shell` with history and a persistent working directory.
- **Layout Inspector**: view hierarchy from `uiautomator dump`, highlighted on a screenshot, with tap simulation.
- **Screenshot**, **WebView** debugging sockets, and **Bugreport** quick diagnostics or full `.zip` reports.

## Language and appearance

- **Language**: the app follows your macOS language (English or Spanish; any other language falls back to English).
  To use a different language for this app only, open **System Settings → General → Language & Region → Applications**,
  add **Adb Swift** and pick a language, then relaunch the app.
- **Appearance**: follows the system light or dark mode by default. To force one, open **Settings** (`⌘,`)
  and pick **System**, **Light** or **Dark**.

## Install from a release

1. Download `Adb-Swift.zip` from the [latest release](https://github.com/roinuj39/adb-swift/releases/latest) and unzip it.
2. Move `Adb swift.app` to `/Applications`.
3. The app is not notarized, so macOS blocks the first launch. Either right-click the app, choose **Open** and confirm,
   or remove the quarantine flag:

   ```bash
   xattr -dr com.apple.quarantine "/Applications/Adb swift.app"
   ```

4. Install `adb` and `scrcpy` as described in [Requirements](#requirements).

## Requirements

- macOS 27 or later
- Xcode 27 or later (to build)
- [Homebrew](https://brew.sh) (recommended, to install the tools below)
- `adb` (required):

  ```bash
  brew install --cask android-platform-tools
  ```

- `scrcpy` (needed for mirroring and clipboard sync):

  ```bash
  brew install scrcpy
  ```

- Android Studio's emulator (optional, only to start AVDs from the app)

The app looks for the tools in `$ANDROID_HOME`, `$ANDROID_SDK_ROOT`, `~/Library/Android/sdk`,
`/opt/homebrew/bin` and `/usr/local/bin`. If yours live elsewhere, pick the binaries in
**Settings → Tools** (`⌘,`) with the *Choose…* button.

## Build from source

1. Clone the repository:

   ```bash
   git clone https://github.com/roinuj39/adb-swift.git
   ```

2. Open `Adb swift.xcodeproj` in Xcode.
3. Select the **Adb swift** scheme and press `⌘R` to run, or build from the command line:

   ```bash
   xcodebuild -scheme "Adb swift" -configuration Release -derivedDataPath build
   ```

4. To install, copy `build/Build/Products/Release/Adb swift.app` to `/Applications`.

Signing is set to *Automatic*. To run on your own Mac, pick your personal team under
**Signing & Capabilities**, or sign to run locally.

The app is not sandboxed on purpose: it has to launch `adb`, `scrcpy` and `emulator` as child processes.

## Phone setup

1. On the phone, open **Settings → About phone** and tap **Build number** seven times to enable Developer options.
2. In **Developer options**, turn on **USB debugging**.
3. Connect the phone by USB and accept the *Allow USB debugging* prompt.
4. The device appears in the app (and in the menu bar menu) within a few seconds.

For Wi-Fi, either turn on **Wireless debugging** and pair from the device manager,
or connect once by USB and use the TCP/IP option in the device manager.
When the same phone is connected over USB and Wi-Fi, mirroring prefers USB for lower latency.

## Keyboard shortcuts

| Shortcut | Action |
| :-- | :-- |
| `⌘⇧M` | Start or stop mirroring |
| `⌘⇧C` | Turn clipboard sync on or off |
| `⌘⇧R` | Start or stop screen recording |
| `⌘⇧S` | Copy a screenshot of the active device |
| `⌘R` | Refresh the device list |
| `⌘⇧D` | Open the device manager (Wi-Fi pairing, AVDs) |
| `⌘1` … `⌘9` | Switch to one of the first nine panels (in sidebar order) |
| `⌘K` | Clear the current panel (Logcat, Shell, Performance charts) |
| `⌘L` | Type a path in the Files panel |
| `↑` / `↓` | Recall previous commands in the Shell panel |
| `⌘+` / `⌘−` / `⌘0` | Zoom in, zoom out, fit the screenshot to the window |
| `⌫` | Delete the selected file or terminate the selected process (asks first) |
| `⌘,` | Settings |

Destructive actions (deleting files, uninstalling apps, clearing app data, killing processes, rebooting)
always ask for confirmation. Logcat and Shell keep streaming and keep their history while you visit other panels.

## How clipboard sync works

Clipboard sync runs the `scrcpy-server` that ships with your installed `scrcpy`, with video and audio
turned off, and speaks its control protocol directly. The phone pushes clipboard changes to the Mac,
and the Mac pasteboard is checked every half second for changes to send back. The server version is
read from the same `scrcpy` binary, so keep both from the same install.

## License

Adb Swift is released under the [MIT License](LICENSE).

Third-party notes:

- `adb`, `scrcpy` and the Android emulator are not bundled; the app runs the copies installed on your Mac.
  `scrcpy` is © Genymobile and Romain Vimont, licensed under Apache 2.0.
- The Android robot in the app icon is reproduced or modified from work created and shared by Google
  and used according to terms described in the Creative Commons 3.0 Attribution License.
- Android is a trademark of Google LLC. This project is not affiliated with or endorsed by Google.
