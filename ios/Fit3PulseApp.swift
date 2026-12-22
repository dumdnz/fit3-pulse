import SwiftUI
import CoreBluetooth
import Combine
import Fit3Kit

@main
struct Fit3PulseApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

private enum Fit3UUID {
    static let sapService = CBUUID(string: "00001A1A-0000-1000-8000-00805F9B34FB")
    static let sapNotify = CBUUID(string: "797AE4E9-2E58-4FE8-B48D-B5C79599FB9B")
    static let sapWrite = CBUUID(string: "63E30BAD-4206-4596-839F-E47CBF7A4B5D")
    static let heartService = CBUUID(string: "180D")
    static let heartMeasurement = CBUUID(string: "2A37")
}

@MainActor
final class Fit3PulseManager: NSObject, ObservableObject {
    @Published private(set) var bpm: Int?
    @Published private(set) var status = "Desconectado"
    @Published private(set) var isConnected = false
    @Published private(set) var isConnecting = false
    @Published private(set) var isReady = false
    @Published private(set) var bandName = "Galaxy Fit3"

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var sapNotify: CBCharacteristic?
    private var sapWrite: CBCharacteristic?
    private var heartMeasurement: CBCharacteristic?
    private var writeType: CBCharacteristicWriteType = .withResponse
    private var writeQueue: [Data] = []
    private var writeBusy = false
    private var generation = 0
    private var transportMtu = 0
    private var sapReady = false
    private var userDisconnected = false
    private let reassembler = SapReassembler()
    private var setupStage = 0
    private var lastHeartRateAt: Date?

