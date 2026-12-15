import CoreBluetooth
import Foundation
import Observation
import UIKit

struct DiscoveredGoPro: Identifiable, Equatable {
    let id: UUID
    let name: String
    let rssi: Int
}

enum GoProBLEState: Equatable {
    case idle
    case bluetoothUnavailable(String)
    case scanning
    case connecting(String)
    case readingCredentials
    case ready(name: String)
    case error(String)

    var statusText: String {
        switch self {
        case .idle:
            return "Bereit für BLE-Scan"
        case .bluetoothUnavailable(let msg):
            return msg
        case .scanning:
            return "Suche nach GoPro"
        case .connecting(let name):
            return "Verbinde mit \(name)"
        case .readingCredentials:
            return "Lese WLAN-Zugangsdaten"
        case .ready(let name):
            return "\(name) gekoppelt"
        case .error(let msg):
            return msg
        }
    }
}

@Observable
@MainActor
final class GoProBLEManager: NSObject {
    private enum UUIDs {
        static let goproControlService = CBUUID(string: "0000FEA6-0000-1000-8000-00805F9B34FB")
        static let gpapcService = CBUUID(string: "B5F90001-AA8D-11E3-9046-0002A5D5C51B")
        static let wifiPasswordChar = CBUUID(string: "B5F90002-AA8D-11E3-9046-0002A5D5C51B")
        static let wifiSSIDChar = CBUUID(string: "B5F90003-AA8D-11E3-9046-0002A5D5C51B")
        static let commandChar = CBUUID(string: "B5F90072-AA8D-11E3-9046-0002A5D5C51B")
        static let commandRespChar = CBUUID(string: "B5F90073-AA8D-11E3-9046-0002A5D5C51B")
    }

    var state: GoProBLEState = .idle
    var discoveredCameras: [DiscoveredGoPro] = []
    var wifiSSID: String = ""
    var wifiPassword: String = ""
    var isWiFiAPEnabled: Bool = false
    var passwordCopiedBanner: Bool = false

    @ObservationIgnored private var centralManager: CBCentralManager!
    @ObservationIgnored private var peripherals: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var activePeripheral: CBPeripheral?
    @ObservationIgnored private var commandCharacteristic: CBCharacteristic?
    @ObservationIgnored private var ssidCharacteristic: CBCharacteristic?
    @ObservationIgnored private var passwordCharacteristic: CBCharacteristic?
    @ObservationIgnored private var pendingScanAfterPowerOn = false

    override init() {
        super.init()
        self.centralManager = CBCentralManager(delegate: self, queue: nil)
    }

    func startScan() {
        discoveredCameras = []
        guard centralManager.state == .poweredOn else {
            pendingScanAfterPowerOn = true
            if centralManager.state == .unauthorized {
                state = .bluetoothUnavailable("Bluetooth-Berechtigung in iOS-Einstellungen aktivieren")
            } else if centralManager.state == .poweredOff {
                state = .bluetoothUnavailable("Bluetooth am iPhone einschalten")
            }
            return
        }

        state = .scanning
        centralManager.scanForPeripherals(
            withServices: [UUIDs.goproControlService],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
    }

    func stopScan() {
        centralManager.stopScan()
        if case .scanning = state {
            state = .idle
        }
    }

    func connect(to camera: DiscoveredGoPro) {
        guard let peripheral = peripherals[camera.id] else { return }
        stopScan()
        activePeripheral = peripheral
        peripheral.delegate = self
        state = .connecting(camera.name)
        centralManager.connect(peripheral, options: nil)
    }

    func disconnect() {
        if let peripheral = activePeripheral {
            centralManager.cancelPeripheralConnection(peripheral)
        }
        activePeripheral = nil
        commandCharacteristic = nil
        ssidCharacteristic = nil
        passwordCharacteristic = nil
        isWiFiAPEnabled = false
        state = .idle
    }

    func enableWiFiAP() {
        guard let peripheral = activePeripheral, let cmd = commandCharacteristic else { return }
        // OpenGoPro BLE command: Set AP Control ON -> 03 17 01 01
        let payload = Data([0x03, 0x17, 0x01, 0x01])
        let writeType: CBCharacteristicWriteType = cmd.properties.contains(.write) ? .withResponse : .withoutResponse
        peripheral.writeValue(payload, for: cmd, type: writeType)
        isWiFiAPEnabled = true
    }

    func disableWiFiAP() {
        guard let peripheral = activePeripheral, let cmd = commandCharacteristic else { return }
        let payload = Data([0x03, 0x17, 0x01, 0x00])
        let writeType: CBCharacteristicWriteType = cmd.properties.contains(.write) ? .withResponse : .withoutResponse
        peripheral.writeValue(payload, for: cmd, type: writeType)
        isWiFiAPEnabled = false
    }

    func refreshCredentials() {
        guard let peripheral = activePeripheral else { return }
        if let ssid = ssidCharacteristic {
            peripheral.readValue(for: ssid)
        }
        if let pass = passwordCharacteristic {
            peripheral.readValue(for: pass)
        }
    }

    func copyPasswordToClipboard() {
        guard !wifiPassword.isEmpty else { return }
        UIPasteboard.general.string = wifiPassword
        passwordCopiedBanner = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            self.passwordCopiedBanner = false
        }
    }

