#if XIAOMAI
import AppKit
import SwiftUI

enum XiaomaiSetup {
    static let identifier = "local.bug.Xiaomai"
    static let keys: Set<String> = [
        "selectedRemoteProfileID","remoteDeviceProfilesSchemaVersion","remoteDeviceProfiles",
        "customMappingEnabled","customApplicationProfiles","buttonBindings","buttonShortcuts",
        "buttonApplicationProfileIDs","buttonInteractionSettings","secondaryButtonBindings",
        "voiceKeyMode","voiceFnTapModeEnabled","selectedAudioDeviceUID","onboarding.voiceTool",
        "onboarding.remoteAvailability","onboarding.controlMethod","onboarding.completedVersion",
        "onboarding.step","onboarding.migrationVersion","onboarding.installStateMigrationVersion"
    ]
    static func load(defaults: UserDefaults, seed: [String: Any]) -> AppSettings? {
        let first = !defaults.bool(forKey: "xiaomai.ready")
        if first {
            guard let data = seed["remoteDeviceProfiles"] as? Data,
                  let profiles = try? JSONDecoder().decode([RemoteDeviceProfile].self, from: data),
                  profiles.count == 1, let remote = profiles.first, remote.model == .rc003,
                  remote.bluetoothIdentifier != nil,
                  remote.id.uuidString == seed["selectedRemoteProfileID"] as? String else { return nil }
            for (k, v) in seed where keys.contains(k) { defaults.set(v, forKey: k) }
            defaults.set(remote.id.uuidString, forKey: "xiaomai.remote")
        }
        let settings = AppSettings(defaults: defaults)
        guard settings.selectedRemoteProfile?.model == .rc003,
              settings.selectedRemoteProfileID?.uuidString == defaults.string(forKey: "xiaomai.remote") else { return nil }
        if first {
            settings.applicationLanguage = .simplifiedChinese
            set(.airPowerOn, button: .volumeUp, settings: settings)
            set(.airPowerOff, button: .volumeDown, settings: settings)
            defaults.set(true, forKey: "xiaomai.ready")
        }
        return settings
    }

    static func set(_ action: ButtonAction, button: RemoteButton, settings: AppSettings) {
        settings.setHoldMode(.once, for: button)
        settings.setBaseBinding(.init(action: action, shortcut: nil), for: button,
                                trigger: .longPress, profileID: settings.selectedRemoteProfileID)
    }
}

@main
@MainActor
enum XiaomaiApp {
    static func main() {
        guard Bundle.main.bundleIdentifier == XiaomaiSetup.identifier,
              let url = ApplicationInstanceGuard.defaultLockURL(),
              case .acquired(let lock) = ApplicationInstanceLock.acquire(at: url) else { return }
        let app = NSApplication.shared
        let delegate = XiaomaiDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime((lock, delegate)) { app.run() }
    }
}

@MainActor
private final class XiaomaiDelegate: NSObject, NSApplicationDelegate {
    private var model: BridgeAppModel?
    private var window: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private var officialRunning: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.hd838a.RemoteMic")
            .contains { !$0.isTerminated }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let appMenu = NSMenu()
        let menu = NSMenu()
        menu.addItem(withTitle: "退出小麦", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let rootItem = NSMenuItem()
        appMenu.addItem(rootItem)
        rootItem.submenu = menu
        NSApp.mainMenu = appMenu
        let center = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.willLaunchApplicationNotification, NSWorkspace.didLaunchApplicationNotification] {
            observers.append(center.addObserver(forName: event, object: nil, queue: .main) { note in
                if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                   app.bundleIdentifier == "com.hd838a.RemoteMic" { NSApp.terminate(nil) }
            })
        }
        guard !officialRunning else {
            fail("请先从菜单栏退出官方 SayAll，再打开小麦。")
            return
        }
        let file = RoomTarget.directory.appendingPathComponent("keys.plist")
        let seed = (try? Data(contentsOf: file)).flatMap {
            try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String:Any]
        } ?? [:]
        guard let settings = XiaomaiSetup.load(defaults: .standard, seed: seed) else {
            fail("未能载入本机 RC003 配置，未接管遥控器。")
            return
        }
        guard !officialRunning else { NSApp.terminate(nil); return }
        HardwareMappingWriteAuthorization.authorize()
        let bridge = BridgeAppModel(settings: settings)
        model = bridge
        let root = XiaomaiPanel(model: bridge, settings: settings, localization: LocalizationStore(settings: settings))
        let w = NSWindow(contentViewController: NSHostingController(rootView: root))
        w.title = "小麦"
        w.setContentSize(NSSize(width: 620, height: 655))
        w.styleMask.insert(.resizable)
        w.isReleasedWhenClosed = false
        w.center()
        window = w
        w.makeKeyAndOrderFront(nil)
        let lifecycle: [(Notification.Name, SystemAudioLifecycleEvent)] = [
            (NSWorkspace.screensDidSleepNotification, .screenDidSleep),
            (NSWorkspace.screensDidWakeNotification, .screenDidWake),
            (NSWorkspace.sessionDidResignActiveNotification, .sessionDidResignActive),
            (NSWorkspace.sessionDidBecomeActiveNotification, .sessionDidBecomeActive),
            (NSWorkspace.willSleepNotification, .systemWillSleep),
            (NSWorkspace.didWakeNotification, .systemDidWake)
        ]
        for (name, event) in lifecycle {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak bridge] _ in
                bridge?.handleSystemAudioLifecycle(event)
            })
        }
        bridge.startIfNeeded()
    }
    private func fail(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "退出小麦")
        alert.runModal()
        NSApp.terminate(nil)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationDidBecomeActive(_ notification: Notification) {
        if model != nil && officialRunning { NSApp.terminate(nil); return }
        model?.refreshHIDAfterPermissionChange()
    }
}

