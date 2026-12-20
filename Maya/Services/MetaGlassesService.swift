import Foundation

#if canImport(MWDATCore)
import MWDATCore
#endif
#if canImport(MWDATCamera)
import MWDATCamera
#endif

enum MetaGlassesError: LocalizedError {
    case sdkNotInstalled
    case notRegistered
    case captureUnavailable

    var errorDescription: String? {
        switch self {
        case .sdkNotInstalled:
            return "Cette version de Maya a été compilée sans le SDK caméra Meta. Utilise la caméra arrière de l'iPhone ou compile avec project-glasses.yml."
        case .notRegistered:
            return "Les lunettes Ray-Ban Meta ne sont pas encore associées dans Maya. Associe-les depuis les Réglages."
        case .captureUnavailable:
            return "Impossible de capturer une photo depuis les lunettes Ray-Ban Meta."
        }
    }
}

@MainActor
protocol MetaGlassesProviding: AnyObject {
    var connectionState: GlassesConnectionState { get }
    var isSDKAvailable: Bool { get }
    var onStateChanged: (@MainActor (GlassesConnectionState) -> Void)? { get set }

    func configureIfAvailable()
    func handleOpenURL(_ url: URL) async
    func startRegistration() async throws
    func capturePhotoJPEG() async throws -> Data
}

@MainActor
final class MetaGlassesService: MetaGlassesProviding {
    private(set) var connectionState: GlassesConnectionState
    var onStateChanged: (@MainActor (GlassesConnectionState) -> Void)?

    #if canImport(MWDATCore)
    let isSDKAvailable: Bool = true
    private var registrationObserverTask: Task<Void, Never>?
    #else
    let isSDKAvailable: Bool = false
    #endif

    init() {
        #if canImport(MWDATCore)
        self.connectionState = .unregistered
        #else
        self.connectionState = .sdkNotInstalled
        #endif
    }

    func configureIfAvailable() {
        #if canImport(MWDATCore)
        do {
            try Wearables.configure()
            observeRegistrationState()
        } catch {
            updateState(.unregistered)
        }
        #else
        updateState(.sdkNotInstalled)
        #endif
    }

    func handleOpenURL(_ url: URL) async {
        #if canImport(MWDATCore)
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.queryItems?.contains(where: { $0.name == "metaWearablesAction" }) == true else {
            return
        }
        _ = try? await Wearables.shared.handleUrl(url)
        #endif
    }

    func startRegistration() async throws {
        #if canImport(MWDATCore)
        updateState(.registering)
        try await Wearables.shared.startRegistration()
        #else
        throw MetaGlassesError.sdkNotInstalled
        #endif
    }

    func capturePhotoJPEG() async throws -> Data {
        #if canImport(MWDATCore) && canImport(MWDATCamera)
        let wearables = Wearables.shared
        guard wearables.registrationState == .registered else {
            throw MetaGlassesError.notRegistered
        }

        let selector = AutoDeviceSelector(wearables: wearables)
        let streamSession = StreamSession(
            streamSessionConfig: StreamSessionConfig(
                videoCodec: .raw,
                resolution: .medium,
                frameRate: 15
            ),
            deviceSelector: selector
        )

        let rawJPEG: Data = try await withCheckedThrowingContinuation { continuation in
            let box = OneShotPhotoContinuation(continuation: continuation)
            let token = streamSession.photoDataPublisher.listen { photoData in
                box.resume(returning: photoData.data)
            }

            Task {
                await streamSession.start()
                try? await Task.sleep(nanoseconds: 800_000_000)
                let triggered = streamSession.capturePhoto(format: .jpeg)
                if !triggered {
                    box.resume(throwing: MetaGlassesError.captureUnavailable)
                }
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                _ = token
                box.resume(throwing: MetaGlassesError.captureUnavailable)
            }
        }

        await streamSession.stop()

        guard let resized = ImageResizer.resizeDataToJPEG(rawJPEG) else {
            throw MetaGlassesError.captureUnavailable
        }
        return resized
        #else
        throw MetaGlassesError.sdkNotInstalled
        #endif
    }

    #if canImport(MWDATCore)
    private func observeRegistrationState() {
        registrationObserverTask?.cancel()
        registrationObserverTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for await regState in Wearables.shared.registrationStateStream() {
                switch regState {
                case .registered:
                    self.updateState(.connected(deviceName: "Ray-Ban Meta"))
                case .registering:
                    self.updateState(.registering)
                default:
                    self.updateState(.unregistered)
                }
            }
        }
    }
    #endif

    private func updateState(_ newState: GlassesConnectionState) {
        connectionState = newState
        onStateChanged?(newState)
    }
}

#if canImport(MWDATCore) && canImport(MWDATCamera)
private final class OneShotPhotoContinuation: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Data, Error>?

    init(continuation: CheckedContinuation<Data, Error>) {
        self.continuation = continuation
    }

    func resume(returning data: Data) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(returning: data)
    }

    func resume(throwing error: Error) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(throwing: error)
    }
}
#endif
