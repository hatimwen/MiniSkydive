<div align="center">
  <a href="https://miniskydive.github.io"><img src="assets/banner.png" width="100%" alt="MiniSkydive — An Open-Source Exploration of OpenAI's Skydive" /></a>
  <p><strong>You Speak, I Act</strong> — An open-source Skydive style desktop agent</p>
  <p><strong>macOS · Windows · Android Phone · MCP/Skill</strong></p>
  <p><strong>hatimwen fork · version v0.2.0-hatimwen.1 · based on the Apache-2.0 licensed MiniSkydive upstream</strong></p>
  <p>
    <a href="#build-from-source"><img src="https://img.shields.io/badge/macOS-14%2B%20(source%20build)-0ea5e9?style=flat-square&logo=apple&logoColor=white" alt="macOS App (source build)" /></a>
    <a href="docs/windows.md"><img src="https://img.shields.io/badge/Windows-10%2F11%20x64%20(.exe)-0078d4?style=flat-square&logo=windows11&logoColor=white" alt="Windows App (.exe)" /></a>
    <a href="docs/phone.md"><img src="https://img.shields.io/badge/Phone-Android%20(.apk%20%2F%20ADB)-65a30d?style=flat-square&logo=android&logoColor=white" alt="Android Phone" /></a>
    <br />
    <a href="plugin/skydive-computer-use"><img src="https://img.shields.io/badge/Plugin%20%26%20Skill-MCP%20%2F%20SKILL.md-7c3aed?style=flat-square" alt="MCP Plugin & Skill" /></a>
    <a href="#open-api-configuration-url-model--token"><img src="https://img.shields.io/badge/API-OpenAI--Compatible-334155?style=flat-square" alt="OpenAI-Compatible API" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-Apache%202.0-475569?style=flat-square" alt="Apache-2.0 License" /></a>
    <a href="#community"><img src="https://img.shields.io/badge/WeChat-Group-07c160?style=flat-square&logo=wechat&logoColor=white" alt="Join the MiniSkydive WeChat group" /></a>
  </p>

  <p>
    <strong>English</strong> &nbsp;|&nbsp; <a href="README.md">简体中文</a>
  </p>
</div>

<p align="center">
  [<a href="https://miniskydive.github.io">🌐 Project Homepage</a>] &nbsp;|&nbsp; [<a href="https://youtu.be/8TUHeB0NAtU">📽️ Demo Video (English)</a>] &nbsp;|&nbsp; [<a href="https://youtu.be/d3icdHYXgNI">📽️ 演示视频（中文）</a>]
</p>
<p align="center">

https://github.com/user-attachments/assets/1f8a1316-9ca6-4552-9b19-08eb231611d2

</p>

<p align="center">
  <b>🔊 Sound ON for the full experience!</b>
</p>

<br />

<p align="center">
  <img src="assets/framework.svg" alt="MiniSkydive Core Capabilities" width="100%" />
</p>

<br />

## Method

<p align="center">
  <img src="assets/method.svg" alt="MiniSkydive Method Overview" width="100%" />
</p>

- **Real-Time Streaming (Act Before You Finish)**: Listens to your voice and watches screen changes continuously — starting actions before you finish speaking, reacting automatically when the screen updates, and stopping immediately whenever you interrupt.
- **Fast Action &amp; Deep Planning**: Fast mode executes GUI actions and voice replies immediately without thinking delay; planning mode checks whether the task actually succeeded, recalls past screens, and runs shell tools while new frames keep recording in the background.
- **Computer Memory**: *The boundary of memory is the boundary of your computer* — breaking app silos so anything accessible on your Mac (browsers, local files, docs, chats, terminals, and IDEs) can be remembered and recalled by time range.

<br />

## Open API Configuration (URL, Model &amp; Token)

Use compatible **Chat Completions** or **Responses** vision APIs. In the macOS app, use **Import from CC Switch** to read the currently selected Codex provider. Imported endpoints retain their API format and model as a suggestion, and the selected model defaults to `gpt-6.1-terra`. API credentials are stored in the macOS Keychain. The runtime connection must point to the local MiniSkydive backend.

| Method | How to Configure |
| :--- | :--- |
| **macOS App UI** | Click the key icon in the floating bar or the menu bar icon → **Settings &amp; API** → choose API format, set the URL, model, and key → **Save &amp; Apply**. New installs start paused in Dry Run with microphone and screen capture off. |
| **CC Switch** | Click **Import from CC Switch** in the API panel or Settings. MiniSkydive reads only the selected Codex provider. Saving stores the key in the macOS Keychain. |
| **Local `.env.local`** | `cp .env.example .env.local` and set `SKYDIVE_API_FORMAT`, `SKYDIVE_API_BASE_URL`, `SKYDIVE_MODEL`, `SKYDIVE_API_TOKEN` *(git-ignored)* |
| **Project [`config.toml`](config.toml)** | Edit `api_format`, `base_url`, `model`, and `api_key_env` under `[llm]` |
| **Runtime HTTP API** | Live-switch without restarting via `GET` / `POST http://127.0.0.1:18879/v1/config` |

