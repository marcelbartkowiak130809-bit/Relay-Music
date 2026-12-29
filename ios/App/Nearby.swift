import CoreBluetooth
import ActivityKit
import SwiftUI

// The BLE service is a change signal, never an address or pairing credential.
@MainActor
final class Nearby: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published private(set) var status = "Off"
    @Published private(set) var enabled = false
    private var central: CBCentralManager?
    private var peer: CBPeripheral?
    private var service: CBUUID?
    private let change = CBUUID(string: "47db8e89-464b-433a-9b53-e769a871584e")
    private var pending: Task<Void, Never>?
    private var lastFetch = Date.distantPast
    private var session = ""

    func configure(_ code: String, id: String, live: Bool) {
        let next = code.count == 6 && code.utf8.allSatisfy { (48...57).contains($0) }
            ? CBUUID(string: "7d53668d-5e12-49e3-ada9-3c36fe" + code) : nil
        guard live, let next else {
            stop()
            status = code.isEmpty ? "Off" : "Tap Go Live to connect"
            return
        }
        if service == next && session == id && enabled { return }
        stop()
        session = id
        enabled = true
        service = next
        status = "Starting Bluetooth…"
        if central == nil { central = CBCentralManager(delegate: self, queue: .main) }
        else { scan() }
    }

    func stop() {
        enabled = false
        pending?.cancel()
        pending = nil
        session = ""
        service = nil
        if central?.state == .poweredOn {
            central?.stopScan()
            if let peer { central?.cancelPeripheralConnection(peer) }
        }
        peer = nil
        status = "Off"
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state != .poweredOn { peer = nil }
        scan()
    }
    private func scan() {
        guard enabled, let central, let service, peer == nil else { return }
        switch central.state {
        case .poweredOn:
            status = "Looking for Relay Nearby…"
            central.scanForPeripherals(withServices: [service])
        case .unauthorized: status = "Allow Bluetooth in Settings"
        case .unsupported: status = "Bluetooth LE unavailable"
        default: status = "Waiting for Bluetooth"
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String:Any], rssi RSSI: NSNumber) {
        guard enabled, peer == nil else { return }
        central.stopScan()
        peer = peripheral
        peripheral.delegate = self
        status = "Connecting…"
        central.connect(peripheral)
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peer === peripheral, let service else { return }
        peripheral.discoverServices([service])
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peer === peripheral else { return }
        peer = nil
        scan()
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peer === peripheral else { return }
        peer = nil
        scan()
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peer === peripheral else { return }
        guard let found = peripheral.services?.first(where: { $0.uuid == service }) else {
            central?.cancelPeripheralConnection(peripheral)
            return
        }
        peripheral.discoverCharacteristics([change], for: found)
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peer === peripheral else { return }
        guard let c = service.characteristics?.first(where: { $0.uuid == change }) else {
            central?.cancelPeripheralConnection(peripheral)
            return
        }
        peripheral.setNotifyValue(true, for: c)
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peer === peripheral else { return }
        if !characteristic.isNotifying { status = "Subscription failed · reconnect"; return }
        status = "Connected"
        fetch()
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peer === peripheral, characteristic.uuid == change, error == nil,
              characteristic.value?.count == 1 else { return }
        fetch()
    }
    private func fetch() {
        guard enabled else { return }
        let id = session
        pending?.cancel()
        let delay = max(0.25, 1.5 - Date().timeIntervalSince(lastFetch))
        pending = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
                guard let self, self.session == id, let relay = Relay.load(), relay.id == id else { return }
                let items = Activity<Listening>.activities.filter { $0.attributes.id == id }
                guard !items.isEmpty else { self.stop(); return }
                self.lastFetch = Date()
                let state = try await relay.state()
                try Task.checkCancellation()
                guard self.session == id else { return }
                for item in items {
                    if state.connected {
                        await item.update(Listening.content(state))
                    } else { await item.end(nil, dismissalPolicy: .immediate) }
                }
                if !state.connected { self.stop(); return }
                self.status = "Synced " + Date().formatted(date: .omitted, time: .standard)
            } catch {
                if !Task.isCancelled { self?.status = "Check connection to PC" }
            }
        }
    }
}
