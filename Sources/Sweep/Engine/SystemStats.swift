import Foundation
import Darwin
import IOKit.ps
import CoreWLAN
import IOBluetooth
import CoreLocation

/// Live readings for the menu bar panel. Sampled only while the panel is open.
@MainActor @Observable
final class SystemStats {
    struct Battery {
        var percent: Int
        var charging: Bool
        var charged: Bool
        var onPower: Bool
        var minutesLeft: Int?
    }

    var disk = Disk.usage()
    var cpuLoad: Double = 0                 // 0…1
    var memoryUsed: UInt64 = 0
    var memoryTotal: UInt64 = ProcessInfo.processInfo.physicalMemory
    var memoryPressure: Int = 0             // 0…100
    var battery: Battery?
    var networkName = L("Network")
    var downBytesPerSec: Double = 0
    var upBytesPerSec: Double = 0
    var speedTest: SpeedTest = .idle
    var cpuTemperature: Double?             // °C, nil when the Mac has no readable sensor
    var devices: [BluetoothDevice] = []

    struct BluetoothDevice: Identifiable, Equatable {
        var id: String { name }
        let name: String
        let kind: String                    // "Headset", "Keyboard", …
        let battery: Int?                   // lowest of main / left / right, nil if not reported
    }

    enum SpeedTest: Equatable {
        case idle, running
        case done(down: Double, up: Double)  // bits per second
        case failed
    }

    private var timer: Timer?
    private var lastTicks: [UInt32]?
    private var lastNet: (down: UInt64, up: UInt64, at: Date)?
    private var lastDeviceRead = Date.distantPast
    private let ble = BLEBattery.shared
    private var bleLevels: [String: Int] = [:]
    private var profilerDevices: [BluetoothDevice] = []