```bash
# Example: live-update Vision LLM (and optional remote ASR) at runtime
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

> **Model Requirements:**
> - **Vision Reasoning LLM**: Must support **vision / image input**. Select the API format that matches your provider, either `/v1/chat/completions` or `/v1/responses`.
> - **Speech Recognition (ASR)**: Supports built-in on-device streaming ASR (`SenseVoice-Small int8`) and a remote API with an independent ASR key. The local model is downloaded and cached on first use.

<br />

## Quick Start

<div align="center">
<table>
  <tr>
    <td align="center" width="25%">
      <img src="assets/platforms/macos.svg" width="38" height="38" alt="macOS" /><br />
      <strong>macOS</strong><br />
      <sub>Source build</sub><br />
      <a href="#build-from-source">Build from source</a>
    </td>
    <td align="center" width="25%">
      <img src="assets/platforms/windows.svg" width="38" height="38" alt="Windows" /><br />
      <strong>Windows</strong><br />
      <sub>Source build</sub><br />
      <a href="docs/windows.md">Windows 10/11 x64 guide</a>
    </td>
    <td align="center" width="25%">
      <img src="assets/platforms/android.svg" width="38" height="38" alt="Phone" /><br />
      <strong>Phone</strong><br />
      <sub>Upstream package</sub><br />
      <a href="https://github.com/MiG-NJU/MiniSkydive/releases/tag/v0.1.0">Android (.apk)</a> · <a href="docs/phone.md">Guide</a>
    </td>
    <td align="center" width="25%">
      <img src="assets/platforms/plugin.svg" width="38" height="38" alt="Skill & Plugin" /><br />
      <strong>Skill / Plugin</strong><br />
      <sub>✓ MCP &amp; Universal Skill</sub><br />
      <a href="plugin/skydive-computer-use">MCP Server</a> · <a href="plugin/skydive-computer-use/skills/skydive-computer-use/SKILL.md">SKILL.md</a>
    </td>
  </tr>
</table>
</div>

**Option 1 · Native App Installers (macOS `.dmg` &amp; Windows `.exe`)**

The upstream macOS, Windows, and Android packages are available in the [upstream v0.1.0 Release](https://github.com/MiG-NJU/MiniSkydive/releases/tag/v0.1.0). They do not include this fork's local connection, Keychain, or Chinese UI changes. This fork has no published installers yet. Build the current macOS app from source below, or follow the [Windows guide](docs/windows.md) to package it locally.

**Build from Source**

**Requirements:** macOS 14+ (Apple Silicon recommended), Xcode Command Line Tools, and Python 3.11+ (or `uv`).

```bash
git clone https://github.com/hatimwen/MiniSkydive.git
cd MiniSkydive

# Install the Python runtime and build the macOS menu bar app
uv venv --python 3.12 .venv
uv pip install --python .venv/bin/python -e .
uv pip install --python .venv/bin/python --no-deps silero-vad
SKYDIVE_NO_REGISTER=1 ./app/scripts/bundle.sh

# Open the local build
open app/build/MiniSkydive.app
```

The default backend is `ws://127.0.0.1:18879/v1/session`. Connect the app to the local backend before saving API settings. Windows source instructions are in the Windows guide. The self-contained Windows package currently follows the upstream 8790 configuration.

> The macOS app built from this fork starts paused in Dry Run, with microphone and screen capture off. Review the API settings and system permissions before enabling them. Android/ADB, Windows, and continuous voice screens still mostly use upstream UI and have not received the same localization work.

<br />

## Shortcuts &amp; Commands

| Shortcut | Action | Command | Purpose |
| :--- | :--- | :--- | :--- |
| `Esc` | Clear screen ink and exit Draw mode, or stop the current task | `./start_app.sh` | Launch agent &amp; menu bar app |
| `Esc × 2` | Pause 7×24 listening | `./start_app.sh doctor` | Check endpoints &amp; permissions |
| `⌃Space` | Mute / unmute mic | `./start_app.sh stop` | Stop app &amp; local runtime |
| `⌥Space` | Toggle control panel | `.venv/bin/pytest -v` | Run test suite |
| `⌥D` | Toggle drawing on screen | `./app/scripts/bundle.sh` | Rebuild the macOS app |

Click the paintbrush on the floating bar (or press `⌥D`) to draw on screen with a Metal pen or marker, change colors, clear ink, or optionally route replies to the bottom caption bar. Explicit `caption` overlays always display in the bottom bar (Liquid Glass on macOS 26, blurred backdrop on macOS 14–15), while standard voice/reply cards keep the default floating bar UX.

Try “Circle this button on screen” for a temporary overlay, or “Draw a circle in Freeform” to draw inside the app. Say “clear ink” to remove the overlay.

<br />

## Community

Scan the QR code with WeChat to join the MiniSkydive Discussion Group before December 25, 2026.

<p>
  <a href="assets/wechat-group.jpg"><img src="assets/wechat-group.jpg" width="320" alt="WeChat QR code for the MiniSkydive Discussion Group" /></a>
</p>

<br />

## Acknowledgments

We gratefully acknowledge **SkyDive** for its pioneering work and inspiration in macOS computer-use interaction, native overlay design, and desktop agent architecture.

## License

This repository is an independent development fork of [MiG-NJU/MiniSkydive](https://github.com/MiG-NJU/MiniSkydive), released under the [Apache-2.0 License](LICENSE). Hatimwen identifies fork commits and versions. Upstream copyright and license notices remain in the repository.
