import Testing
import Foundation
@testable import RemoteMic

@Suite("Room commands and profile isolation", .serialized)
struct RoomTests {
    private let id = UUID()
    private let other = UUID()
    private let sn = "DEMOFAKEAC0001"
    private let adv = String(repeating: "ab", count: 15)
    private var pin: RoomTarget { .init(peripheral: id, fingerprint: RoomTarget.digest(sn,adv)) }
    private var valid: String { "  [1] SN=\(sn) rssi=-90  \(id)  adv=\(adv)\n" }
    private var nearby: String { "  [0] SN=DEMOFAKEAC0002 rssi=-30  \(other)  adv=\(adv)\n" }
    private func state(_ running: Bool) -> String {
        "    电源:\(running ? "开" : "关") 模式:heat 温度:25℃ 风速:auto 室内:20.5℃ 室外:11℃ ECO:0"
    }

    @Test(arguments: [true,false])
    func exactPowerCommandAndReadback(_ desired: Bool) throws {
        var calls = [[String]]()
        let client = RoomClient(target: pin) { args,_ in
            calls.append(args)
            switch args.first {
            case "scan": return nearby + valid
            case "status": return state(calls.count == 2 ? !desired : desired)
            default: return "✓ \(desired)\n"
            }
        }
        let result = try client.perform(desired)
        #expect(result.running == desired)
        #expect(result.indoor == "20.5" && result.mode == "制热" && result.target == "25")
        #expect(result.title.contains(desired ? "运行中" : "已关机"))
        #expect(calls == [["scan","--timeout","5s"],["status",id.uuidString],
                          [desired ? "on":"off",id.uuidString],["status",id.uuidString]])
    }

    @Test func idempotenceAndReadOnly() throws {
        var calls = 0
        let client = RoomClient(target: pin) { args,_ in
            calls += 1
            guard args.first == "status" || args.first == "scan" else { throw ClimateError.uncertain }
            return args.first == "scan" ? valid : state(false)
        }
        _ = try client.perform(nil)
        _ = try client.perform(false)
        #expect(calls == 4)
    }

    @Test func refusesOfflineMismatchAndDuplicates() {
        for scan in ["",nearby,valid + valid,valid.replacingOccurrences(of: sn, with:"DEMOFAKEAC0002"),
                     valid.replacingOccurrences(of:id.uuidString,with:other.uuidString),
                     valid.replacingOccurrences(of:adv,with:String(repeating:"cd",count:15))] {
            var count = 0
            let client = RoomClient(target: pin) { _,_ in count += 1; return scan }
            #expect(throws: ClimateError.self) { try client.perform(true) }
            #expect(count == 1)
        }
    }

    @Test func noRetryAfterUncertainWrite() {
        var commands = 0
        let client = RoomClient(target: pin) { args,_ in
            if args[0] == "scan" { return valid }
            if args[0] == "status" { return state(false) }
            commands += 1
            throw ClimateError.timeout
        }
        #expect(throws: ClimateError.uncertain) { try client.perform(true) }
        #expect(commands == 1)
        #expect(throws: ClimateError.failure) { try RoomStatus.parse("✗ 读取失败") }
    }

    @Test func processTimeoutAndFailure() throws {
        let sleeper = ClimateCLI(executable: URL(fileURLWithPath:"/bin/sleep"))
        #expect(throws: ClimateError.timeout) { try sleeper.call(["5"],timeout:0.1) }
        let bad = ClimateCLI(executable: URL(fileURLWithPath:"/usr/bin/false"))
        #expect(throws: ClimateError.failure) { try bad.call([],timeout:2) }
        let echo = ClimateCLI(executable: URL(fileURLWithPath:"/bin/echo"))
        #expect(try echo.call(["模拟"],timeout:2) == "模拟\n")
    }

    @Test func gateBlocksConcurrentAndRapidActions() {
        var gate = ClimateGate()
        let accepted83 = gate.begin(power:true,now:0)
        #expect(accepted83)
        let accepted84 = !gate.begin(power:false,now:3)
        #expect(accepted84)
        gate.finish(power:true,now:4)
        let accepted86 = !gate.begin(power:true,now:5)
        #expect(accepted86)
        let accepted87 = gate.begin(power:false,now:6.1)
        #expect(accepted87)
    }

    @Test @MainActor func importAndPressIsolation() throws {
        let remote = RemoteDeviceProfile(model: .rc003, bluetoothIdentifier: UUID(),
            mappings: .init(buttonBindings:[.volumeUp:.customShortcut,.volumeDown:.customShortcut,.ok:.returnKey],
                buttonShortcuts:[.volumeUp:.init(keyCode:69,modifierFlags:[],keyLabel:"+"),
                                 .volumeDown:.init(keyCode:78,modifierFlags:[],keyLabel:"-")],
                secondaryButtonBindings:[.home:[.doubleClick:.init(action:.commandNew,shortcut:nil)]]))
        let seed: [String:Any] = ["remoteDeviceProfiles":try JSONEncoder().encode([remote]),
                                 "remoteDeviceProfilesSchemaVersion":1,"selectedRemoteProfileID":remote.id.uuidString,
                                 "customMappingEnabled":true,"voiceKeyMode":"fn","secret":"exclude","history":"exclude"]
        let defaults = InMemoryUserDefaults(suiteName:UUID().uuidString)!
        let settings = try #require(XiaomaiSetup.load(defaults:defaults,seed:seed))
        #expect(defaults.object(forKey:"secret") == nil && defaults.object(forKey:"history") == nil)
        #expect(settings.voiceKeyMode == .function)
        #expect(settings.configuredAction(for:.home,trigger:.doubleClick).action == .commandNew)
        for button in [RemoteButton.volumeUp,.volumeDown] {
            let snap = settings.interactionSnapshot(for:button)
            #expect(snap.single.shortcut?.keyCode == (button == .volumeUp ? 69 : 78))
            #expect(snap.mode == .once)
            #expect(snap.long.action.isAppInternal && !snap.long.allowsHoldRepeat)
            let clock = InteractionClock()
            let controller = RemoteButtonInteractionController(scheduler:clock)
            var events: [ButtonAction] = []
            func edge(_ phase:RemoteButtonPhase) {
                controller.handle(phase,button:button,snapshot:snap,valid:{ true },perform:{ _,action in
                    events.append(action.action)
                    return true
                })
            }
            edge(.press)
            clock.advance(80)
            edge(.release)
            #expect(events == [.customShortcut])
            edge(.press)
            edge(.press)
            clock.advance(2500)
            edge(.release)
            clock.advance(3300)
            #expect(events == [.customShortcut,button == .volumeUp ? .airPowerOn : .airPowerOff])
            edge(.press)
            controller.cancelAll(reason:"disconnect")
            clock.advance(4900)
            #expect(events.count == 2)
        }
        XiaomaiSetup.set(.disabled,button:.volumeUp,settings:settings)
        let again = try #require(XiaomaiSetup.load(defaults:defaults,seed:seed))
        #expect(again.configuredAction(for:.volumeUp,trigger:.longPress).action == .disabled)
        #expect(again.action(for:.ok) == .returnKey)
        #expect(again.configuredAction(for:.volumeDown,trigger:.longPress).action == .airPowerOff)
        #expect(!HardwareMappingWriteAuthorization.isAuthorized)
    }

    @Test @MainActor func syntheticKeySnapshot() throws {
        let remote = RemoteDeviceProfile(model: .rc003, bluetoothIdentifier: UUID(),
            mappings: .init(buttonBindings: Dictionary(uniqueKeysWithValues: RemoteButton.xiaomiCases.map { ($0, ButtonAction.returnKey) }),
                            buttonShortcuts: [:],
                            secondaryButtonBindings: [.home: [.doubleClick: .init(action: .commandNew, shortcut: nil)]]))
        let seed: [String: Any] = [
            "remoteDeviceProfiles": try JSONEncoder().encode([remote]),
            "selectedRemoteProfileID": remote.id.uuidString,
            "remoteDeviceProfilesSchemaVersion": 1,
            "customMappingEnabled": true, "voiceKeyMode": "fn", "voiceFnTapModeEnabled": false
        ]
        let defaults = InMemoryUserDefaults(suiteName:UUID().uuidString)!
        let loaded = XiaomaiSetup.load(defaults:defaults,seed:seed)
        guard let settings = loaded else { Issue.record("Could not load local mapping"); return }
        let source = try JSONDecoder().decode([RemoteDeviceProfile].self,from:seed["remoteDeviceProfiles"] as! Data)[0]
        let valid = RemoteButton.xiaomiCases.allSatisfy { b in
            let actual = settings.configuredAction(for:b,trigger:.singleClick)
            return actual.action == source.mappings.parsedButtonBindings[b] &&
                actual.shortcut == source.mappings.parsedButtonShortcuts[b] &&
                actual.applicationProfileID == source.mappings.parsedButtonApplicationProfileIDs[b] &&
                (actual.action != .openCustomApplication || settings.customApplicationProfile(id:actual.applicationProfileID) != nil)
        }
        let preserved = source.mappings.parsedSecondaryButtonBindings.allSatisfy { b, bindings in
            bindings.allSatisfy { t, action in settings.configuredAction(for:b,trigger:t) == action }
        }
        #expect(valid && preserved)
        #expect(settings.customMappingEnabled && settings.selectedRemoteProfile?.model == .rc003)
        #expect(settings.interactionSnapshot(for:.volumeUp).long.action == .airPowerOn)
        #expect(settings.interactionSnapshot(for:.volumeDown).long.action == .airPowerOff)
        #expect(settings.voiceKeyMode == .function && !settings.voiceFnTapModeEnabled)
    }
}
private final class InteractionClock: HIDRemoteScheduling {
    final class Task: HIDRemoteScheduledTask {
        var at: UInt64
        let repeatInterval: UInt64?
        let run: () -> Void
        var cancelled = false
        init(_ at: UInt64, _ repeatInterval: UInt64?, _ run: @escaping () -> Void) {
            self.at = at; self.repeatInterval = repeatInterval; self.run = run
        }
        func cancel() { cancelled = true }
    }
    var now: UInt64 = 0
    var tasks: [Task] = []
    func schedule(afterMilliseconds: UInt64, repeatingEveryMilliseconds: UInt64?, _ action: @escaping () -> Void) -> HIDRemoteScheduledTask {
        let task = Task(now + afterMilliseconds, repeatingEveryMilliseconds, action)
        tasks.append(task)
        return task
    }
    func advance(_ target: UInt64) {
        while let task = tasks.filter({ !$0.cancelled && $0.at <= target }).min(by: { $0.at < $1.at }) {
            now = task.at
            if let interval = task.repeatInterval { task.at += interval } else { task.cancelled = true }
            task.run()
        }
        now = target
    }
}
