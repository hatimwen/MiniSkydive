<div align="center">
  <a href="https://miniskydive.github.io"><img src="assets/banner.png" width="100%" alt="MiniSkydive — 对 OpenAI Skydive 的开源探索" /></a>
  <p><strong>You Speak, I Act</strong> — 开源的 Skydive 风格桌面 Agent</p>
  <p><strong>macOS · Windows · Android Phone · MCP/Skill</strong></p>
  <p><strong>hatimwen fork · 版本 v0.2.0-hatimwen.1 · 基于 Apache-2.0 授权的上游 MiniSkydive</strong></p>
  <p>
    <a href="#从源码构建"><img src="https://img.shields.io/badge/macOS-14%2B%20(源码构建)-0ea5e9?style=flat-square&logo=apple&logoColor=white" alt="macOS App (源码构建)" /></a>
    <a href="docs/windows.zh-CN.md"><img src="https://img.shields.io/badge/Windows-10%2F11%20x64%20(.exe)-0078d4?style=flat-square&logo=windows11&logoColor=white" alt="Windows App (.exe)" /></a>
    <a href="docs/phone.zh-CN.md"><img src="https://img.shields.io/badge/Phone-Android%20(.apk%20%2F%20ADB)-65a30d?style=flat-square&logo=android&logoColor=white" alt="Android Phone" /></a>
    <br />
    <a href="plugin/skydive-computer-use"><img src="https://img.shields.io/badge/Plugin%20%26%20Skill-MCP%20%2F%20SKILL.md-7c3aed?style=flat-square" alt="MCP Plugin & Skill" /></a>
    <a href="#开放模型配置url--model--token"><img src="https://img.shields.io/badge/API-OpenAI--Compatible-334155?style=flat-square" alt="OpenAI-Compatible API" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-Apache%202.0-475569?style=flat-square" alt="Apache-2.0 License" /></a>
    <a href="#交流群"><img src="https://img.shields.io/badge/WeChat-%E4%BA%A4%E6%B5%81%E7%BE%A4-07c160?style=flat-square&logo=wechat&logoColor=white" alt="加入 MiniSkydive 微信交流群" /></a>
  </p>

  <p>
    <a href="README.en.md">English</a> &nbsp;|&nbsp; <strong>简体中文</strong>
  </p>
</div>

<p align="center">
  [<a href="https://miniskydive.github.io">🌐 项目主页</a>] &nbsp;|&nbsp; [<a href="https://youtu.be/d3icdHYXgNI">📽️ 演示视频（中文）</a>] &nbsp;|&nbsp; [<a href="https://youtu.be/8TUHeB0NAtU">📽️ Demo Video (English)</a>]
</p>
<p align="center">
  
https://github.com/user-attachments/assets/1f8a1316-9ca6-4552-9b19-08eb231611d2

</p>

<p align="center">
  <b>🔊 请开启声音，以享受完整体验!</b>
</p>

<br />

<p align="center">
  <img src="assets/framework.zh-CN.svg" alt="MiniSkydive 核心能力" width="100%" />
</p>

<br />

## 方法架构

<p align="center">
  <img src="assets/method.zh-CN.svg" alt="MiniSkydive 方法架构图" width="100%" />
</p>

- **实时流式交互（话未说完先动手）**：持续监听语音与屏幕变化——话没说完即可提前开始动作，屏幕出现新状态自动触发响应，随时开口就能打断。
- **快执行 + 慢思考**：快模式跳过思维链，直接执行桌面操作与实时回复；慢思考模式负责检查任务是否真正完成、回溯历史画面与调用命令行工具，且思考期间后台持续记录屏幕变化，不漏掉动态画面。
- **Computer Memory（跨软件长程记忆）**：**记忆的边界，在于电脑的边界**——打破软件壁垒，电脑上访问过的网页、本地文件、文档、聊天、终端与 IDE 内容都能按时间段随时回溯。

<br />

## 开放模型配置（URL / Model / Token）

