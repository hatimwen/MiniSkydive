import AppKit
import MiniSkydiveKit
import SwiftUI

struct SettingsWindowView: View {
    @ObservedObject var vm: MiniSkydiveViewModel

    enum SectionTab: String, CaseIterable, Identifiable {
        case api = "API & Model"
        case general = "General"
        case permissions = "Permissions"
        case shortcuts = "Shortcuts"

        var id: String { rawValue }
        var icon: (String, Color) {
            switch self {
            case .api: return ("key.horizontal.fill", MSDesign.sky)
            case .general: return ("gearshape.fill", .gray)
            case .permissions: return ("lock.fill", MSDesign.emerald)
            case .shortcuts: return ("command", .gray)
            }
        }
    }

    @State private var selectedTab: SectionTab? = .api

    var body: some View {
        NavigationSplitView {
            List(SectionTab.allCases, selection: $selectedTab) { tab in
                Label {
                    Text(vm.localized(tab.rawValue))
                        .font(.system(size: 13))
                } icon: {
                    Image(systemName: tab.icon.0)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(RoundedRectangle(cornerRadius: 5).fill(tab.icon.1.opacity(0.85)))
                }
                .tag(tab)
            }
            .navigationSplitViewColumnWidth(170)
        } detail: {
            Group {
                switch selectedTab ?? .api {
                case .api: apiTab
                case .general: generalTab
                case .permissions: permissionsTab
                case .shortcuts: shortcutsTab
                }
            }
            .formStyle(.grouped)
            .toggleStyle(IndigoSwitchStyle())
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Picker(vm.localized("Language"), selection: $vm.appLanguage) {
                        Text(vm.localized("中文")).tag("zh-Hans")
                        Text(vm.localized("English")).tag("en")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 150)
                }
            }
        }
        .tint(MSDesign.indigo)
        .frame(width: 700, height: 540)
        .onAppear {
            vm.refreshPermissions()
            Task { await vm.syncConfigFromBackend() }
        }
    }

    private var apiTab: some View {
        Form {
            Section(vm.localized("Vision Reasoning LLM (OpenAI-Compatible)")) {
                HStack {
                    Button(vm.localized(vm.isImportingCCSwitch ? "Importing…" : "Import from CC Switch")) {
                        vm.importCCSwitch()
                    }
                    .disabled(vm.isImportingCCSwitch || vm.isSavingConfig)
                    if let message = vm.ccSwitchImportMessage {
                        Text(vm.localized(message)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Picker(vm.localized("API Format"), selection: $vm.llmAPIFormat) {
                    Text(vm.localized("Chat Completions")).tag("chat_completions")
                    Text(vm.localized("Responses")).tag("responses")
                }
                .pickerStyle(.segmented)
                if vm.llmAPIFormat == "chat_completions" {
                    Picker(vm.localized("Chat API dialect"), selection: $vm.llmDialect) {
                        Text(vm.localized("Standard OpenAI compatible")).tag("openai")
                        Text(vm.localized("DeepSeek compatible")).tag("deepseek")
                        Text(vm.localized("Qwen compatible")).tag("qwen4")
                    }
                } else {
                    Text(vm.localized("API requests use Responses format and ignore Chat Completions dialect options."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                TextField(vm.localized("API Base URL"), text: $vm.llmBaseURL)
                    .font(.system(.body, design: .monospaced))
                HStack {
                    TextField(vm.localized("Vision Model"), text: $vm.llmModel)
                        .font(.system(.body, design: .monospaced))
                    Menu {
                        ForEach(vm.suggestedLLMModels, id: \.self) { model in
                            Button(model) { vm.llmModel = model }
                        }
                    } label: {
                        Image(systemName: "chevron.down.circle")
                    }
                    .menuStyle(.borderlessButton)
                }
                HStack {
                    SecureField(
                        vm.localized(vm.hasSavedLLMToken ? "Saved (enter to replace)" : "API Key (sk-...)"),
                        text: $vm.llmTokenInput
                    )
                    .font(.system(.body, design: .monospaced))
                    if vm.hasSavedLLMToken {
                        Button(vm.localized("Clear")) { vm.applyConfig(clearLLMToken: true) }
                    }
                }
            }

            Section(vm.localized("Speech Recognition")) {
                Picker(vm.localized("Engine"), selection: $vm.asrMode) {
                    Text(vm.localized("Local")).tag("local")
                    Text(vm.localized("Custom API")).tag("http")
                }
                .pickerStyle(.segmented)

                if vm.asrMode == "local" {
                    Text(vm.localized("On-device speech recognition — works offline with no API key required."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    TextField(vm.localized("ASR Endpoint"), text: $vm.asrEndpoint)
                        .font(.system(.body, design: .monospaced))
                    TextField(vm.localized("ASR Model"), text: $vm.asrModel)
                        .font(.system(.body, design: .monospaced))
                    HStack {
                        SecureField(
                            vm.localized(vm.hasSavedASRToken ? "Saved (enter to replace)" : "API Key"),
                            text: $vm.asrTokenInput
                        )
                        .font(.system(.body, design: .monospaced))
                        if vm.hasSavedASRToken {
                            Button(vm.localized("Clear")) { vm.applyConfig(clearASRToken: true) }
                        }
                    }
                }
            }

            Section {
                HStack {
                    if let banner = vm.configBanner {
                        Text(vm.localized(banner))
                            .foregroundStyle(vm.configBannerIsSuccess ? .green : .red)
                    }
                    Spacer()
                    Button(vm.localized(vm.isSavingConfig ? "Applying…" : "Save & Apply")) {
                        vm.applyConfig()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.isSavingConfig || vm.isImportingCCSwitch)
                }
            }
        }
    }

    private var generalTab: some View {
        Form {
            Section(vm.localized("Runtime Connection")) {
                TextField(vm.localized("Backend WebSocket URL"), text: $vm.brainWSURL)
                    .font(.system(.body, design: .monospaced))
                HStack {
                        Text("\(vm.localized("Status: "))\(vm.localized(vm.connection.rawValue.capitalized))")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(vm.localized("Reconnect")) { vm.bootAndConnect() }
                }
            }

            Section(vm.localized("Control Target (Desktop & Phone)")) {
                Picker(vm.localized("Target Device"), selection: Binding(
                    get: { vm.deviceTarget },
                    set: { vm.applyDeviceTarget(target: $0) }
                )) {
                    Text(vm.localized("macOS Desktop")).tag("auto")
                    Text(vm.localized("Android Phone (ADB)")).tag("android")
                }
                .pickerStyle(.segmented)

                if vm.deviceTarget == "android" {
                    HStack {
                        TextField(vm.localized("ADB Serial (blank = auto first USB/Wi-Fi phone)"), text: $vm.adbSerial)
                            .font(.system(.body, design: .monospaced))
                            .onSubmit { vm.applyDeviceTarget() }
                        Button(vm.localized("Refresh ADB")) {
                            Task { await vm.syncDeviceFromBackend(scanADB: true) }
                        }
                        Button(vm.localized("Open Live Phone Mirror")) {
                            vm.openPhoneConsole()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    if !vm.adbDevices.isEmpty {
                        Text("\(vm.localized("Detected ADB devices: "))\(vm.adbDevices.joined(separator: ", "))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(vm.localized("Connect an Android phone with USB Debugging enabled (or `adb connect <ip>:5555`). Speak into your Mac mic to control the phone."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section(vm.localized("Behavior")) {
                Toggle(vm.localized("Allow desktop control (Drive mode)"), isOn: $vm.driveMode)
                Text(vm.localized("New installs start in Dry Run with voice, microphone, and screen capture paused. Turn these controls on after reviewing the API endpoint and permissions."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle(vm.localized("Route short replies & transcripts to bottom captions"), isOn: $vm.routeRepliesToCaptions)
                Toggle(vm.localized("Let model see MiniSkydive's own windows"), isOn: $vm.letModelSeeOwnWindow)
            }
        }
    }

    private var permissionsTab: some View {
        Form {
            Section(vm.localized("macOS Privacy & Security")) {
                permissionRow(
                    title: vm.localized("Screen Recording"),
                    detail: vm.localized("Required for live vision context and proactive screen watch."),
                    granted: vm.hasScreenPermission,
                    action: { vm.requestScreenPermission() }
                )
                permissionRow(
                    title: vm.localized("Accessibility"),
                    detail: vm.localized("Required to click, type, scroll, and execute shortcuts on macOS."),
                    granted: vm.hasAccessibilityPermission,
                    action: { vm.requestAccessibilityPermission() }
                )
                permissionRow(
                    title: vm.localized("Microphone"),
                    detail: vm.localized("Required for 7×24 real-time streaming voice input."),
                    granted: vm.hasMicPermission,
                    action: { vm.requestMicPermission() }
                )
            }

            Section {
                HStack(spacing: 12) {
                    Button(vm.localized("Refresh Status")) {
                        vm.refreshPermissions()
                    }
                    Button(vm.localized("Relaunch App")) {
                        vm.relaunchApp()
                    }
                }
                Text(vm.localized("Tip: After replacing MiniSkydive with a newer build, if a switch in System Settings already shows ON but isn't recognized, select MiniSkydive, click '−' to remove it, then '+' to re-add it."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func permissionRow(title: String, detail: String, granted: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Label(vm.localized("Granted"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Button(vm.localized("Grant…"), action: action)
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private var shortcutsTab: some View {
        Form {
            Section(vm.localized("Global Shortcuts")) {
                shortcutRow("⌃Space", vm.localized("Mute / resume 7×24 live voice listening"))
                shortcutRow("⌥Space", vm.localized("Show or hide the Floating Companion Bar"))
                shortcutRow("⌥D", vm.localized("Toggle interactive Metal screen drawing mode"))
                shortcutRow("Esc", vm.localized("Clear screen ink / stop the current task"))
                shortcutRow("Esc × 2", vm.localized("Pause 7×24 voice & screen watch immediately"))
            }
        }
    }

    private func shortcutRow(_ keys: String, _ desc: String) -> some View {
        HStack {
            Text(keys)
                .font(.system(.body, design: .monospaced).weight(.semibold))
                .frame(width: 90, alignment: .leading)
            Text(desc)
                .foregroundStyle(.secondary)
        }
    }
}
