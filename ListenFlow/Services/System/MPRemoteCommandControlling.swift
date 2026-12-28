import Foundation
import MediaPlayer

@MainActor
private final class RemoteCommandTargetBag {
    private var registrations: [(command: MPRemoteCommand, token: Any)] = []

    var isEmpty: Bool {
        registrations.isEmpty
    }

    func add(command: MPRemoteCommand, token: Any) {
        registrations.append((command: command, token: token))
    }

    func removeAll() {
        let entries = registrations
        registrations.removeAll()
        for entry in entries {
            entry.command.removeTarget(entry.token)
        }
    }
}

@MainActor
final class MPRemoteCommandControlling: RemoteCommandControlling {
    private let center: MPRemoteCommandCenter
    private let registrations = RemoteCommandTargetBag()
    private var handler: (@MainActor (RemoteCommand) -> Bool)?

    var isRegistered: Bool {
        !registrations.isEmpty
    }

    init(center: MPRemoteCommandCenter) {
        self.center = center
    }

    convenience init() {
        self.init(center: MPRemoteCommandCenter.shared())
    }

    func register(handler: @escaping @MainActor (RemoteCommand) -> Bool) {
        guard !isRegistered else { return }
        self.handler = handler

        let playToken = center.playCommand.addTarget { [weak self] _ in
            self?.dispatch(.play) ?? .commandFailed
        }
        registrations.add(command: center.playCommand, token: playToken)

        let pauseToken = center.pauseCommand.addTarget { [weak self] _ in
            self?.dispatch(.pause) ?? .commandFailed
        }
        registrations.add(command: center.pauseCommand, token: pauseToken)

        let toggleToken = center.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.dispatch(.togglePlayPause) ?? .commandFailed
        }
        registrations.add(command: center.togglePlayPauseCommand, token: toggleToken)

        let seekForwardToken = center.seekForwardCommand.addTarget { [weak self] _ in
            self?.dispatch(.seekForward) ?? .commandFailed
        }
        registrations.add(command: center.seekForwardCommand, token: seekForwardToken)

        let seekBackwardToken = center.seekBackwardCommand.addTarget { [weak self] _ in
            self?.dispatch(.seekBackward) ?? .commandFailed
        }
        registrations.add(command: center.seekBackwardCommand, token: seekBackwardToken)

        let changePositionToken = center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            return self?.dispatch(.changePlaybackPosition(event.positionTime)) ?? .commandFailed
        }
        registrations.add(
            command: center.changePlaybackPositionCommand,
            token: changePositionToken
        )

        applyCapabilities(.none)
    }

    func unregister() {
        guard isRegistered else { return }
        registrations.removeAll()
        handler = nil
        applyCapabilities(.none)
    }

    func updateCapabilities(_ capabilities: RemoteCommandCapabilities) {
        applyCapabilities(capabilities)
    }

    private func applyCapabilities(_ capabilities: RemoteCommandCapabilities) {
        center.playCommand.isEnabled = capabilities.canPlay
        center.pauseCommand.isEnabled = capabilities.canPause
        center.togglePlayPauseCommand.isEnabled = capabilities.canTogglePlayPause
        center.seekForwardCommand.isEnabled = capabilities.canSeekForward
        center.seekBackwardCommand.isEnabled = capabilities.canSeekBackward
        center.changePlaybackPositionCommand.isEnabled = capabilities.canChangePlaybackPosition
    }

    private nonisolated func dispatch(_ command: RemoteCommand) -> MPRemoteCommandHandlerStatus {
        if Thread.isMainThread {
            return MainActor.assumeIsolated {
                handle(command)
            }
        }

        Task { @MainActor [weak self] in
            _ = self?.handle(command)
        }
        return .success
    }

    private func handle(_ command: RemoteCommand) -> MPRemoteCommandHandlerStatus {
        guard let handler else { return .noActionableNowPlayingItem }
        return handler(command) ? .success : .noActionableNowPlayingItem
    }
}
