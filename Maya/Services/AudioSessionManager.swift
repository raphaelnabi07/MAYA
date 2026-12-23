import AVFoundation
import Foundation

@MainActor
protocol AudioSessionManaging: AnyObject {
    var currentRoute: AudioRouteInfo { get }
    var onRouteChanged: (@MainActor (AudioRouteInfo) -> Void)? { get set }
    var onInterruptionEnded: (@MainActor () -> Void)? { get set }

    func configureAndActivate() throws
    func startSilentKeepAlive()
    func stopSilentKeepAlive()
    func deactivate()
    func refreshRoute() -> AudioRouteInfo
}

@MainActor
final class AudioSessionManager: AudioSessionManaging {
    private let session = AVAudioSession.sharedInstance()
    private var silentPlayer: AVAudioPlayer?
    private var routeObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?

    private(set) var currentRoute: AudioRouteInfo = .defaultPhone
    var onRouteChanged: (@MainActor (AudioRouteInfo) -> Void)?
    var onInterruptionEnded: (@MainActor () -> Void)?

    init() {
        installObservers()
        currentRoute = Self.readRoute(from: session)
    }

    deinit {
        if let routeObserver {
            NotificationCenter.default.removeObserver(routeObserver)
        }
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
    }

    func configureAndActivate() throws {
        // .voiceChat enables hardware Acoustic Echo Cancellation (AEC) so "stop"
        // is reliably heard while Maya is speaking on iPhone speaker, AirPods or Ray-Ban Meta.
        try session.setCategory(
            .playAndRecord,
            mode: .voiceChat,
            options: [.allowBluetooth, .allowBluetoothA2DP, .defaultToSpeaker]
        )
        try session.setActive(true, options: [])
        currentRoute = Self.readRoute(from: session)
        onRouteChanged?(currentRoute)
    }

    func startSilentKeepAlive() {
        if let player = silentPlayer, player.isPlaying {
            return
        }

        do {
            let wavData = Self.makeSilentWAVData(durationSeconds: 1.0, sampleRate: 8000)
            let player = try AVAudioPlayer(data: wavData)
            player.numberOfLoops = -1
            player.volume = 0.01
            player.prepareToPlay()
            player.play()
            silentPlayer = player
        } catch {
            // Keep-alive is best-effort; foreground operation remains unaffected.
        }
    }

    func stopSilentKeepAlive() {
        silentPlayer?.stop()
        silentPlayer = nil
    }

    func deactivate() {
        stopSilentKeepAlive()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    @discardableResult
    func refreshRoute() -> AudioRouteInfo {
        let info = Self.readRoute(from: session)
        currentRoute = info
        return info
    }

    private func installObservers() {
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let updated = self.refreshRoute()
                self.onRouteChanged?(updated)
            }
        }

        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            let typeRaw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optionsRaw = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor [weak self] in
                guard let self, let typeRaw,
                      let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else {
                    return
                }
                if type == .ended {
                    let _ = AVAudioSession.InterruptionOptions(rawValue: optionsRaw ?? 0)
                    try? self.configureAndActivate()
                    self.onInterruptionEnded?()
                }
            }
        }
    }

    private static func readRoute(from session: AVAudioSession) -> AudioRouteInfo {
        let bluetoothPorts: Set<AVAudioSession.Port> = [
            .bluetoothHFP,
            .bluetoothA2DP,
            .bluetoothLE
        ]

        let input = session.currentRoute.inputs.first
        let output = session.currentRoute.outputs.first

        let isBT = (input.map { bluetoothPorts.contains($0.portType) } ?? false)
            || (output.map { bluetoothPorts.contains($0.portType) } ?? false)

        return AudioRouteInfo(
            inputName: input?.portName ?? "Micro iPhone",
            outputName: output?.portName ?? "Haut-parleur iPhone",
            isBluetooth: isBT
        )
    }

    /// Generates an in-memory 16-bit mono PCM silent WAV buffer for background keep-alive.
    static func makeSilentWAVData(durationSeconds: Double, sampleRate: Int) -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let numSamples = max(1, Int(durationSeconds * Double(sampleRate)))
        let subchunk2Size = UInt32(numSamples * Int(numChannels) * Int(bitsPerSample / 8))
        let chunkSize = 36 + subchunk2Size
        let byteRate = UInt32(sampleRate) * UInt32(numChannels) * UInt32(bitsPerSample / 8)
        let blockAlign = numChannels * (bitsPerSample / 8)

        var data = Data()
        data.append(contentsOf: "RIFF".utf8)
        data.append(littleEndian: chunkSize)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        data.append(littleEndian: UInt32(16))
        data.append(littleEndian: UInt16(1)) // PCM
        data.append(littleEndian: numChannels)
        data.append(littleEndian: UInt32(sampleRate))
        data.append(littleEndian: byteRate)
        data.append(littleEndian: blockAlign)
        data.append(littleEndian: bitsPerSample)
        data.append(contentsOf: "data".utf8)
        data.append(littleEndian: subchunk2Size)
        data.append(Data(count: Int(subchunk2Size)))
        return data
    }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(littleEndian value: T) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { bytes in
            append(contentsOf: bytes)
        }
    }
}
