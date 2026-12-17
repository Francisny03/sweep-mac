import Foundation
import CoreBluetooth

/// Reads the standard Bluetooth LE Battery Service (0x180F) of devices already connected to this Mac.
/// Covers devices that share their battery over LE (many phones, earbuds and mice); classic-only devices don't.
final class BLEBattery: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    /// One reader for the whole app, so macOS asks for Bluetooth only once.
    static let shared = BLEBattery()
    private static let batteryService = CBUUID(string: "180F")
    private static let batteryLevel = CBUUID(string: "2A19")

    /// Peripheral name → battery percent.
    private(set) var levels: [String: Int] = [:]
    var onChange: (([String: Int]) -> Void)?

    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]

    /// Starts Bluetooth on first use (macOS asks the user once), then rereads levels.
    func refresh() {
        guard let central else {
            central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
            return
        }
        read(with: central)
    }

    private func read(with central: CBCentralManager) {
        guard central.state == .poweredOn else { return }
        for peripheral in central.retrieveConnectedPeripherals(withServices: [Self.batteryService]) {
            peripherals[peripheral.identifier] = peripheral
            peripheral.delegate = self
            if peripheral.state == .connected, let characteristic = levelCharacteristic(of: peripheral) {
                peripheral.readValue(for: characteristic)
            } else {
                central.connect(peripheral)
            }
        }
    }

    private func levelCharacteristic(of peripheral: CBPeripheral) -> CBCharacteristic? {
        peripheral.services?.first { $0.uuid == Self.batteryService }?
            .characteristics?.first { $0.uuid == Self.batteryLevel }
    }

    // MARK: CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        read(with: central)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([Self.batteryService])
    }

    // MARK: CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for service in peripheral.services ?? [] where service.uuid == Self.batteryService {
            peripheral.discoverCharacteristics([Self.batteryLevel], for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for characteristic in service.characteristics ?? [] where characteristic.uuid == Self.batteryLevel {
            peripheral.readValue(for: characteristic)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == Self.batteryLevel, let byte = characteristic.value?.first,
              let name = peripheral.name, byte <= 100 else { return }
        levels[name] = Int(byte)
        onChange?(levels)
    }
}
