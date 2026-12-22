import SwiftUI
import CoreBluetooth

@main
struct Fit3PulseApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

final class HeartRateManager: NSObject, ObservableObject {
    @Published var bpm: Int?
    @Published var status = "Desconectado"
    @Published var isConnected = false
    @Published var hasContact = false

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var heartRateCharacteristic: CBCharacteristic?
    private let heartRateService = CBUUID(string: "180D")
    private let heartRateMeasurement = CBUUID(string: "2A37")

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func connect() {
        guard central.state == .poweredOn else {
            status = "Ative o Bluetooth"
            return
        }
        bpm = nil
        hasContact = false
        status = "Procurando Galaxy Fit3…"
        central.scanForPeripherals(withServices: [heartRateService],
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    func disconnect() {
        central.stopScan()
        if let peripheral {
            central.cancelPeripheralConnection(peripheral)
        }
        self.peripheral = nil
        heartRateCharacteristic = nil
        isConnected = false
        hasContact = false
        bpm = nil
        status = "Desconectado"
    }

    private func decodeHeartRate(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { return }
        let flags = bytes[0]
        let is16Bit = (flags & 0x01) != 0
        let value: Int
        if is16Bit {
            guard bytes.count >= 3 else { return }
            value = Int(bytes[1]) | (Int(bytes[2]) << 8)
        } else {
            value = Int(bytes[1])
        }
        bpm = value
        hasContact = (flags & 0x06) == 0x06 || (flags & 0x02) != 0
        status = hasContact ? "Conectado · leitura recebida" : "Conectado · sem contato confirmado"
    }
}

extension HeartRateManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            status = "Bluetooth pronto"
        case .poweredOff:
            status = "Bluetooth desligado"
            isConnected = false
        case .unauthorized:
            status = "Permissão de Bluetooth negada"
        case .unsupported:
            status = "Bluetooth LE indisponível"
        default:
            status = "Bluetooth não disponível"
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? ""
        guard name.localizedCaseInsensitiveContains("Fit3") ||
              name.localizedCaseInsensitiveContains("Galaxy") else { return }
        central.stopScan()
        self.peripheral = peripheral
        peripheral.delegate = self
        status = "Conectando à \(name)…"
        central.connect(peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        isConnected = true
        status = "Conectado · buscando sensor"
        peripheral.discoverServices([heartRateService])
    }

    func centralManager(_ central: CBCentralManager,
                        didFailToConnect peripheral: CBPeripheral,
                        error: Error?) {
        isConnected = false
        status = "Falha na conexão"
    }

    func centralManager(_ central: CBCentralManager,
                        didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        isConnected = false
        hasContact = false
        heartRateCharacteristic = nil
        status = "Desconectado"
    }
}

extension HeartRateManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil,
              let service = peripheral.services?.first(where: { $0.uuid == heartRateService }) else {
            status = "Sensor cardíaco não encontrado"
            return
        }
        peripheral.discoverCharacteristics([heartRateMeasurement], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        guard error == nil,
              let characteristic = service.characteristics?.first(where: { $0.uuid == heartRateMeasurement }) else {
            status = "Leitura cardíaca indisponível"
            return
        }
        heartRateCharacteristic = characteristic
        peripheral.setNotifyValue(true, for: characteristic)
        status = "Aguardando batimentos…"
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        if let error {
            status = "Erro no sensor: \(error.localizedDescription)"
        } else if characteristic.isNotifying {
            status = "Sensor ativo · aguardando leitura"
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard error == nil, characteristic.uuid == heartRateMeasurement,
              let data = characteristic.value else { return }
        decodeHeartRate(data)
    }
}

struct ContentView: View {
    @StateObject private var heart = HeartRateManager()

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Text("FIT3 PULSE")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .tracking(3)
                .foregroundStyle(.white.opacity(0.65))

            Spacer().frame(height: 42)

            Text(heart.bpm.map(String.init) ?? "—")
                .font(.system(size: 104, weight: .light, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .contentTransition(.numericText())

            Text("BPM")
                .font(.system(size: 14, weight: .medium))
                .tracking(4)
                .foregroundStyle(.white.opacity(0.6))

            Spacer().frame(height: 36)

            HStack(spacing: 8) {
                Circle()
                    .fill(heart.isConnected ? Color.green : Color.gray)
                    .frame(width: 7, height: 7)
                Text(heart.status)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.75))
            }

            Spacer()

            Button {
                if heart.isConnected {
                    heart.disconnect()
                } else {
                    heart.connect()
                }
            } label: {
                Text(heart.isConnected ? "DESCONECTAR" : "CONECTAR")
                    .font(.system(size: 14, weight: .semibold))
                    .tracking(1.5)
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .background(.white, in: Capsule())
            }
            .padding(.horizontal, 30)

            Text("Mantenha a medição contínua de frequência cardíaca ativada na pulseira.")
                .font(.system(size: 11))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.45))
                .padding(.horizontal, 32)
                .padding(.top, 18)
                .padding(.bottom, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }
}