    func openSystemWiFiSettings() {
        if !wifiPassword.isEmpty {
            UIPasteboard.general.string = wifiPassword
            passwordCopiedBanner = true
        }
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

extension GoProBLEManager: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let currentState = central.state
        Task { @MainActor in
            switch currentState {
            case .poweredOn:
                if self.pendingScanAfterPowerOn {
                    self.pendingScanAfterPowerOn = false
                    self.startScan()
                }
            case .poweredOff:
                self.state = .bluetoothUnavailable("Bluetooth ist ausgeschaltet")
            case .unauthorized:
                self.state = .bluetoothUnavailable("Bluetooth-Zugriff verweigert")
            case .unsupported:
                self.state = .bluetoothUnavailable("BLE wird auf diesem Gerät nicht unterstützt")
            default:
                break
            }
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let localName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            ?? peripheral.name
            ?? "GoPro Kamera"
        let rssiValue = RSSI.intValue
        Task { @MainActor in
            self.peripherals[peripheral.identifier] = peripheral
            let entry = DiscoveredGoPro(id: peripheral.identifier, name: localName, rssi: rssiValue)
            if let index = self.discoveredCameras.firstIndex(where: { $0.id == entry.id }) {
                self.discoveredCameras[index] = entry
            } else {
                self.discoveredCameras.append(entry)
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            self.state = .readingCredentials
            peripheral.discoverServices([UUIDs.goproControlService, UUIDs.gpapcService])
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        let message = error?.localizedDescription ?? "Verbindung fehlgeschlagen"
        Task { @MainActor in
            self.state = .error(message)
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        Task { @MainActor in
            if self.activePeripheral?.identifier == peripheral.identifier {
                self.isWiFiAPEnabled = false
                self.state = .idle
            }
        }
    }
}

extension GoProBLEManager: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let services = peripheral.services ?? []
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        let chars = service.characteristics ?? []
        Task { @MainActor in
            for char in chars {
                switch char.uuid {
                case UUIDs.commandChar:
                    self.commandCharacteristic = char
                    self.enableWiFiAP()
                case UUIDs.commandRespChar:
                    peripheral.setNotifyValue(true, for: char)
                case UUIDs.wifiSSIDChar:
                    self.ssidCharacteristic = char
                    peripheral.readValue(for: char)
                case UUIDs.wifiPasswordChar:
                    self.passwordCharacteristic = char
                    peripheral.readValue(for: char)
                default:
                    break
                }
            }
            let name = peripheral.name ?? "GoPro"
            self.state = .ready(name: name)
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard let data = characteristic.value else { return }
        let uuid = characteristic.uuid
        Task { @MainActor in
            if uuid == UUIDs.wifiSSIDChar,
               let ssid = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .controlCharacters) {
                self.wifiSSID = ssid
            } else if uuid == UUIDs.wifiPasswordChar,
                      let pass = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .controlCharacters) {
                self.wifiPassword = pass
            }
        }
    }
}