@MainActor
struct XiaomaiPanel: View {
    @ObservedObject var model: BridgeAppModel
    @ObservedObject var settings: AppSettings
    let localization: LocalizationStore
    @ObservedObject private var climate = RoomClimate.shared
    @State private var more = false
    @State private var voice = false
    private let ink = Color(red: 0.04, green: 0.52, blue: 0.48)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Image(systemName: "waveform").font(.title).foregroundStyle(.white)
                        .frame(width: 46, height: 46).background(ink.gradient, in: RoundedRectangle(cornerRadius: 14))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("小麦").font(.system(size: 23, weight: .bold))
                        Text("RC003  ·  " + (model.isConnected ? "已连接" : "未连接")).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("重新检测") { model.reconnect(); model.recheckRemoteInput() }
                }
                card("语音输入", "mic") {
                    HStack {
                        Text(model.isStreaming ? "语音输入中" : "按住语音键说话，松开结束")
                        Spacer()
                        Text(model.isAudioOutputReady ? "音频就绪" : "检查虚拟音频设备").foregroundStyle(.secondary)
                    }
                    Text(model.hidStatus.text(using: localization)).foregroundStyle(.secondary)
                    DisclosureGroup("语音与权限", isExpanded: $voice) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(model.voiceShortcutStatus.text(using: localization))
                            Text(model.audioStatus.text(using: localization))
                            Picker("触发键", selection: Binding(get: { settings.voiceKeyMode }, set: { model.setVoiceKeyMode($0) })) {
                                Text("Fn").tag(VoiceKeyMode.function)
                                Text("左 ⌘").tag(VoiceKeyMode.leftCommand)
                                Text("右 ⌘").tag(VoiceKeyMode.rightCommand)
                                Text("左 ⌥").tag(VoiceKeyMode.leftOption)
                                Text("右 ⌥").tag(VoiceKeyMode.rightOption)
                            }.pickerStyle(.segmented).disabled(model.isStreaming)
                            HStack {
                                Button("输入监控") { model.requestInputMonitoringPermission() }
                                Button("辅助功能") { model.requestAccessibilityPermission() }
                            }
                        }.padding(.top, 8)
                    }
                }
                card("屋内空调", "air.conditioner.horizontal") {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            if let s = climate.status {
                                Text(s.title).font(.headline)
                                Text("设定 " + s.target + " ℃     室温 " + s.indoor + " ℃").monospacedDigit()
                            }
                            Text(climate.note).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if climate.gate.busy { ProgressView().controlSize(.small) }
                        Button("刷新") { climate.request() }.disabled(climate.gate.busy)
                    }
                }
                card("按键映射", "rectangle.grid.2x2") {
                    Text("长按 " + String(settings.interactionSettings.longPressMilliseconds) + " 毫秒触发一次，松手不再单击。")
                        .foregroundStyle(.secondary)
                    ForEach([RemoteButton.volumeUp, .volumeDown]) { button in
                        HStack {
                            Text(button == .volumeUp ? "音量 ＋" : "音量 －").fontWeight(.medium)
                            Text("单击 " + label(button, .singleClick)).foregroundStyle(.secondary)
                            Spacer()
                            Picker("长按", selection: Binding(
                                get: { settings.configuredAction(for: button, trigger: .longPress).action },
                                set: { XiaomaiSetup.set($0, button: button, settings: settings) }
                            )) {
                                Text("开空调").tag(ButtonAction.airPowerOn)
                                Text("关空调").tag(ButtonAction.airPowerOff)
                                Text("不执行").tag(ButtonAction.disabled)
                            }.pickerStyle(.segmented).frame(width: 285)
                        }
                    }
                    Divider()
                    DisclosureGroup("其他按键", isExpanded: $more) {
                        Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 10) {
                            GridRow { Text("按键"); Text("单击"); Text("双击"); Text("长按") }.foregroundStyle(.secondary)
                            ForEach(RemoteButton.xiaomiCases.filter { $0 != .volumeUp && $0 != .volumeDown }) { button in
                                GridRow {
                                    Text(button.displayName(using: localization))
                                    Text(label(button, .singleClick))
                                    Text(label(button, .doubleClick))
                                    Text(label(button, .longPress))
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
                    }
                }
            }.padding(22)
        }.frame(minWidth: 570, idealWidth: 620, minHeight: 520, idealHeight: 655)
            .tint(ink).font(.system(size: 13))
    }

    private func label(_ button: RemoteButton, _ trigger: ButtonTrigger) -> String {
        let c = settings.configuredAction(for: button, trigger: trigger)
        if c.action == .disabled { return "—" }
        if c.action == .customShortcut, let shortcut = c.shortcut { return shortcut.displayName(using: localization) }
        if c.action == .openCustomApplication, let app = settings.customApplicationProfile(id: c.applicationProfileID) { return app.displayName }
        return c.action.displayName(using: localization)
    }

    private func card<Content: View>(_ name: String, _ icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(name, systemImage: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(ink)
            content()
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(.primary.opacity(0.08)))
    }
}
#endif
