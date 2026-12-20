import Foundation

enum AssistantPhase: Equatable, Sendable {
    case idle
    case standby
    case listeningCommand
    case capturingPhoto
    case thinking
    case speaking

    var statusTitle: String {
        switch self {
        case .idle:
            return "Veille désactivée"
        case .standby:
            return "En veille — dites « Maya »"
        case .listeningCommand:
            return "À l'écoute…"
        case .capturingPhoto:
            return "Capture de la photo…"
        case .thinking:
            return "Maya réfléchit…"
        case .speaking:
            return "Maya parle…"
        }
    }

    var isConversationActive: Bool {
        switch self {
        case .listeningCommand, .capturingPhoto, .thinking, .speaking:
            return true
        case .idle, .standby:
            return false
        }
    }

    var isMicrophoneHot: Bool {
        switch self {
        case .standby, .listeningCommand:
            return true
        case .idle, .capturingPhoto, .thinking, .speaking:
            return false
        }
    }
}

struct AudioRouteInfo: Equatable, Sendable {
    let inputName: String
    let outputName: String
    let isBluetooth: Bool

    static let defaultPhone = AudioRouteInfo(
        inputName: "Micro iPhone",
        outputName: "Haut-parleur iPhone",
        isBluetooth: false
    )

    var summary: String {
        if isBluetooth {
            return outputName
        }
        return "iPhone"
    }
}

enum GlassesConnectionState: Equatable, Sendable {
    case sdkNotInstalled
    case unregistered
    case registering
    case registeredDisconnected
    case connected(deviceName: String)

    var badgeText: String {
        switch self {
        case .sdkNotInstalled:
            return "Lunettes : Audio BT (SDK caméra non inclus)"
        case .unregistered:
            return "Lunettes : Non associées"
        case .registering:
            return "Lunettes : Association…"
        case .registeredDisconnected:
            return "Lunettes : Associées (hors ligne)"
        case .connected(let name):
            return "Lunettes : \(name)"
        }
    }

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}
