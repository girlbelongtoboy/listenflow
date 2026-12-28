import Foundation

struct PlaybackProgress: Equatable, Sendable {
    let itemID: UUID
    let title: String
    let position: TimeInterval
    let duration: TimeInterval?
    let updatedAt: Date

    init(
        itemID: UUID,
        title: String,
        position: TimeInterval,
        duration: TimeInterval?,
        updatedAt: Date
    ) {
        self.itemID = itemID
        self.title = title
        self.position = position
        self.duration = duration
        self.updatedAt = updatedAt
    }
}
