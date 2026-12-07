# FreeRec

FreeRec is a portable Windows x64 app for taking screenshots and recording your screen. It saves captures locally and has no account requirement, monthly screenshot quota, or built-in recording time limit.

**[Download FreeRec for Windows x64](https://github.com/Munsif-Ali/screen_rec/releases/latest/download/FreeRec-Windows-x64.zip)** · [Release notes](https://github.com/Munsif-Ali/screen_rec/releases/latest)

## Features

- **Floating controls** — A draggable, always-on-top launcher with hover shortcuts for screenshots and recording. Pin the branded tab or unpin it to show a small logo at rest.
- **Capture sources** — Choose a rectangular area, a specific window, or the entire desktop across monitors. Area selection shows crosshairs, a circular 5× magnifier, and live width and height rulers.
- **Screenshot editor** — Preview a capture before saving. Add freehand marks, lines, arrows, rectangles, ellipses, highlights, or text. Choose colors and sizes, undo or redo edits, and toggle an alignment grid.
- **PNG and clipboard** — Select **Save PNG** to write the edited image or **Copy image** to paste it into another app. Closing or copying the preview leaves no screenshot file behind.
- **MP4 recording** — Record with an elapsed-time display, a visible mouse pointer, and optional microphone input. Available disk space limits recording length.
- **Windows integration** — Reopen FreeRec from its system tray icon. Click a save notification to select the PNG or MP4 in File Explorer.

## Download and run

1. [Download `FreeRec-Windows-x64.zip`](https://github.com/Munsif-Ali/screen_rec/releases/latest/download/FreeRec-Windows-x64.zip).
2. Right-click the downloaded ZIP in File Explorer and select **Extract All…**. Choose a destination and extract the entire archive.
3. Open the extracted folder and double-click **`freerec.exe`**. The original v1.0.0 archive uses the filename `screen_rec.exe`.
4. Keep the executable, `flutter_windows.dll`, and the `data` folder together. To move FreeRec, move the entire extracted folder.

Screenshots work immediately. For video recording, set up FFmpeg below. FreeRec usually saves files to **Pictures → FreeRec**, using the Windows Pictures folder for your account.

### Set up FFmpeg for recording

1. Download and extract a Windows x64 build linked from the [FFmpeg download page](https://ffmpeg.org/download.html). FreeRec uses the `gdigrab` input and `libx264` encoder. Window recording also requires `gdigrab` support for `hwnd=` inputs.
2. In Windows, search for **Edit environment variables for your account**. Edit your user **Path**, select **New**, and add the folder containing `ffmpeg.exe`, typically the extracted FFmpeg `bin` folder.
3. Open a new PowerShell window and run `ffmpeg -version` to confirm Windows can find it. Exit and reopen FreeRec after changing your Path.

The **Microphone** switch uses the first audio input FFmpeg lists through DirectShow. Enable microphone access for desktop apps in Windows if the device is missing. System audio capture is currently unavailable.

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| `Ctrl + Alt + F9` | Take a screenshot using the selected capture source |
| `Ctrl + Alt + F10` | Start or stop a recording |
| `Ctrl + Alt + F11` | Open the full FreeRec panel |
| `Esc` | Cancel an active area or window selection |

The global shortcuts work while FreeRec is running, including when its panel is collapsed. If a shortcut has no effect, check whether another app already uses it.

## Build from source

Install Flutter and Visual Studio with the **Desktop development with C++** workload. Follow the [Flutter Windows setup guide](https://docs.flutter.dev/platform-integration/windows/setup) to verify the toolchain.

Run these commands from the repository root on Windows:

```powershell
flutter doctor -v
flutter pub get
flutter test
flutter run -d windows
```

To build and package the x64 release:

```powershell
flutter build windows --release
$release = 'build/windows/x64/runner/Release'
$files = 'freerec.exe', 'flutter_windows.dll', 'native_assets.json', 'data' |
  ForEach-Object { Join-Path $release $_ }
Compress-Archive -LiteralPath $files -DestinationPath 'build/FreeRec-Windows-x64.zip' -Force
```

The executable and its runtime files are under `build/windows/x64/runner/Release/`. Test the packaged ZIP by extracting it to a separate folder and launching the executable from there.

## Publish a GitHub release

1. Push the source code and this README to your GitHub repository. The `build/` folder is ignored by Git.
2. In the repository’s **Releases** section, create a draft release and choose or create a version tag, such as `v1.0.0`.
3. Add release notes and attach `build/FreeRec-Windows-x64.zip` as a release asset. GitHub also generates source archives from the tag. Windows users should download the FreeRec asset.
4. Publish the release when the asset is uploaded and the notes are ready. [GitHub Releases guide](https://docs.github.com/en/repositories/releasing-projects-on-github/managing-releases-in-a-repository)

## Project layout

- `lib/main.dart` starts the app. `lib/app/` contains the app shell and branding.
- `lib/features/capture/` contains the capture workflow and floating controls.
- `lib/features/editor/` contains the preview, annotation tools, rendering, and export.
- `lib/platform/windows/` contains the Dart interface to Windows capture and window controls.
- `windows/runner/` contains the native capture, tray, notification, and shortcut integration.

To report a problem, open a GitHub issue with your Windows version, FreeRec release tag, capture mode, and any error message. For recording issues, include the output of `ffmpeg -version`.
