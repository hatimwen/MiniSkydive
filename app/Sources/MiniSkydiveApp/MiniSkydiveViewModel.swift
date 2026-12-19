import AppKit
import ApplicationServices
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import MiniSkydiveKit
import SwiftUI

/// Central `@MainActor` state store driving the Floating Bar, Menu Bar, Settings, History,
/// OverlayController, BrainLauncher, and SkydiveSessionClient.
@MainActor
final class MiniSkydiveViewModel: ObservableObject {
    private let defaults = UserDefaults.standard
    private let llmKeyAccount = "vision_llm_api_key"
    private let asrKeyAccount = "remote_asr_api_key"

    let brainLauncher = BrainLauncher()
    let session: SkydiveSessionClient
    let overlay = OverlayController()
    let hotkeys = GlobalHotkeyMonitor()

    // Connection & live runtime state
    @Published var connection: ConnectionStatus = .offline
    @Published var connectionNote: String? = nil
    @Published var phase: AgentPhase = .idle
    @Published var phaseLabel: String = "Listening"
    @Published var phaseDetail: String? = nil
    @Published var liveEnabled: Bool = false
    private var requestedLive = false
    @Published var isSpeaking: Bool = false
    @Published var micLevel: Float = 0
    @Published var draftText: String = ""
    @Published var appLanguage: String {
        didSet { defaults.set(appLanguage, forKey: "ms.language") }
    }
    @Published var bubble: LiveBubble? = nil
    @Published var tasks: [TaskRecord] = []
    @Published var activeTask: TaskRecord? = nil

    // Persisted configuration
    @Published var brainWSURL: String {
        didSet { defaults.set(brainWSURL, forKey: "ms.brainWSURL") }
    }
    @Published var driveMode: Bool {
        didSet {
            defaults.set(driveMode, forKey: "ms.driveMode")
            session.setDriveMode(driveMode)
        }
    }
    @Published var letModelSeeOwnWindow: Bool {
        didSet {
            defaults.set(letModelSeeOwnWindow, forKey: "ms.seeOwnWindow")
            session.setIncludeOwnWindows(letModelSeeOwnWindow)
            overlay.setVisibleToCapture(letModelSeeOwnWindow)
        }
    }
    @Published var routeRepliesToCaptions: Bool {
        didSet {
            defaults.set(routeRepliesToCaptions, forKey: "ms.routeCaptions")
            overlay.model.routeRepliesToCaptions = routeRepliesToCaptions
        }
    }

    // Vision LLM + ASR API config
    @Published var llmBaseURL: String = "" {
        didSet {
            if !isSyncingBackendConfig { hasSavedLLMToken = !llmCredentialURL.isEmpty && llmCredentialURL == llmBaseURL }
            markConfigDraftChanged()
        }
    }
    @Published var llmModel: String = "gpt-6.1-terra" { didSet { markConfigDraftChanged() } }
    @Published var llmAPIFormat: String = "chat_completions" { didSet { markConfigDraftChanged() } }
    @Published var llmDialect: String = "openai" { didSet { markConfigDraftChanged() } }
    @Published var llmTokenInput: String = "" { didSet { markConfigDraftChanged() } }
    @Published var hasSavedLLMToken: Bool = false
    @Published var importedProviderModel: String = ""
    @Published var isImportingCCSwitch: Bool = false
    @Published var ccSwitchImportMessage: String? = nil
    private var ccSwitchImportedURL: String? = nil
    private var ccSwitchImportedKey: String? = nil
    private var ccSwitchImportRevision: UInt64 = 0
    private var llmCredentialURL: String
    private var asrCredentialURL: String

    @Published var asrMode: String = "local" { didSet { markConfigDraftChanged() } } // "local" | "http"
    @Published var asrEndpoint: String = "https://api.siliconflow.cn/v1/audio/transcriptions" {
        didSet {
            if !isSyncingBackendConfig { hasSavedASRToken = !asrCredentialURL.isEmpty && asrCredentialURL == asrEndpoint }
            markConfigDraftChanged()
        }
    }
    @Published var asrModel: String = "FunAudioLLM/SenseVoiceSmall" { didSet { markConfigDraftChanged() } }
    @Published var asrTokenInput: String = "" { didSet { markConfigDraftChanged() } }
    @Published var hasSavedASRToken: Bool = false

    @Published var configBanner: String? = nil
    @Published var configBannerIsSuccess: Bool = false
    @Published var isSavingConfig: Bool = false
    private(set) var configDraftDirty = false
    private var isSyncingBackendConfig = false
    private var configDraftRevision: UInt64 = 0

    private func markConfigDraftChanged() {
        if !isSyncingBackendConfig {
            configDraftDirty = true
            configDraftRevision &+= 1
        }
    }

    private var usesLocalBackend: Bool { BrainLauncher.isLocalURL(parsedWSURL) }

    // Multi-device target (macOS Desktop vs Android Phone via ADB)
    @Published var deviceTarget: String = "auto"
    @Published var adbSerial: String = ""
    @Published var adbDevices: [String] = []

    // macOS Permissions snapshot
    @Published var hasScreenPermission: Bool = false
    @Published var hasAccessibilityPermission: Bool = false
    @Published var hasMicPermission: Bool = false
    @Published var micAuthStatus: AVAuthorizationStatus = .notDetermined
    @Published var screenCaptureBlocked: Bool = false
    @Published var micCaptureBlocked: Bool = false
    @Published var micSilentWarning: Bool = false
    @Published var permissionBannerDismissed: Bool = false

    private var bubbleDismissWork: DispatchWorkItem?
    private var permissionTimer: Timer?
    private var lastScreenRetryAt: Date = .distantPast
    private var cancellables = Set<AnyCancellable>()
    var onToggleBarRequested: (() -> Void)?

