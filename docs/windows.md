# MiniSkydive for Windows 10/11 (x64)

MiniSkydive runs natively on Windows 10 & Windows 11 (x64) with a lightweight native floating companion bar, a click-through full-screen ink & caption overlay (`WS_EX_LAYERED | WS_EX_TRANSPARENT`), Per-Monitor DPI Awareness v2, Win32 `SendInput` Unicode/CJK injection, and built-in local `SenseVoice-Small int8` streaming speech recognition.

## Running the upstream Windows release

The upstream v0.1.0 release includes Windows installers. This fork has no Windows installer yet. Packages from the upstream release do not include this fork's macOS API settings, Keychain storage, or localization changes.

Download the Windows installer from the [upstream v0.1.0 release](https://github.com/MiG-NJU/MiniSkydive/releases/tag/v0.1.0) and follow the upstream Windows guide.

## Run the fork from source on Windows

```bat
git clone https://github.com/hatimwen/MiniSkydive.git
cd MiniSkydive
windows\install_windows.bat
windows\start_windows.bat
```

The Windows client and backend currently use port 8790 and retain the upstream settings and UI. The fork's macOS menu bar app uses port 18879 and has separate settings.