    private let defaults = UserDefaults.standard
    private var savedPeripheralID: UUID? {
        get { defaults.string(forKey: "fit3pulse.peripheral").flatMap(UUID.init(uuidString:)) }
        set { defaults.set(newValue?.uuidString, forKey: "fit3pulse.peripheral") }
    }

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main, options: [
            CBCentralManagerOptionRestoreIdentifierKey: "br.com.dumdnz.fit3pulse.central",
            CBCentralManagerOptionShowPowerAlertKey: true
        ])
    }

    func connect() {
        userDisconnected = false
        bpm = nil
        guard central.state == .poweredOn else {
            if central.state == .unknown || central.state == .resetting {
                isConnecting = true
                status = "Aguardando Bluetooth do iPhone…"
            } else {
                status = "Ative o Bluetooth do iPhone"
            }
            return
        }
        if let id = savedPeripheralID,
           let known = central.retrievePeripherals(withIdentifiers: [id]).first {
            status = "Reconectando à pulseira…"
            connect(to: known)
            return
        }
        let connected = central.retrieveConnectedPeripherals(withServices: [Fit3UUID.sapService])
        if let known = connected.first {
            connect(to: known)
            return
        }
        status = "Procurando Galaxy Fit3…"
        isConnecting = true
        central.scanForPeripherals(withServices: nil, options: [
            CBCentralManagerScanOptionAllowDuplicatesKey: false
        ])
    }

    func disconnect() {
        userDisconnected = true
        central.stopScan()
        if let peripheral, peripheral.state != .disconnected {
            central.cancelPeripheralConnection(peripheral)
        }
        resetSession()
        self.peripheral = nil
        savedPeripheralID = nil
        isConnected = false
        isConnecting = false
        isReady = false
        bpm = nil
        status = "Desconectado"
    }

    private func connect(to candidate: CBPeripheral) {
        central.stopScan()
        peripheral = candidate
        candidate.delegate = self
        bandName = candidate.name ?? "Galaxy Fit3"
        savedPeripheralID = candidate.identifier
        isConnecting = true
        status = "Conectando à \(bandName)…"
        if candidate.state == .connected {
            isConnected = true
            candidate.discoverServices(nil)
        } else {
            central.connect(candidate, options: nil)
        }
    }

    private func resetSession() {
        generation += 1
        reassembler.reset()
        transportMtu = 0
        sapReady = false
        isReady = false
        setupStage = 0
        writeQueue.removeAll()
        writeBusy = false
        sapNotify = nil
        sapWrite = nil
        heartMeasurement = nil
    }

    private func schedule(_ delay: TimeInterval, work: @escaping (Fit3PulseManager) -> Void) {
        let token = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.generation == token else { return }
            work(self)
        }
    }

    private func handleIncoming(_ bytes: [UInt8]) {
        if SapCodec.isCapabilityRequest(bytes) {
            do {
                let mtu = SapCodec.negotiatedTransportMtu(bytes)
                let reply = try SapCodec.capabilityResponse(bytes)
                guard (15...500).contains(mtu),
                      let peripheral,
                      let sapWrite,
                      peripheral.maximumWriteValueLength(for: writeType) >= reply.count else {
                    status = "Negociação Bluetooth incompatível"
                    return
                }
                transportMtu = mtu
                sapReady = true
                status = "Estabelecendo sessão Samsung…"
                writeRaw(Data(reply))
                schedule(0.25) { $0.startSetup() }
            } catch {
                status = "Falha no handshake Samsung"
            }
            return
        }

        guard let fragment = try? SapCodec.decodeFrame(bytes),
              let (service, message) = reassembler.push(fragment) else { return }

        guard service == SapService.oobe,
              let response = OobeCodec.responseId(message) else { return }

        switch (setupStage, response) {
        case (1, 1):
            setupStage = 2
            send(service: SapService.oobe, OobeCodec.deviceStatusRequest)
            setupTimeout(expected: 2)
        case (2, 2):
            setupStage = 3
            let locale = BandLanguages.localeId(forLanguageTag: Locale.preferredLanguages.first ?? "pt-BR")
            send(service: SapService.oobe, OobeCodec.initSettingsRequest(
                date: Date(), timeZone: .current, localeId: locale, hour24: true
            ))
            setupTimeout(expected: 3)
        case (3, 3):
            setupStage = 4
            send(service: SapService.oobe, OobeCodec.userAgreementRequest)
            setupTimeout(expected: 4)
        case (4, 4):
            finishSetup()
        default:
            break
        }
    }

    private func startSetup() {
        guard sapReady else { return }
        setupStage = 1
        status = "Configurando a pulseira…"
        send(service: SapService.oobe, SapCodec.watchInfoRequest)
        setupTimeout(expected: 1)
    }

    private func setupTimeout(expected: Int) {
        schedule(15) { manager in
            guard manager.setupStage == expected else { return }
            manager.status = "A pulseira não respondeu à configuração. Tente novamente."
            manager.isConnecting = false
        }
    }

    private func finishSetup() {
        setupStage = 5
        isReady = true
        isConnecting = false
        status = "Sessão Samsung ativa · procurando sensor"
        let locale = BandLanguages.localeId(forLanguageTag: Locale.preferredLanguages.first ?? "pt-BR")
        send(service: SapService.settings, SettingsCodec.languagePacket(localeId: locale))
        schedule(0.35) { manager in
            manager.peripheral?.discoverServices([Fit3UUID.heartService])
        }
    }

    private func send(service: Int, _ message: [UInt8]) {
        guard sapReady, let peripheral else { return }
        do {
            let frames = try SapCodec.encodeMessage(
                service: service,
                message: message,
                transportMtu: transportMtu,
                maxFrame: peripheral.maximumWriteValueLength(for: writeType)
            )
            writeQueue.append(contentsOf: frames.map { Data($0) })
            pumpWrites()
        } catch {
            status = "Falha ao enviar comando à pulseira"
        }
    }

    private func writeRaw(_ data: Data) {
        writeQueue.append(data)
        pumpWrites()
    }

    private func pumpWrites() {
        guard !writeBusy, !writeQueue.isEmpty,
              let peripheral, let sapWrite,
              peripheral.state == .connected else { return }

        if writeType == .withoutResponse && !peripheral.canSendWriteWithoutResponse { return }

        let next = writeQueue.removeFirst()
        writeBusy = true
        peripheral.writeValue(next, for: sapWrite, type: writeType)

        if writeType == .withoutResponse {
            schedule(0.08) { manager in
                manager.writeBusy = false
                manager.pumpWrites()
            }
        }
    }

    private func subscribeToHeartRateIfAvailable() {
        guard isReady, let peripheral else { return }
        guard let characteristic = heartMeasurement else {
            status = "Sessão ativa · sensor cardíaco não encontrado"
            return
        }
        if !characteristic.isNotifying {
            peripheral.setNotifyValue(true, for: characteristic)
        } else {
            status = "Sensor cardíaco ativo · aguardando BPM"
        }
    }

    private func decodeHeartRate(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { return }
        let flags = bytes[0]
        let value: Int
        if flags & 0x01 != 0 {
            guard bytes.count >= 3 else { return }
            value = Int(bytes[1]) | (Int(bytes[2]) << 8)
        } else {
            value = Int(bytes[1])
        }
        guard (25...240).contains(value) else { return }
        bpm = value
        lastHeartRateAt = Date()
        status = "Recebendo frequência cardíaca"
    }
}