    init() {
        let savedWS = defaults.string(forKey: "ms.brainWSURL") ?? MiniSkydiveConstants.defaultBrainWSURL
        self.brainWSURL = savedWS
        self.appLanguage = defaults.string(forKey: "ms.language") ?? "zh-Hans"
        self.driveMode = defaults.bool(forKey: "ms.driveMode")
        self.letModelSeeOwnWindow = defaults.bool(forKey: "ms.seeOwnWindow")
        self.routeRepliesToCaptions = defaults.bool(forKey: "ms.routeCaptions")
        self.llmBaseURL = defaults.string(forKey: "ms.saved.llmBaseURL") ?? ""
        self.llmModel = defaults.string(forKey: "ms.saved.llmModel") ?? "gpt-6.1-terra"
        self.llmAPIFormat = defaults.string(forKey: "ms.saved.llmAPIFormat") ?? "chat_completions"
        self.llmDialect = defaults.string(forKey: "ms.saved.llmDialect") ?? "openai"
        self.importedProviderModel = defaults.string(forKey: "ms.saved.importedProviderModel") ?? ""
        self.llmCredentialURL = defaults.string(forKey: "ms.saved.llmCredentialURL") ?? ""
        self.asrMode = defaults.string(forKey: "ms.saved.asrMode") ?? "local"
        self.asrEndpoint = defaults.string(forKey: "ms.saved.asrEndpoint") ?? "https://api.siliconflow.cn/v1/audio/transcriptions"
        self.asrModel = defaults.string(forKey: "ms.saved.asrModel") ?? "FunAudioLLM/SenseVoiceSmall"
        self.asrCredentialURL = defaults.string(forKey: "ms.saved.asrCredentialURL")
            ?? defaults.string(forKey: "ms.saved.asrEndpoint") ?? ""
        self.hasSavedLLMToken = !self.llmCredentialURL.isEmpty
            && (try? KeychainStore.load(account: KeychainStore.account(llmKeyAccount, endpoint: self.llmCredentialURL))) != nil
        self.hasSavedASRToken = !self.asrCredentialURL.isEmpty
            && (try? KeychainStore.load(account: KeychainStore.account(asrKeyAccount, endpoint: self.asrCredentialURL))) != nil

        let url = URL(string: savedWS) ?? URL(string: MiniSkydiveConstants.defaultBrainWSURL)!
        self.session = SkydiveSessionClient(wsURL: url)
        self.session.delegate = self

        overlay.model.routeRepliesToCaptions = routeRepliesToCaptions
        overlay.model.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        wireHotkeys()
        refreshPermissions()
    }

    var parsedWSURL: URL {
        URL(string: brainWSURL.trimmingCharacters(in: .whitespacesAndNewlines))
            ?? URL(string: MiniSkydiveConstants.defaultBrainWSURL)!
    }

    func startApp() {
        overlay.install()
        overlay.setVisibleToCapture(letModelSeeOwnWindow)
        hotkeys.start()
        refreshPermissions()
        proactivelyRequestMicIfNeeded()
        startPermissionWatchdog()
        bootAndConnect()
    }