视觉模型支持 **Chat Completions** 与 **Responses** 两种 API 格式。可在 macOS 应用中点击 **从 CC Switch 导入**，读取当前选中的 Codex 服务商。导入后保留原 API 格式和模型供选择，默认模型为 `gpt-6.1-terra`。API 密钥保存在 macOS 钥匙串，运行引擎必须连接本机 MiniSkydive 服务。也可以自行设置 **API 格式**、**API Base URL**、**Model** 与 **API Token**：

| 配置方式 | 使用方法 |
| :--- | :--- |
| **macOS App 界面** | 点击悬浮栏的钥匙图标或菜单栏图标 → **设置与 API** → 选择 API 格式，填写地址、模型和密钥 → **保存并应用**。新安装默认暂停并使用预演模式，麦克风和屏幕采集保持关闭。 |
| **CC Switch** | 点击 **从 CC Switch 导入**。MiniSkydive 只读取当前选中的 Codex 服务商。保存时会将密钥写入 macOS 钥匙串。 |
| **本地 `.env.local`** | `cp .env.example .env.local` 并配置 `SKYDIVE_API_FORMAT`、`SKYDIVE_API_BASE_URL`、`SKYDIVE_MODEL`、`SKYDIVE_API_TOKEN`（已被 Git 忽略） |
| **项目 [`config.toml`](config.toml)** | 编辑 `[llm]` 段落中的 `api_format`、`base_url`、`model`、`api_key_env` |
| **运行时 HTTP 接口** | 无需重启，通过 `GET` / `POST http://127.0.0.1:18879/v1/config` 动态热切换 |

```bash
# 示例：运行时动态修改视觉推理模型（及可选远程 ASR）配置
curl -X POST http://127.0.0.1:18879/v1/config \
  -H "Content-Type: application/json" \
  -d '{
    "url": "https://api.example.com/v1",
    "model": "gpt-6.1-terra",
    "api_format": "responses",
    "token": "sk-your-vision-llm-api-key",
    "asr": {
      "mode": "local"
    }
  }'
```