    func start() {
        // macOS only gives the Wi-Fi name to apps allowed to use Location. Asked once.
        LocationAccess.shared.onChange = { [weak self] in Task { @MainActor in self?.sample() } }
        LocationAccess.shared.requestIfNeeded()
        sample()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func sample() {
        disk = Disk.usage()
        sampleCPU()
        sampleMemory()
        battery = Self.readBattery()
        sampleNetwork()
        cpuTemperature = Thermal.cpuDie()
        if Date.now.timeIntervalSince(lastDeviceRead) > 20 {
            lastDeviceRead = .now
            ble.onChange = { [weak self] levels in
                Task { @MainActor in
                    self?.bleLevels = levels
                    self?.mergeDevices()
                }
            }
            ble.refresh()
            Task.detached(priority: .utility) {
                let list = Self.readBluetooth()
                await MainActor.run {
                    self.profilerDevices = list
                    self.mergeDevices()
                }
            }
        }
    }

    // MARK: Bluetooth

    /// macOS's own list, with battery levels filled in from the Bluetooth stack, then from Bluetooth LE.
    private func mergeDevices() {
        let classic = Self.classicLevels()
        var merged = profilerDevices.map { device -> BluetoothDevice in
            guard device.battery == nil,
                  let level = classic[device.name] ?? Self.match(device.name, in: bleLevels) else { return device }
            return BluetoothDevice(name: device.name, kind: device.kind, battery: level)
        }
        for (name, level) in bleLevels where !merged.contains(where: { Self.sameDevice($0.name, name) }) {
            merged.append(BluetoothDevice(name: name, kind: "Device", battery: level))
        }
        devices = merged.sorted { $0.name < $1.name }
    }

    /// Battery levels macOS keeps for connected classic Bluetooth devices (headphones and earbuds that
    /// report it over the hands-free profile). Earbuds report left and right: the lower one is shown.
    private static func classicLevels() -> [String: Int] {
        var levels: [String: Int] = [:]
        for device in (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? [] where device.isConnected() {
            guard let name = device.name else { continue }
            func read(_ key: String) -> Int? {
                guard device.responds(to: NSSelectorFromString(key)),
                      let value = (device.value(forKey: key) as? NSNumber)?.intValue, (1...100).contains(value) else { return nil }
                return value
            }
            let buds = [read("batteryPercentLeft"), read("batteryPercentRight")].compactMap { $0 }
            if let level = read("batteryPercentSingle") ?? buds.min() ?? read("batteryPercentCombined") {
                levels[name] = level
            }
        }
        return levels
    }

    /// LE names are often shorter ("iPhone" vs "Sam's iPhone").
    private static func sameDevice(_ a: String, _ b: String) -> Bool {
        let x = a.lowercased(), y = b.lowercased()
        return x == y || x.hasPrefix(y) || y.hasPrefix(x)
    }

    private static func match(_ name: String, in levels: [String: Int]) -> Int? {
        levels.first { sameDevice(name, $0.key) }?.value
    }

    /// Connected devices from `system_profiler`. macOS only knows the battery of devices that report it.
    nonisolated private static func readBluetooth() -> [BluetoothDevice] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let root = (json["SPBluetoothDataType"] as? [[String: Any]])?.first,
              let connected = root["device_connected"] as? [[String: [String: Any]]] else { return [] }
        var result: [BluetoothDevice] = []
        for entry in connected {
            for (name, info) in entry {
                // Phones and tablets connected over Bluetooth LE come without a type: guess it from the name.
                let lower = name.lowercased()
                let kind = info["device_minorType"] as? String
                    ?? (lower.contains("iphone") || lower.contains("phone") || lower.contains("galaxy") || lower.contains("pixel") ? "Phone"
                        : lower.contains("ipad") || lower.contains("tab") ? "Tablet"
                        : lower.contains("watch") ? "Watch" : "Device")
                let levels = ["device_batteryLevelMain", "device_batteryLevelLeft", "device_batteryLevelRight"]
                    .compactMap { (info[$0] as? String).flatMap { Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "% "))) } }
                result.append(BluetoothDevice(name: name, kind: kind, battery: levels.min()))
            }
        }
        return result.sorted { $0.name < $1.name }
    }

    // MARK: CPU

    private func sampleCPU() {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }
        let ticks = [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3] // user, system, idle, nice
        if let last = lastTicks {
            let delta = zip(ticks, last).map { Double($0 &- $1) }
            let total = delta.reduce(0, +)
            if total > 0 { cpuLoad = 1 - delta[2] / total }
        }
        lastTicks = ticks
    }

    // MARK: Memory

    private func sampleMemory() {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        if result == KERN_SUCCESS {
            let page = UInt64(vm_kernel_page_size)
            // Same idea as Activity Monitor's "Memory Used": app memory + wired + compressed.
            let app = UInt64(stats.internal_page_count) &- UInt64(stats.purgeable_count)
            memoryUsed = (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
        }
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_level", &level, &size, nil, 0) == 0 {
            memoryPressure = max(0, min(100, 100 - Int(level)))
        }
    }

    // MARK: Battery

    private static func readBattery() -> Battery? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            let current = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let maxCap = d[kIOPSMaxCapacityKey] as? Int ?? 100
            let minutes = d[kIOPSTimeToEmptyKey] as? Int
            return Battery(percent: maxCap > 0 ? current * 100 / maxCap : current,
                           charging: d[kIOPSIsChargingKey] as? Bool ?? false,
                           charged: d[kIOPSIsChargedKey] as? Bool ?? false,
                           onPower: (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue,
                           minutesLeft: (minutes ?? -1) > 0 ? minutes : nil)
        }
        return nil
    }

    // MARK: Network

    private func sampleNetwork() {
        var down: UInt64 = 0, up: UInt64 = 0
        var first: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&first) == 0, let start = first {
            var cursor: UnsafeMutablePointer<ifaddrs>? = start
            while let ifa = cursor {
                let name = String(cString: ifa.pointee.ifa_name)
                if name.hasPrefix("en"), let addr = ifa.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
                   let data = ifa.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) {
                    down += UInt64(data.pointee.ifi_ibytes)
                    up += UInt64(data.pointee.ifi_obytes)
                }
                cursor = ifa.pointee.ifa_next
            }
            freeifaddrs(start)
        }
        let now = Date()
        if let last = lastNet {
            let dt = now.timeIntervalSince(last.at)
            if dt > 0 {
                // Counters are 32-bit per interface on some Macs and can wrap: ignore negative jumps.
                downBytesPerSec = down >= last.down ? Double(down - last.down) / dt : 0
                upBytesPerSec = up >= last.up ? Double(up - last.up) / dt : 0
            }
        }
        lastNet = (down, up, now)
        let wifi = CWWiFiClient.shared().interface()
        if let ssid = wifi?.ssid() {
            networkName = ssid
        } else if wifi?.powerOn() == true {
            networkName = "Wi‑Fi"
        } else {
            networkName = L("Network")
        }
    }

    /// Runs macOS's own `networkQuality` tool (about 15 seconds).
    func runSpeedTest() {
        guard speedTest != .running else { return }
        speedTest = .running
        Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/networkQuality")
            process.arguments = ["-c"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            var outcome: SpeedTest = .failed
            if (try? process.run()) != nil {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let dl = (json["dl_throughput"] as? NSNumber)?.doubleValue,
                   let ul = (json["ul_throughput"] as? NSNumber)?.doubleValue {
                    outcome = .done(down: dl, up: ul)
                }
            }
            let result = outcome
            await MainActor.run { self.speedTest = result }
        }
    }
}