    /// On fresh macOS installs (`LSUIElement = true`), proactively activate and trigger the native
    /// Microphone TCC prompt immediately instead of waiting for backend WebSocket handshake.
    private func proactivelyRequestMicIfNeeded() {
        guard liveEnabled, AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self else { return }
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else {
                self.refreshPermissions()
                return
            }
            NSApp.activate(ignoringOtherApps: true)
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.refreshPermissions()
                    if granted && self.requestedLive && self.liveEnabled && self.connection == .connected && !self.session.micCapture.isRunning {
                        self.session.micCapture.start()
                    }
                }
            }
        }
    }

    func shutdown() {
        permissionTimer?.invalidate()
        permissionTimer = nil
        hotkeys.stop()
        session.disconnect()
        brainLauncher.stopIfOwned()
    }

    func bootAndConnect() {
        let wsURL = parsedWSURL
        session.updateEndpoint(wsURL)
        connection = .connecting
        connectionNote = "Starting local runtime..."

        var env: [String: String] = [:]
        let savedURL = defaults.string(forKey: "ms.saved.llmBaseURL")
        if let savedURL, !savedURL.isEmpty {
            env["SKYDIVE_API_BASE_URL"] = savedURL
        }
        if let savedModel = defaults.string(forKey: "ms.saved.llmModel"), !savedModel.isEmpty {
            env["SKYDIVE_MODEL"] = savedModel
        }
        if let savedAPIFormat = defaults.string(forKey: "ms.saved.llmAPIFormat"), !savedAPIFormat.isEmpty {
            env["SKYDIVE_API_FORMAT"] = savedAPIFormat
        }
        if let savedDialect = defaults.string(forKey: "ms.saved.llmDialect"), !savedDialect.isEmpty {
            env["SKYDIVE_API_DIALECT"] = savedDialect
        }
        if let savedASRMode = defaults.string(forKey: "ms.saved.asrMode"), !savedASRMode.isEmpty {
            env["SKYDIVE_ASR_MODE"] = savedASRMode
        }
        if let savedASREndpoint = defaults.string(forKey: "ms.saved.asrEndpoint"), !savedASREndpoint.isEmpty {
            env["SKYDIVE_ASR_URL"] = savedASREndpoint
        }
        if let savedASRModel = defaults.string(forKey: "ms.saved.asrModel"), !savedASRModel.isEmpty {
            env["SKYDIVE_ASR_MODEL"] = savedASRModel
        }
        if usesLocalBackend, let llmTok = try? KeychainStore.load(account: KeychainStore.account(llmKeyAccount, endpoint: llmCredentialURL)) {
            let storedURL = defaults.string(forKey: "ms.saved.llmCredentialURL")
            let credentialURL = storedURL ?? defaults.string(forKey: "ms.saved.llmBaseURL")
            let targetURL = env["SKYDIVE_API_BASE_URL"] ?? ""
            if let credentialURL, !credentialURL.isEmpty, credentialURL == targetURL {
                env["SKYDIVE_API_TOKEN"] = llmTok
            }
        }
        let savedASRCredentialURL = defaults.string(forKey: "ms.saved.asrCredentialURL")
        if usesLocalBackend, let asrTok = try? KeychainStore.load(account: KeychainStore.account(asrKeyAccount, endpoint: asrCredentialURL)) {
            let credentialURL = savedASRCredentialURL ?? defaults.string(forKey: "ms.saved.asrEndpoint")
            let targetURL = env["SKYDIVE_ASR_URL"] ?? ""
            if let credentialURL, !credentialURL.isEmpty, credentialURL == targetURL {
                env["SKYDIVE_ASR_TOKEN"] = asrTok
            }
        }

        Task {
            let outcome = await brainLauncher.ensureRunning(
                wsURL: wsURL,
                extraEnv: env,
                onProgress: { [weak self] msg in
                    Task { @MainActor in self?.connectionNote = msg }
                }
            )
            switch outcome {
            case .alreadyRunning, .started:
                self.connectionNote = nil
                await self.syncConfigFromBackend()
                self.session.connect(
                    liveOn: self.liveEnabled,
                    driveMode: self.driveMode,
                    includeOwnWindows: self.letModelSeeOwnWindow
                )
            case .failed(let msg):
                self.connection = .unreachable
                self.connectionNote = msg
            }
        }
    }

    func syncConfigFromBackend() async {
        Task { await syncDeviceFromBackend(scanADB: false) }
        guard let cfg = await SkydiveSessionClient.fetchRuntimeConfig(wsURL: parsedWSURL) else { return }
        guard !configDraftDirty else { return }
        isSyncingBackendConfig = true
        defer { isSyncingBackendConfig = false }
        llmBaseURL = cfg.llmBaseURL
        llmModel = cfg.llmModel
        llmAPIFormat = cfg.llmAPIFormat
        llmDialect = cfg.llmDialect
        let llmCredentialAccount = KeychainStore.account(llmKeyAccount, endpoint: cfg.llmBaseURL)
        if cfg.llmHasToken, (try? KeychainStore.load(account: llmCredentialAccount)) == nil {
            llmCredentialURL = cfg.llmBaseURL
            defaults.set(cfg.llmBaseURL, forKey: "ms.saved.llmCredentialURL")
        }
        hasSavedLLMToken = cfg.llmHasToken || ((try? KeychainStore.load(account: llmCredentialAccount)) != nil)
        asrMode = cfg.asrMode
        asrEndpoint = cfg.asrEndpoint
        asrModel = cfg.asrModel
        let asrCredentialAccount = KeychainStore.account(asrKeyAccount, endpoint: cfg.asrEndpoint)
        if cfg.asrHasToken, (try? KeychainStore.load(account: asrCredentialAccount)) == nil {
            asrCredentialURL = cfg.asrEndpoint
            defaults.set(cfg.asrEndpoint, forKey: "ms.saved.asrCredentialURL")
        }
        hasSavedASRToken = cfg.asrHasToken || ((try? KeychainStore.load(account: asrCredentialAccount)) != nil)
    }

    private var backendHTTPBase: URL {
        var comps = URLComponents(url: parsedWSURL, resolvingAgainstBaseURL: false) ?? URLComponents()
        comps.scheme = (comps.scheme == "wss") ? "https" : "http"
        comps.path = ""
        comps.query = nil
        return comps.url ?? URL(string: MiniSkydiveConstants.defaultBrainHTTPURL)!
    }

    func syncDeviceFromBackend(scanADB: Bool = false) async {
        var comps = URLComponents(url: backendHTTPBase.appendingPathComponent("v1/device"), resolvingAgainstBaseURL: false)
        if scanADB {
            comps?.queryItems = [URLQueryItem(name: "scan_adb", value: "1")]
        }
        guard let url = comps?.url,
              let (data, resp) = try? await URLSession.shared.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        let rawTarget = (obj["configured_target"] as? String) ?? "auto"
        self.deviceTarget = (rawTarget == "android") ? "android" : "auto"
        self.adbSerial = (obj["adb_serial"] as? String) ?? ""
        if let devs = obj["adb_devices"] as? [[String: Any]] {
            self.adbDevices = devs.compactMap { $0["serial"] as? String }
        }
    }

    func applyDeviceTarget(target: String? = nil, serial: String? = nil) {
        let chosenTarget = target ?? deviceTarget
        let chosenSerial = serial ?? adbSerial
        deviceTarget = chosenTarget
        adbSerial = chosenSerial
        let url = backendHTTPBase.appendingPathComponent("v1/device")
        Task {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = ["device_target": chosenTarget, "adb_serial": chosenSerial]
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            _ = try? await URLSession.shared.data(for: req)
            await syncDeviceFromBackend(scanADB: chosenTarget == "android")
        }
    }

    var localizedSettingsTitle: String { appLanguage == "zh-Hans" ? "MiniSkydive 设置" : "MiniSkydive Settings" }

    func localized(_ english: String) -> String {
        guard appLanguage == "zh-Hans" else { return english }
        if english.hasPrefix("Session Runs (") {
            return "会话任务（" + english.dropFirst("Session Runs (".count)
        }
        return Self.chineseUI[english] ?? english
    }

    private static let chineseUI: [String: String] = [
        "API & Model": "接口与模型", "General": "常规", "Permissions": "权限", "Shortcuts": "快捷键",
        "Vision Reasoning LLM (OpenAI-Compatible)": "视觉推理模型（兼容 OpenAI）",
        "API Format": "接口格式", "Chat Completions": "Chat Completions", "Responses": "Responses",
        "Chat API dialect": "Chat 接口方言", "Standard OpenAI compatible": "标准 OpenAI 兼容",
        "DeepSeek compatible": "DeepSeek 兼容", "DeepSeek": "DeepSeek", "Qwen compatible": "Qwen 兼容",
        "Qwen": "Qwen", "OpenAI-compatible": "兼容 OpenAI", "API requests use Responses format and ignore Chat Completions dialect options.": "当前使用 Responses 格式，Chat Completions 方言选项不会生效。",
        "API Base URL": "API 基础地址", "Vision Model": "视觉模型", "Saved (enter to replace)": "已保存（输入新密钥以替换）",
        "API Key (sk-...)": "API 密钥（sk-...）", "API Key": "API 密钥", "Clear": "清除",
        "Speech Recognition": "语音识别", "Engine": "引擎", "Local": "本地",
        "Custom API": "自定义 API", "On-device speech recognition — works offline with no API key required.": "在设备本地识别语音，可离线使用且无需 API 密钥。",
        "ASR Endpoint": "语音识别接口地址", "ASR Model": "语音识别模型", "Applying…": "正在应用…", "Save & Apply": "保存并应用",
        "Runtime Connection": "运行服务连接", "Backend WebSocket URL": "后端 WebSocket 地址",
        "Reconnect": "重新连接", "Control Target (Desktop & Phone)": "控制目标（桌面与手机）", "Target Device": "目标设备",
        "macOS Desktop": "macOS 桌面", "Android Phone (ADB)": "Android 手机（ADB）",
        "ADB Serial (blank = auto first USB/Wi-Fi phone)": "ADB 序列号（留空则自动选择首台 USB/Wi-Fi 手机）",
        "Refresh ADB": "刷新 ADB 设备", "Open Live Phone Mirror": "打开手机实时镜像",
        "Connect an Android phone with USB Debugging enabled (or `adb connect <ip>:5555`). Speak into your Mac mic to control the phone.": "连接已开启 USB 调试的 Android 手机（或运行 `adb connect <ip>:5555`），然后对着 Mac 麦克风说话来控制手机。",
        "Behavior": "行为", "Allow desktop control (Drive mode)": "允许控制桌面（实控模式）",
        "New installs start in Dry Run with voice, microphone, and screen capture paused. Turn these controls on after reviewing the API endpoint and permissions.": "首次使用默认处于预演模式，语音、麦克风和屏幕采集均已暂停。检查 API 地址和系统权限后，再开启相应功能。",
        "Route short replies & transcripts to bottom captions": "将简短回复和转写显示为屏幕底部字幕",
        "Let model see MiniSkydive's own windows": "允许模型看到 MiniSkydive 自身窗口",
        "macOS Privacy & Security": "macOS 隐私与安全", "Screen Recording": "屏幕录制", "Accessibility": "辅助功能", "Microphone": "麦克风",
        "Required for live vision context and proactive screen watch.": "用于实时屏幕理解和主动观察。",
        "Required to click, type, scroll, and execute shortcuts on macOS.": "用于在 macOS 上点击、输入、滚动和执行快捷键。",
        "Required for 7×24 real-time streaming voice input.": "用于持续实时语音输入。", "Refresh Status": "刷新状态", "Relaunch App": "重新启动应用",
        "Tip: After replacing MiniSkydive with a newer build, if a switch in System Settings already shows ON but isn't recognized, select MiniSkydive, click '−' to remove it, then '+' to re-add it.": "提示：更新 MiniSkydive 后，如果系统设置中的权限已开启但应用未识别，请选中 MiniSkydive，点击“−”移除后再点击“+”添加。",
        "Granted": "已授权", "Grant…": "前往授权…", "Global Shortcuts": "全局快捷键",
        "Mute / resume 7×24 live voice listening": "暂停或恢复持续语音监听", "Show or hide the Floating Companion Bar": "显示或隐藏悬浮栏",
        "Toggle interactive Metal screen drawing mode": "切换 Metal 屏幕绘图模式", "Clear screen ink / stop the current task": "清除屏幕标记或停止当前任务",
        "Pause 7×24 voice & screen watch immediately": "立即暂停语音和屏幕观察",
        "Ask MiniSkydive…": "询问 MiniSkydive…", "Ask MiniSkydive, or just speak…": "输入问题或直接说话…",
        "Stop": "停止", "Stop current action (Esc)": "停止当前操作（Esc）",
        "Click to pause 24/7 voice & vision (⌃Space)": "点击暂停持续语音和视觉（⌃Space）",
        "Click to start 24/7 voice & vision (⌃Space)": "点击开始持续语音和视觉（⌃Space）",
        "Screen ink and captions (⌥D to draw)": "屏幕标记与字幕（⌥D 开始绘图）", "API URL, Model & Token": "API 地址、模型和密钥",
        "Active & Recent Runs": "当前任务与最近记录", "Settings": "设置",
        "Microphone access required for live voice control.": "实时语音控制需要麦克风权限。",
        "Screen Recording required — enable MiniSkydive in System Settings (after an update, remove with '-' & re-add), then Relaunch.": "需要屏幕录制权限。请在系统设置中启用 MiniSkydive（更新后可先移除再重新添加），然后重新启动应用。",
        "No audio detected from the active microphone — check Sound Input or click Retry.": "当前麦克风没有检测到声音，请检查声音输入设备或点击“重试”。",
        "Microphone access denied — enable MiniSkydive in System Settings → Microphone, then Relaunch.": "麦克风权限未授予。请在系统设置的“麦克风”中启用 MiniSkydive，然后重新启动应用。",
        "Allow Mic": "允许麦克风", "Sound": "声音", "Retry": "重试", "Relaunch": "重新启动", "Dismiss": "关闭",
        "LIVE VOICE": "实时语音", "MINISKYDIVE": "MINISKYDIVE", "Draw on Screen (⌥D)": "在屏幕上绘图（⌥D）",
        "Tool": "工具", "Pen": "画笔", "Marker": "荧光笔", "Captions for Replies": "将回复显示为字幕",
        "Clear Ink": "清除标记", "Clear screen ink, labels and captions (Esc)": "清除屏幕标记、标签和字幕（Esc）",
        "OPEN API CONFIGURATION": "打开 API 配置", "LLM URL": "模型 API 地址", "Dialect": "方言", "Model": "模型",
        "LLM Key": "模型 API 密钥", "SPEECH / ASR": "语音识别 / ASR", "Built-in Local": "内置本地识别",
        "Remote API": "远程 API", "On-device speech recognition": "设备本地语音识别", "ASR URL": "语音识别 API 地址",
        "ASR Key": "语音识别 API 密钥", "All Settings...": "全部设置…", "ACTIVE TASK": "正在运行",
        "RECENT RUNS": "最近任务", "Full History": "完整历史", "Quit": "退出",
        "No runs yet — speak or type below to get started.": "暂无任务。请在下方输入内容或直接说话。", "Run again": "再次运行",
        "⌃Space Voice · ⌥Space Show/Hide Bar · Esc×2 Pause": "⌃Space 语音 · ⌥Space 显示/隐藏悬浮栏 · 连按 Esc 两次暂停",
        "OFFLINE": "离线", "SYNC": "连接中", "RETRY": "重试连接", "HEARING": "正在聆听",
        "PAUSED": "已暂停", "LISTENING": "聆听中", "LIVE": "实时运行", "ACTION": "执行中",
        "plan": "规划中", "think": "思考中", "search": "搜索中", "recall": "检索中", "tool": "工具运行中", "bash": "命令运行中",
        "active": "进行中", "done": "已完成", "error": "出错", "cancelled": "已取消",
        "Importing…": "正在导入…", "Import from CC Switch": "从 CC Switch 导入",
        "Language": "语言", "中文": "中文", "English": "English",
        "Imported. Choose a model, then save.": "已导入。选择模型后保存。",
        "Imported. Default model is gpt-6.1-terra. Original model is available in the list.": "已导入。默认模型为 gpt-6.1-terra，原模型可从列表选择。",
        "Could not read the local CC Switch database.": "无法读取本机 CC Switch 数据库。",
        "Check the URL, model and API type in CC Switch.": "请检查 CC Switch 中的地址、模型和接口类型。",
        "API URL changed after import. Check that the key matches this URL.": "导入后 API 地址已更改，请确认密钥与该地址匹配。",
        "Use HTTPS, or HTTP on localhost, 127.0.0.1, or ::1.": "请使用 HTTPS，或 localhost、127.0.0.1、::1 上的 HTTP 地址。",
        "Check the model, API format, and API keys.": "请检查模型、接口格式和 API 密钥。",
        "Use a secure WSS backend, or a local WS backend, before sending API keys.": "发送 API 密钥前，请使用安全的 WSS 后端或本机 WS 后端。",
        "Runtime updated, but the token could not be stored in Keychain.": "运行服务已更新，但无法将密钥保存到钥匙串。",
        "Saved & applied": "已保存并应用",
        "Backend values did not match the submitted settings. Please review and save again.": "后端返回的配置与提交值不符。请检查配置后重新保存。",
        "Credentials are sent only to the local MiniSkydive backend.": "凭据仅发送至本机 MiniSkydive 后端。",
        "Saved the previous values. Review your current edits and save again.": "已保存之前的配置。请检查当前修改后重新保存。",
        "Save failed. Check the backend connection and settings.": "保存失败，请检查后端连接和设置。",
        "Use the local MiniSkydive backend to keep credentials in the system Keychain.": "请连接本机 MiniSkydive 后端，将凭据保存在系统钥匙串。",
        "Select a Codex provider in CC Switch first.": "请先在 CC Switch 中选择 Codex 服务商。",
        "The selected provider has no API key.": "选中的服务商没有 API 密钥。",
        "Python runtime unavailable. Install MiniSkydive first.": "Python 运行环境不可用。请先安装 MiniSkydive。",
        "Quit MiniSkydive": "退出 MiniSkydive",
        "Connection closed": "连接已关闭",
        "Inactive": "未启用", "Starting local runtime...": "正在启动本机运行服务…",
        "Speak or enter a request in the Floating Bar to see live tasks, memory recalls, bash runs, and execution notes here.": "在悬浮栏中说话或输入请求后，实时任务、记忆检索、脚本运行和执行记录会显示在这里。",
        "Run Again": "再次运行", "Settings…": "设置…", "Edit": "编辑", "Undo": "撤销", "Redo": "重做",
        "Cut": "剪切", "Copy": "拷贝", "Paste": "粘贴", "Select All": "全选",
        "Show / Hide Floating Bar (⌥Space)": "显示/隐藏悬浮栏（⌥Space）", "Toggle Live Voice (⌃Space)": "切换实时语音（⌃Space）",
        "Settings & API…": "设置与 API…", "Task History…": "任务历史…",
        "MiniSkydive Task History": "MiniSkydive 任务历史"
    ]

    func openPhoneConsole() {
        let url = backendHTTPBase.appendingPathComponent("console")
        NSWorkspace.shared.open(url)
    }

    private static func sanitizeASCIIIdentifier(_ raw: String) -> String {
        let zeroWidth = CharacterSet(charactersIn: "\u{200B}\u{200C}\u{200D}\u{FEFF}")
        let stripped = raw.components(separatedBy: zeroWidth).joined()
        let dashChars: [Character] = ["\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}", "\u{2015}", "\u{2212}", "\u{FE58}", "\u{FE63}", "\u{FF0D}"]
        var out = String(stripped.map { dashChars.contains($0) ? "-" : $0 })
        out = out.replacingOccurrences(of: "：", with: ":").replacingOccurrences(of: "／", with: "/")
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var suggestedLLMModels: [String] {
        var values = ["gpt-6.1-terra"]
        if !importedProviderModel.isEmpty { values.append(importedProviderModel) }
        if !llmModel.isEmpty { values.append(llmModel) }
        var unique: [String] = []
        for value in values where !unique.contains(value) { unique.append(value) }
        return unique
    }

    private static func validEndpoint(_ raw: String) -> Bool {
        guard let c = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = c.scheme?.lowercased(), let host = c.host?.lowercased(),
              !host.isEmpty, c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
              !raw.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return false }
        guard let endpoint = c.url else { return false }
        return scheme == "https" || (scheme == "http" && BrainLauncher.isLocalURL(endpoint))
    }

    func importCCSwitch() {
        guard !isImportingCCSwitch, !isSavingConfig else { return }
        isImportingCCSwitch = true
        ccSwitchImportRevision &+= 1
        let importRevision = ccSwitchImportRevision
        let draftRevision = configDraftRevision
        ccSwitchImportMessage = nil
        Task {
            defer { isImportingCCSwitch = false }
            do {
                let imported = try await Task.detached { try CCSwitchImport.current() }.value
                guard importRevision == ccSwitchImportRevision,
                      draftRevision == configDraftRevision else { return }
                llmBaseURL = Self.sanitizeASCIIIdentifier(imported.baseURL)
                ccSwitchImportedURL = llmBaseURL
                ccSwitchImportedKey = imported.apiKey
                llmAPIFormat = imported.wireAPI
                llmDialect = "openai"
                importedProviderModel = Self.sanitizeASCIIIdentifier(imported.providerModel)
                llmModel = "gpt-6.1-terra"
                llmTokenInput = imported.apiKey
                ccSwitchImportMessage = imported.providerModel.isEmpty
                    ? "Imported. Choose a model, then save."
                    : "Imported. Default model is gpt-6.1-terra. Original model is available in the list."
            } catch let error as CCSwitchImport.ImportError {
                guard importRevision == ccSwitchImportRevision else { return }
                ccSwitchImportMessage = error.message
            } catch {
                guard importRevision == ccSwitchImportRevision else { return }
                ccSwitchImportMessage = "Could not read the local CC Switch database."
            }
        }
    }

    func applyConfig(clearLLMToken: Bool = false, clearASRToken: Bool = false) {
        guard !isSavingConfig, !isImportingCCSwitch else { return }
        configBannerIsSuccess = false
        llmBaseURL = Self.sanitizeASCIIIdentifier(llmBaseURL)
        llmModel = Self.sanitizeASCIIIdentifier(llmModel)
        asrEndpoint = Self.sanitizeASCIIIdentifier(asrEndpoint)
        asrModel = Self.sanitizeASCIIIdentifier(asrModel)
        if let importedURL = ccSwitchImportedURL, importedURL != llmBaseURL {
            if llmTokenInput == ccSwitchImportedKey {
                llmTokenInput = ""
            }
            ccSwitchImportedURL = nil
            ccSwitchImportedKey = nil
            ccSwitchImportMessage = "API URL changed after import. Check that the key matches this URL."
        }
        let newLLMTok = Self.sanitizeASCIIIdentifier(llmTokenInput)
        let newASRTok = Self.sanitizeASCIIIdentifier(asrTokenInput)

        guard Self.validEndpoint(llmBaseURL), (asrMode != "http" || Self.validEndpoint(asrEndpoint)) else {
            configBanner = "Use HTTPS, or HTTP on localhost, 127.0.0.1, or ::1."
            return
        }
        guard llmAPIFormat == "responses" || llmAPIFormat == "chat_completions",
              ["openai", "deepseek", "qwen4"].contains(llmDialect), !llmModel.isEmpty,
              !newLLMTok.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !newASRTok.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            configBanner = "Check the model, API format, and API keys."
            return
        }
        guard let backendComponents = URLComponents(string: brainWSURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              backendComponents.user == nil, backendComponents.password == nil,
              backendComponents.query == nil, backendComponents.fragment == nil,
              !brainWSURL.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              let backendURL = backendComponents.url,
              let backendScheme = backendComponents.scheme?.lowercased(),
              backendScheme == "wss" || (backendScheme == "ws" && BrainLauncher.isLocalURL(parsedWSURL)) else {
            configBanner = "Use a secure WSS backend, or a local WS backend, before sending API keys."
            return
        }
        guard BrainLauncher.isLocalURL(backendURL) else {
            configBanner = "Use the local MiniSkydive backend to keep credentials in the system Keychain."
            return
        }

        let effectiveClearLLMToken = clearLLMToken
        let effectiveClearASRToken = clearASRToken
        let existingLLMToken: String? = {
            guard usesLocalBackend, !effectiveClearLLMToken else { return nil }
            return try? KeychainStore.load(account: KeychainStore.account(llmKeyAccount, endpoint: llmBaseURL))
        }()
        let existingASRToken: String? = {
            guard usesLocalBackend, !effectiveClearASRToken else { return nil }
            return try? KeychainStore.load(account: KeychainStore.account(asrKeyAccount, endpoint: asrEndpoint))
        }()

        isSavingConfig = true
        configBanner = nil

        let effectiveLLMTok: String? = effectiveClearLLMToken ? nil : (newLLMTok.isEmpty ? existingLLMToken : newLLMTok)
        let effectiveASRTok: String? = effectiveClearASRToken ? nil : (newASRTok.isEmpty ? existingASRToken : newASRTok)
        guard usesLocalBackend || (newLLMTok.isEmpty && newASRTok.isEmpty) else {
            isSavingConfig = false
            configBanner = "Credentials are sent only to the local MiniSkydive backend."
            return
        }
        let targetWSURL = backendURL
        let targetLLMAccount = KeychainStore.account(llmKeyAccount, endpoint: llmBaseURL)
        let targetASRAccount = KeychainStore.account(asrKeyAccount, endpoint: asrEndpoint)
        let savedLLMBaseURL = llmBaseURL
        let savedLLMModel = llmModel
        let savedAPIFormat = llmAPIFormat
        let savedDialect = llmDialect
        let savedASRMode = asrMode
        let savedASREndpoint = asrEndpoint
        let savedASRModel = asrModel
        let savedImportedModel = importedProviderModel
        let saveRevision = configDraftRevision

        Task {
            let result = await SkydiveSessionClient.postRuntimeConfig(
                wsURL: targetWSURL,
                llmBaseURL: savedLLMBaseURL,
                llmModel: savedLLMModel,
                llmAPIFormat: savedAPIFormat,
                llmDialect: savedDialect,
                llmToken: effectiveLLMTok,
                clearLLMToken: effectiveClearLLMToken,
                asrMode: savedASRMode,
                asrEndpoint: savedASREndpoint,
                asrModel: savedASRModel,
                asrToken: effectiveASRTok,
                clearASRToken: effectiveClearASRToken
            )
            self.isSavingConfig = false
            switch result {
            case .success(let updated):
                let normalizeURL: (String) -> String = {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                }
                guard normalizeURL(updated.llmBaseURL) == normalizeURL(savedLLMBaseURL),
                      updated.llmModel == savedLLMModel,
                      updated.llmAPIFormat == savedAPIFormat,
                      updated.llmDialect == savedDialect,
                      updated.asrMode == savedASRMode,
                      updated.asrEndpoint == savedASREndpoint,
                      updated.asrModel == savedASRModel,
                      updated.llmHasToken == (effectiveClearLLMToken ? false : effectiveLLMTok != nil),
                      updated.asrHasToken == (effectiveClearASRToken ? false : effectiveASRTok != nil) else {
                    self.configBanner = "Backend values did not match the submitted settings. Please review and save again."
                    return
                }
                do {
                    if effectiveClearLLMToken {
                        try KeychainStore.delete(account: targetLLMAccount)
                        self.defaults.removeObject(forKey: "ms.saved.llmCredentialURL")
                    } else if let token = effectiveLLMTok {
                        try KeychainStore.save(account: targetLLMAccount, secret: token)
                        self.defaults.set(savedLLMBaseURL, forKey: "ms.saved.llmCredentialURL")
                    }
                    if effectiveClearASRToken {
                        try KeychainStore.delete(account: targetASRAccount)
                        self.defaults.removeObject(forKey: "ms.saved.asrCredentialURL")
                    } else if let token = effectiveASRTok {
                        try KeychainStore.save(account: targetASRAccount, secret: token)
                        self.defaults.set(savedASREndpoint, forKey: "ms.saved.asrCredentialURL")
                    }
                } catch {
                    self.configBanner = "Runtime updated, but the token could not be stored in Keychain."
                    return
                }
                self.defaults.set(updated.llmBaseURL, forKey: "ms.saved.llmBaseURL")
                self.defaults.set(updated.llmModel, forKey: "ms.saved.llmModel")
                self.defaults.set(updated.llmAPIFormat, forKey: "ms.saved.llmAPIFormat")
                self.defaults.set(updated.llmDialect, forKey: "ms.saved.llmDialect")
                self.defaults.set(savedImportedModel, forKey: "ms.saved.importedProviderModel")
                self.defaults.set(updated.asrMode, forKey: "ms.saved.asrMode")
                self.defaults.set(updated.asrEndpoint, forKey: "ms.saved.asrEndpoint")
                self.defaults.set(updated.asrModel, forKey: "ms.saved.asrModel")
                if updated.llmHasToken { self.defaults.set(updated.llmBaseURL, forKey: "ms.saved.llmCredentialURL") }
                else { self.defaults.removeObject(forKey: "ms.saved.llmCredentialURL") }
                if updated.asrHasToken { self.defaults.set(updated.asrEndpoint, forKey: "ms.saved.asrCredentialURL") }
                else { self.defaults.removeObject(forKey: "ms.saved.asrCredentialURL") }
                if self.configDraftRevision == saveRevision {
                    self.isSyncingBackendConfig = true
                    self.llmBaseURL = updated.llmBaseURL
                    self.llmModel = updated.llmModel
                    self.llmAPIFormat = updated.llmAPIFormat
                    self.llmDialect = updated.llmDialect
                    self.asrMode = updated.asrMode
                    self.asrEndpoint = updated.asrEndpoint
                    self.asrModel = updated.asrModel
                    self.hasSavedLLMToken = updated.llmHasToken
                    self.hasSavedASRToken = updated.asrHasToken
                    self.llmCredentialURL = updated.llmHasToken ? updated.llmBaseURL : ""
                    self.asrCredentialURL = updated.asrHasToken ? updated.asrEndpoint : ""
                    self.configDraftDirty = false
                    self.configBanner = "Saved & applied"
                    self.configBannerIsSuccess = true
                    self.llmTokenInput = ""
                    self.asrTokenInput = ""
                    self.ccSwitchImportedURL = nil
                    self.ccSwitchImportedKey = nil
                    self.isSyncingBackendConfig = false
                } else {
                    self.configBanner = "Saved the previous values. Review your current edits and save again."
                }
            case .failure:
                self.configBanner = "Save failed. Check the backend connection and settings."
            }
        }
    }

    func toggleLive() {
        setLive(!liveEnabled)
    }

    func setLive(_ enabled: Bool) {
        requestedLive = enabled
        liveEnabled = enabled
        session.setLive(enabled)
        if !enabled {
            isSpeaking = false
            micLevel = 0
            session.micCapture.stop()
            Task { await session.screenCapture.stop() }
        }
    }

    func submitDraft() {
        let text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draftText = ""
        session.sendText(text)
    }

    func stopCurrentTask(scope: String = "user") {
        session.sendStop(scope: scope)
        if scope == "escape" {
            requestedLive = false
            setLive(false)
        }
    }

    func dismissBubble() {
        bubbleDismissWork?.cancel()
        bubble = nil
    }

    func rerunTask(_ task: TaskRecord) {
        session.sendTaskAction("task.activate", taskId: task.id)
    }

    func dismissTask(_ task: TaskRecord) {
        session.sendTaskAction("task.dismiss", taskId: task.id)
        if activeTask?.id == task.id {
            activeTask = nil
        }
    }

    func clearCompletedTasks() {
        tasks.removeAll { !$0.isActive }
    }

    func refreshPermissions() {
        hasScreenPermission = CGPreflightScreenCaptureAccess()
        hasAccessibilityPermission = AXIsProcessTrusted()
        micAuthStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        hasMicPermission = (micAuthStatus == .authorized)
        screenCaptureBlocked = !hasScreenPermission || session.screenCapture.permissionDenied
        micCaptureBlocked = liveEnabled && !hasMicPermission
        micSilentWarning = liveEnabled && hasMicPermission && session.micCapture.isDeliveringZeroSilence
        if !screenCaptureBlocked && !micCaptureBlocked && !micSilentWarning {
            permissionBannerDismissed = false
        }
    }

    func dismissPermissionBanner() {
        permissionBannerDismissed = true
    }

    func retryMicCapture() {
        session.micCapture.stop()
        if liveEnabled && hasMicPermission {
            session.micCapture.start()
        }
        refreshPermissions()
    }

    private func startPermissionWatchdog() {
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollPermissionsAndRecover()
            }
        }
    }

    private func pollPermissionsAndRecover() {
        refreshPermissions()
        guard connection == .connected else { return }

        // Only auto-start ScreenCaptureKit when preflight says authorized AND it did not already fail with TCC -3801,
        // so macOS never repeatedly pops the system Screen Recording modal while the user is opening System Settings.
        if liveEnabled && hasScreenPermission && !session.screenCapture.permissionDenied && !session.screenCapture.isCapturing &&
            Date().timeIntervalSince(lastScreenRetryAt) >= 4.0 {
            lastScreenRetryAt = Date()
            Task {
                await session.retryScreenCaptureIfNeeded()
                await MainActor.run { self.refreshPermissions() }
            }
        }
        if liveEnabled && hasMicPermission && !session.micCapture.isRunning {
            session.micCapture.start()
        }
    }

    func relaunchApp() {
        let bundlePath = Bundle.main.bundleURL.path
        shutdown()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", "sleep 0.65 && /usr/bin/open -n \"$1\"", "--", bundlePath]
        try? proc.run()
        NSApp.terminate(nil)
    }

    func requestScreenPermission() {
        CGRequestScreenCaptureAccess()
        openPrivacyPane("Privacy_ScreenCapture")
    }

    func requestAccessibilityPermission() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        openPrivacyPane("Privacy_Accessibility")
    }

    func requestMicPermission() {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .notDetermined:
            // Activate first so macOS presents the native TCC prompt cleanly without System Settings covering it.
            NSApp.activate(ignoringOtherApps: true)
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.refreshPermissions()
                    if granted && self.liveEnabled && self.connection == .connected {
                        self.session.micCapture.start()
                    } else if !granted {
                        self.openPrivacyPane("Privacy_Microphone")
                    }
                }
            }
        case .denied, .restricted:
            openPrivacyPane("Privacy_Microphone")
        case .authorized:
            retryMicCapture()
        @unknown default:
            openPrivacyPane("Privacy_Microphone")
        }
    }

    func openSoundInputSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    private func openPrivacyPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func wireHotkeys() {
        hotkeys.onToggleVoiceMute = { [weak self] in
            Task { @MainActor in self?.toggleLive() }
        }
        hotkeys.onToggleFloatingBar = { [weak self] in
            Task { @MainActor in self?.onToggleBarRequested?() }
        }
        hotkeys.onToggleDrawMode = { [weak self] in
            Task { @MainActor in self?.overlay.toggleDrawMode() }
        }
        hotkeys.onEscapePressed = { [weak self] isDouble in
            Task { @MainActor in
                guard let self else { return }
                if self.overlay.handlesEscape && !isDouble {
                    self.overlay.clearInk()
                }
                if isDouble {
                    self.setLive(false)
                }
                if self.activeTask != nil || self.phase == .working || isDouble {
                    self.stopCurrentTask(scope: isDouble ? "escape" : "user")
                }
            }
        }
    }

    private func presentBubble(_ newBubble: LiveBubble, autoDismissAfter seconds: Double?) {
        bubbleDismissWork?.cancel()
        bubble = newBubble
        if let seconds {
            let work = DispatchWorkItem { [weak self] in
                if self?.bubble?.id == newBubble.id {
                    self?.bubble = nil
                }
            }
            bubbleDismissWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        }
    }
}

