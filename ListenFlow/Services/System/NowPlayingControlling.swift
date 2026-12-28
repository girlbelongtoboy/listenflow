import Foundation

@MainActor
protocol NowPlayingControlling: AnyObject {
    func update(_ state: NowPlayingState)
    func clear()
}