> **模型配置说明：**
> - **视觉推理大模型**：所选模型**必须支持视觉/图像输入**。API 格式要和服务商匹配，可使用 `/v1/chat/completions` 或 `/v1/responses`。
> - **语音识别模型（ASR）**：**默认内置本地 `SenseVoice-Small int8` 流式语音模型**（本机 CPU 约 `20 ms` 实时切片、零 API Key 开箱即用、首次运行自动缓存）；同时支持在 App 界面随时切换为 **Remote API** 并单独配置独立 ASR Key（如在 [硅基流动 SiliconFlow](https://cloud.siliconflow.cn) 获取 `FunAudioLLM/SenseVoiceSmall` 的 API Key）。

<br />

## 快速开始

<div align="center">
<table>
  <tr>
    <td align="center" width="25%">
      <img src="assets/platforms/macos.svg" width="38" height="38" alt="macOS" /><br />
      <strong>macOS</strong><br />
      <sub>源码构建</sub><br />
      <a href="#从源码编译运行">macOS App (.app)</a>
    </td>
    <td align="center" width="25%">
      <img src="assets/platforms/windows.svg" width="38" height="38" alt="Windows" /><br />
      <strong>Windows</strong><br />
      <sub>源码运行</sub><br />
      <a href="docs/windows.zh-CN.md">Windows 10/11 x64 指南</a>
    </td>
    <td align="center" width="25%">
      <img src="assets/platforms/android.svg" width="38" height="38" alt="Phone" /><br />
      <strong>Phone</strong><br />
      <sub>上游安装包</sub><br />
      <a href="https://github.com/MiG-NJU/MiniSkydive/releases/tag/v0.1.0">Android (.apk)</a> · <a href="docs/phone.zh-CN.md">指南</a>
    </td>
    <td align="center" width="25%">
      <img src="assets/platforms/plugin.svg" width="38" height="38" alt="Skill & Plugin" /><br />
      <strong>Skill / Plugin</strong><br />
      <sub>✓ MCP 与通用 Skill</sub><br />
      <a href="plugin/skydive-computer-use">MCP 插件</a> · <a href="plugin/skydive-computer-use/skills/skydive-computer-use/SKILL.md">SKILL.md</a>
    </td>
  </tr>
</table>
</div>

**方式一 · 直接下载桌面端安装包（macOS `.dmg` 与 Windows `.exe`）**

原版 macOS、Windows 与 Android 安装包位于[上游 v0.1.0 Release](https://github.com/MiG-NJU/MiniSkydive/releases/tag/v0.1.0)，不包含本 fork 的本机连接、钥匙串和中文界面改动。本 fork 目前没有发布安装包。macOS 可按下方步骤本机编译，Windows 可参照 [Windows 指南](docs/windows.zh-CN.md)运行源码。

**从源码编译运行**

**环境要求：** macOS 14+、Xcode Command Line Tools、Python 3.11+（或 `uv`）。

```bash
git clone https://github.com/hatimwen/MiniSkydive.git
cd MiniSkydive

# 安装 Python 依赖并编译 macOS 菜单栏应用
./install.sh

# 打开本地构建产物
open app/build/MiniSkydive.app
```

默认引擎地址为 `ws://127.0.0.1:18879/v1/session`。使用本 fork 构建时请在 API 设置中连接本机引擎。

> 本 fork 的 macOS 首次启动默认暂停、处于预演模式，并关闭麦克风与屏幕采集。检查 API 地址和系统权限后，可从悬浮栏手动开启。Android/ADB、Windows 和持续语音相关界面主要沿用上游，尚未完成同等程度的中文界面调整。

<br />

## 快捷键与常用命令

| 快捷键 | 功能 | 命令 | 说明 |
| :--- | :--- | :--- | :--- |
| `Esc` | 清除屏幕标注并退出绘画模式，或中止当前任务 | `./start_app.sh` | 启动桌面助手与本地服务 |
| `Esc × 2` | 暂停 7×24 监听 | `./start_app.sh doctor` | 检查接口连通性与系统权限 |
| `⌃Space` | 静音 / 恢复麦克风 | `./start_app.sh stop` | 停止应用与本地服务 |
| `⌥Space` | 显示 / 隐藏控制面板 | `.venv/bin/pytest -v` | 运行测试套件 |
| `⌥D` | 开启 / 退出屏幕绘画模式 | `./app/scripts/bundle.sh` | 重新构建 macOS 应用 |

点击悬浮栏上的画笔图标（或按 `⌥D`），即可开启 Metal 屏幕绘画、切换画笔与荧光笔、更改颜色、清除墨迹，或按需开启将回复同步到底部字幕条。显式 `caption` 指令始终通过底部字幕条呈现（macOS 26 使用液态玻璃效果，macOS 14–15 使用模糊背景），默认保留原有悬浮栏回复卡片交互。

试试说「在屏幕上圈出这个按钮」来标注屏幕，或者说「在 Freeform 里画一个圆」来操作画板。说「清除画笔」即可清除屏幕标注。

<br />

## 交流群

微信扫描下方二维码，加入 MiniSkydive 交流群（二维码 2026 年 12 月 25 日前有效）。

<p>
  <a href="assets/wechat-group.jpg"><img src="assets/wechat-group.jpg" width="320" alt="MiniSkydive 交流群微信二维码" /></a>
</p>

<br />

## 致谢

衷心感谢 **SkyDive** 在 macOS 桌面操控、原生悬浮交互设计与桌面智能体架构方面提供的优秀工作与启发。

## 开源协议

本仓库是 [MiG-NJU/MiniSkydive](https://github.com/MiG-NJU/MiniSkydive) 的独立开发 fork，使用 [Apache-2.0 License](LICENSE)。本 fork 的提交和版本号使用 Hatimwen 标识。上游版权和授权声明保留在仓库中。