extension Double {
    /// "1,2 MB/s" style rate.
    var rateText: String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = [.useKB, .useMB, .useGB]
        f.allowsNonnumericFormatting = false
        return f.string(fromByteCount: self < 1_000 ? 0 : Int64(self)) + "/s"
    }
    /// "245 Mbps" from bits per second.
    var mbpsText: String { String(format: "%.0f Mbps", self / 1_000_000) }
}

/// CPU die temperature from the Apple Silicon power manager sensors ("PMU tdie…").
/// Uses IOKit's HID event system, the same source as Activity Monitor-style tools. No admin rights needed.
enum Thermal {
    @_silgen_name("IOHIDEventSystemClientCreate")
    private static func clientCreate(_ allocator: CFAllocator?) -> Unmanaged<AnyObject>?
    @_silgen_name("IOHIDEventSystemClientSetMatching")
    private static func setMatching(_ client: AnyObject, _ matching: CFDictionary) -> Int32
    @_silgen_name("IOHIDEventSystemClientCopyServices")
    private static func copyServices(_ client: AnyObject) -> Unmanaged<CFArray>?
    @_silgen_name("IOHIDServiceClientCopyProperty")
    private static func copyProperty(_ service: AnyObject, _ key: CFString) -> Unmanaged<AnyObject>?
    @_silgen_name("IOHIDServiceClientCopyEvent")
    private static func copyEvent(_ service: AnyObject, _ type: Int64, _ options: Int32, _ timestamp: Int64) -> Unmanaged<AnyObject>?
    @_silgen_name("IOHIDEventGetFloatValue")
    private static func floatValue(_ event: AnyObject, _ field: Int32) -> Double

    private static let temperatureEvent: Int64 = 15

    /// Kept alive for the app's lifetime: the sensor services below belong to it.
    private static let client: AnyObject? = clientCreate(kCFAllocatorDefault)?.takeRetainedValue()

    private static let sensors: [AnyObject] = {
        guard let client else { return [] }
        _ = setMatching(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        let all = copyServices(client)?.takeRetainedValue() as? [AnyObject] ?? []
        return all.filter { service in
            let name = copyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String ?? ""
            return name.hasPrefix("PMU tdie") || name.hasPrefix("pACC MTR Temp") || name.hasPrefix("eACC MTR Temp")
        }
    }()

    /// Hottest CPU sensor, or nil (Intel Macs, or nothing readable).
    static func cpuDie() -> Double? {
        let values = sensors.compactMap { service -> Double? in
            guard let event = copyEvent(service, temperatureEvent, 0, 0)?.takeRetainedValue() else { return nil }
            let value = floatValue(event, Int32(temperatureEvent << 16))
            return value > 5 && value < 130 ? value : nil
        }
        return values.max()
    }
}

/// Asks for Location once. Sweep never reads a position: macOS requires this permission to reveal
/// the name of the Wi-Fi network.
final class LocationAccess: NSObject, CLLocationManagerDelegate {
    /// One for the whole app: a manager that goes away while macOS is asking loses the answer.
    static let shared = LocationAccess()
    private let manager = CLLocationManager()
    private var asked = false
    var onChange: (() -> Void)?

    override init() {
        super.init()
        manager.delegate = self
    }

    func requestIfNeeded() {
        if manager.authorizationStatus == .notDetermined && !asked {
            asked = true
            manager.requestWhenInUseAuthorization()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        onChange?()
    }
}
