#if XIAOMAI
import Foundation
import CryptoKit
import Combine
import Darwin

enum ClimateError: String, Error {
    case unconfigured = "未配置屋内空调"
    case offline = "未找到屋内空调，请退出手机控制页再试"
    case ambiguous = "设备信息不一致，已停止"
    case timeout = "蓝牙操作超时，请刷新状态"
    case unavailable = "本机蓝牙工具不可用"
    case failure = "读取失败，请检查蓝牙权限和连接"
    case uncertain = "开关结果未确认，请刷新状态，勿连续操作"
}

struct RoomTarget: Decodable {
    let peripheral: UUID
    let fingerprint: String
    static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Xiaomai")
    static func load() throws -> Self {
        let url = directory.appendingPathComponent("room.json")
        guard let data = try? Data(contentsOf: url),
              let pin = try? JSONDecoder().decode(Self.self, from: data),
              pin.fingerprint.count == 64 else { throw ClimateError.unconfigured }
        return pin
    }

    static func digest(_ sn: String, _ advertisement: String) -> String {
        SHA256.hash(data: Data((sn + "|" + advertisement.lowercased()).utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    func match(_ result: String) throws -> String {
        var found = false
        for row in result.split(separator: "\n") {
            let parts = row.split(separator: " ").map(String.init)
            guard parts.count == 5, parts[1].hasPrefix("SN="), parts[4].hasPrefix("adv="),
                  let id = UUID(uuidString: parts[3]) else { continue }
            let sn = String(parts[1].dropFirst(3)), adv = String(parts[4].dropFirst(4))
            let same = sn.count == 14 && adv.count == 30 && Self.digest(sn, adv) == fingerprint
            guard same || id == peripheral else { continue }
            guard !found, same && id == peripheral else { throw ClimateError.ambiguous }
            found = true
        }
        guard found else { throw ClimateError.offline }
        return peripheral.uuidString
    }
}

struct RoomStatus: Equatable {
    let running: Bool
    let mode: String
    let target: String
    let indoor: String
    var title: String { running ? "运行中 · " + mode : "已关机 · 上次设置为" + mode }
    static func parse(_ result: String) throws -> Self {
        let modes = ["heat":"制热","cool":"制冷","auto":"自动","dry":"除湿","fan":"送风","smart_dry":"智能除湿"]
        guard !result.contains("✗"),
              let m = result.firstMatch(of: #/电源:(开|关) 模式:([a-z_]+) 温度:(-?[0-9]+(?:\.[0-9]+)?)℃ 风速:\S+ 室内:(-?[0-9]+(?:\.[0-9]+)?)℃/#),
              let mode = modes[String(m.2)] else { throw ClimateError.failure }
        return Self(running: m.1 == "开", mode: mode, target: String(m.3), indoor: String(m.4))
    }
}

struct ClimateCLI {
    let executable: URL
    static let local = Self(executable: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".local/bin/midea-ble-go"))

    // Called only on the worker queue. No shell, known-device cache, raw output or retries.
    func call(_ arguments: [String], timeout: TimeInterval) throws -> String {
        let task = Process(), pipe = Pipe()
        task.executableURL = executable
        task.arguments = arguments
        task.environment = ["HOME":"/dev/null","PATH":"/usr/bin:/bin","LANG":"en_US.UTF-8"]
        task.standardInput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        task.standardOutput = pipe
        let done = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in done.signal() }
        do { try task.run() } catch { throw ClimateError.unavailable }
        let buffer = OutputBuffer()
        let drained = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            defer { drained.signal() }
            while true {
                let data = pipe.fileHandleForReading.availableData
                if data.isEmpty { break }
                if buffer.data.count <= 65536 { buffer.data.append(data) }
            }
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            if task.isRunning { task.terminate() }
            if done.wait(timeout: .now() + 0.5) == .timedOut, task.isRunning {
                _ = Darwin.kill(task.processIdentifier, SIGKILL)
            }
            throw ClimateError.timeout
        }
        guard drained.wait(timeout: .now() + 1) == .success, task.terminationStatus == 0,
              buffer.data.count <= 65536, let result = String(data: buffer.data, encoding: .utf8)
        else { throw ClimateError.failure }
        return result
    }

    private final class OutputBuffer: @unchecked Sendable { var data = Data() }
}

struct RoomClient {
    let target: RoomTarget
    let run: ([String], TimeInterval) throws -> String
    func perform(_ power: Bool?) throws -> RoomStatus {
        let id = try target.match(run(["scan","--timeout","5s"], 10))
        let status = try RoomStatus.parse(run(["status",id], 26))
        guard let power, status.running != power else { return status }
        do {
            let response = try run([power ? "on" : "off",id], 26)
            guard response.trimmingCharacters(in: .whitespacesAndNewlines) == (power ? "✓ true" : "✓ false")
            else { throw ClimateError.uncertain }
            let confirmed = try RoomStatus.parse(run(["status",id], 26))
            guard confirmed.running == power else { throw ClimateError.uncertain }
            return confirmed
        } catch { throw ClimateError.uncertain }
    }
}

struct ClimateGate {
    private(set) var busy = false
    private var lastFinish = -Double.infinity
    mutating func begin(power: Bool?, now: Double) -> Bool {
        guard !busy, power == nil || now - lastFinish >= 2 else { return false }
        busy = true
        return true
    }
    mutating func finish(power: Bool?, now: Double) {
        busy = false
        if power != nil { lastFinish = now }
    }
}

@MainActor final class RoomClimate: ObservableObject {
    static let shared = RoomClimate()
    @Published private(set) var status: RoomStatus?
    @Published private(set) var note = "点刷新查看当前状态"
    @Published private(set) var gate = ClimateGate()
    private let queue = DispatchQueue(label: "local.xiaomai.climate", qos: .userInitiated)
    func request(_ power: Bool? = nil) {
        guard gate.begin(power: power, now: ProcessInfo.processInfo.systemUptime) else { return }
        note = power == nil ? "正在读取…" : (power == true ? "正在核对并开机…" : "正在核对并关机…")
        status = nil
        queue.async {
            let result = Result {
                try RoomClient(target: RoomTarget.load(), run: ClimateCLI.local.call).perform(power)
            }
            DispatchQueue.main.async {
                self.gate.finish(power: power, now: ProcessInfo.processInfo.systemUptime)
                switch result {
                case .success(let state):
                    self.status = state
                    self.note = "更新于 " + Date().formatted(date: .omitted, time: .standard)
                case .failure(let error):
                    self.note = ((error as? ClimateError) ?? .failure).rawValue
                }
            }
        }
    }
}
#endif
