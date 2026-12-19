# MiniSkydive Windows 10/11 (x64) 使用指南

MiniSkydive 原生支持 Windows 10 / 11（x64），无 Electron 臃肿依赖，提供底部悬浮条、全屏鼠标穿透透明墨迹与字幕画布（`WS_EX_LAYERED | WS_EX_TRANSPARENT`）、高分屏 Per-Monitor DPI v2 零偏移坐标映射、Win32 `SendInput` 中文/Emoji 直接输入，以及内置离线 `SenseVoice-Small int8` 本地流式语音识别。

## 在 Windows 上运行上游程序

上游 v0.1.0 提供 Windows 安装包。本 fork 目前没有发布 Windows 安装包，以下流程安装上游代码，不包含 fork 的 macOS 设置、钥匙串或本地 API 变更。

1. 从[上游 v0.1.0 Release](https://github.com/MiG-NJU/MiniSkydive/releases/tag/v0.1.0)下载 Windows 安装包。
2. 按上游说明完成安装。有关运行要求请查看上游 Windows 使用说明。

## 在 Windows 上从源码运行

```bat
git clone https://github.com/hatimwen/MiniSkydive.git
cd MiniSkydive
windows\install_windows.bat
windows\start_windows.bat
```

这会在 8790 端口运行上游 Windows 界面和服务。本 fork 的 macOS 菜单栏客户端使用 18879 端口，两者的设置和语言支持目前不同。
