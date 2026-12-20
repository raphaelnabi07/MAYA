import Foundation
import MediaPlayer

@MainActor
protocol RemoteCommandManaging: AnyObject {
    var onHardwareTrigger: (@MainActor () -> Void)? { get set }
    func activate(statusSubtitle: String)
    func updateNowPlaying(statusSubtitle: String)
    func deactivate()
}

@MainActor
final class RemoteCommandManager: RemoteCommandManaging {
    var onHardwareTrigger: (@MainActor () -> Void)?

    private var isActive = false
    private var lastTriggerDate: Date = .distantPast
    private let debounceInterval: TimeInterval = 0.45

    private var targets: [(MPRemoteCommand, Any)] = []

    func activate(statusSubtitle: String) {
        if !isActive {
            registerCommands()
            isActive = true
        }
        updateNowPlaying(statusSubtitle: statusSubtitle)
    }

    func updateNowPlaying(statusSubtitle: String) {
        guard isActive else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: "Maya",
            MPMediaItemPropertyArtist: statusSubtitle,
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: 1.0
        ]
    }

    func deactivate() {
        guard isActive else { return }
        for (command, target) in targets {
            command.removeTarget(target)
            command.isEnabled = false
        }
        targets.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        isActive = false
    }

    private func registerCommands() {
        let center = MPRemoteCommandCenter.shared()
        let commands: [MPRemoteCommand] = [
            center.playCommand,
            center.pauseCommand,
            center.togglePlayPauseCommand,
            center.nextTrackCommand,
            center.previousTrackCommand
        ]

        for command in commands {
            command.isEnabled = true
            let token = Self.addCommandTarget(command: command, owner: self)
            targets.append((command, token))
        }
    }

    private nonisolated static func addCommandTarget(
        command: MPRemoteCommand,
        owner: RemoteCommandManager
    ) -> Any {
        command.addTarget { [weak owner] _ in
            Task { @MainActor [weak owner] in
                owner?.handleRemoteEvent()
            }
            return .success
        }
    }

    private func handleRemoteEvent() {
        let now = Date()
        guard now.timeIntervalSince(lastTriggerDate) >= debounceInterval else {
            return
        }
        lastTriggerDate = now
        onHardwareTrigger?()
    }
}
