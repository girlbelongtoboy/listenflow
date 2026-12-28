import Foundation

@MainActor
protocol RemoteCommandControlling: AnyObject {
    var isRegistered: Bool { get }

    func register(handler: @escaping @MainActor (RemoteCommand) -> Bool)
    func unregister()
    func updateCapabilities(_ capabilities: RemoteCommandCapabilities)
}