// MARK: - SkydiveSessionDelegate

extension MiniSkydiveViewModel: SkydiveSessionDelegate {
    nonisolated func sessionDidChangeConnection(_ status: ConnectionStatus, detail: String?) {
        Task { @MainActor in
            self.connection = status
            self.connectionNote = (status == .connected) ? nil : detail
            if status != .connected {
                self.session.micCapture.stop()
                await self.session.screenCapture.stop()
            }
            if status == .connected {
                await self.syncConfigFromBackend()
            }
        }
    }

    nonisolated func sessionDidUpdatePhase(_ phase: AgentPhase, label: String, detail: String?) {
        Task { @MainActor in
            self.phase = phase
            self.phaseLabel = detail?.isEmpty == false ? detail! : label
            self.phaseDetail = detail
        }
    }

    nonisolated func sessionDidChangeLiveState(_ on: Bool, provider: String?) {
        Task { @MainActor in
            if !on {
                self.liveEnabled = false
                self.isSpeaking = false
                self.micLevel = 0
            }
        }
    }

    nonisolated func sessionDidUpdateVoiceActivity(speaking: Bool) {
        Task { @MainActor in
            self.isSpeaking = speaking
        }
    }

    nonisolated func sessionDidReceiveTranscript(_ text: String, final: Bool) {
        Task { @MainActor in
            let useCaption = self.routeRepliesToCaptions && text.count <= 140
            if useCaption {
                self.overlay.showCaption(text, ttlMs: final ? 4500 : nil, isTranscript: true)
            }
            self.presentBubble(
                LiveBubble(text: text, isTranscript: true, isFinal: final, usesScreenCaption: useCaption),
                autoDismissAfter: final ? 5.0 : nil
            )
        }
    }