extension Fit3PulseManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if isConnecting { connect() }
            else if isConnected { status = "Bluetooth pronto" }
            else { status = "Bluetooth pronto" }
        case .poweredOff:
            resetSession()
            isConnected = false
            isConnecting = false
            status = "Bluetooth desligado"
        case .unauthorized:
            status = "Permissão de Bluetooth negada"
        case .unsupported:
            status = "Bluetooth LE indisponível"
        default:
            status = "Bluetooth não disponível"
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover candidate: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        let advertised = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let name = candidate.name ?? advertised ?? ""
        let normalized = name.lowercased()
        guard normalized.contains("fit3") ||
              normalized.contains("galaxy fit") ||
              normalized.contains("r390") else { return }
        bandName = name
        connect(to: candidate)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        resetSession()
        isConnected = true
        isConnecting = true
        status = "Conectado · abrindo protocolo Samsung"
        peripheral.delegate = self
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager,
                        didFailToConnect peripheral: CBPeripheral,
                        error: Error?) {
        resetSession()
        isConnected = false
        isConnecting = false
        status = "Falha ao conectar. Verifique se a pulseira está próxima."
    }

    func centralManager(_ central: CBCentralManager,
                        didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        resetSession()
        isConnected = false
        isConnecting = false
        guard !userDisconnected else {
            status = "Desconectado"
            return
        }
        isConnecting = true
        status = "Conexão perdida · tentando reconectar…"
        schedule(2) { manager in
            guard let peripheral = manager.peripheral else { return }
            manager.connect(to: peripheral)
        }
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard let restored = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral],
              let candidate = restored.first else { return }
        peripheral = candidate
        candidate.delegate = self
        isConnecting = true
        status = "Restaurando conexão…"
    }
}

extension Fit3PulseManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil else {
            status = "Falha ao localizar serviços Bluetooth"
            return
        }
        let services = peripheral.services ?? []
        if let sap = services.first(where: { $0.uuid == Fit3UUID.sapService }) {
            peripheral.discoverCharacteristics([Fit3UUID.sapNotify, Fit3UUID.sapWrite], for: sap)
        }
        if let heart = services.first(where: { $0.uuid == Fit3UUID.heartService }) {
            peripheral.discoverCharacteristics([Fit3UUID.heartMeasurement], for: heart)
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        guard error == nil else {
            status = "Falha ao localizar características Bluetooth"
            return
        }
        for characteristic in service.characteristics ?? [] {
            if characteristic.uuid == Fit3UUID.sapNotify {
                sapNotify = characteristic
                peripheral.setNotifyValue(true, for: characteristic)
            } else if characteristic.uuid == Fit3UUID.sapWrite {
                sapWrite = characteristic
                writeType = characteristic.properties.contains(.write) ? .withResponse : .withoutResponse
            } else if characteristic.uuid == Fit3UUID.heartMeasurement {
                heartMeasurement = characteristic
                subscribeToHeartRateIfAvailable()
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        if let error {
            status = "Bluetooth solicitou pareamento: \(error.localizedDescription)"
            return
        }
        if characteristic.uuid == Fit3UUID.sapNotify && characteristic.isNotifying {
            status = "Canal Samsung ativo · aguardando handshake"
            schedule(15) { manager in
                guard !manager.sapReady else { return }
                manager.status = "Handshake não recebido. Refaça o pareamento da pulseira."
                manager.isConnecting = false
            }
        } else if characteristic.uuid == Fit3UUID.heartMeasurement && characteristic.isNotifying {
            status = "Sensor cardíaco ativo · aguardando BPM"
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard error == nil, let value = characteristic.value else { return }
        if characteristic.uuid == Fit3UUID.sapNotify {
            handleIncoming([UInt8](value))
        } else if characteristic.uuid == Fit3UUID.heartMeasurement {
            decodeHeartRate(value)
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didWriteValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        if let error {
            status = "Falha na comunicação com a pulseira: \(error.localizedDescription)"
            writeBusy = false
            return
        }
        writeBusy = false
        pumpWrites()
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        pumpWrites()
    }
}

struct ContentView: View {
    @StateObject private var band = Fit3PulseManager()

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Text("FIT3 PULSE")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .tracking(3)
                .foregroundStyle(.white.opacity(0.65))

            Spacer().frame(height: 42)

            Text(band.bpm.map(String.init) ?? "—")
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
                    .fill(band.isReady ? Color.green : Color.gray)
                    .frame(width: 7, height: 7)
                Text(band.status)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 24)

            Spacer()

            Button {
                if band.isConnected || band.isConnecting {
                    band.disconnect()
                } else {
                    band.connect()
                }
            } label: {
                Text((band.isConnected || band.isConnecting) ? "DESCONECTAR" : "CONECTAR")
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