    nonisolated func sessionDidReceiveReply(_ text: String) {
        Task { @MainActor in
            let useCaption = self.routeRepliesToCaptions && text.count <= 180
            if useCaption {
                self.overlay.showCaption(text, ttlMs: 8000, isTranscript: false)
            }
            self.presentBubble(
                LiveBubble(text: text, isTranscript: false, isFinal: true, usesScreenCaption: useCaption),
                autoDismissAfter: text.count > 160 ? nil : 12.0
            )
        }
    }

    nonisolated func sessionDidReceiveInk(_ instruction: InkDrawInstruction) {
        Task { @MainActor in
            self.overlay.applyInk(instruction)
        }
    }

    nonisolated func sessionDidUpdateTask(_ task: TaskRecord) {
        Task { @MainActor in
            if let idx = self.tasks.firstIndex(where: { $0.id == task.id }) {
                self.tasks[idx] = task
            } else {
                self.tasks.insert(task, at: 0)
                if self.tasks.count > 60 {
                    self.tasks.removeLast(self.tasks.count - 60)
                }
            }
            if task.isActive {
                self.activeTask = task
            } else if self.activeTask?.id == task.id {
                self.activeTask = nil
            }
        }
    }

    nonisolated func sessionDidExecuteClick(atDisplayPoint point: CGPoint) {
        Task { @MainActor in
            self.overlay.showClickRipple(atDisplayPoint: point)
        }
    }

    nonisolated func sessionDidUpdateMicLevel(_ level: Float) {
        Task { @MainActor in
            self.micLevel = level
        }
    }

    nonisolated func sessionDidReceiveError(code: String, message: String) {
        Task { @MainActor in
            self.refreshPermissions()
            if code == "screen" || code == "mic" {
                // Keep the compact permission strip visible rather than spamming transient toast bubbles
                return
            }
            self.presentBubble(
                LiveBubble(text: "[\(code)] \(message)", isTranscript: false, isFinal: true, usesScreenCaption: false),
                autoDismissAfter: 9.0
            )
        }
    }
}
