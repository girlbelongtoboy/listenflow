import Foundation
import SwiftData

@Model
final class QueueEntryRecord {
    @Attribute(.unique) var id: UUID
    var position: Int
    var sourceID: String
    var sourceKindRaw: String
    var sourceURLString: String
    var title: String
    var author: String?
    var artworkURLString: String?
    var duration: TimeInterval?

    init(
        id: UUID,
        position: Int,
        sourceID: String,
        sourceKindRaw: String,
        sourceURLString: String,
        title: String,
        author: String?,
        artworkURLString: String?,
        duration: TimeInterval?
    ) {
        self.id = id
        self.position = position
        self.sourceID = sourceID
        self.sourceKindRaw = sourceKindRaw
        self.sourceURLString = sourceURLString
        self.title = title
        self.author = author
        self.artworkURLString = artworkURLString
        self.duration = duration
    }
}

extension QueueEntryRecord {
    convenience init(item: PlaybackItem, position: Int) {
        self.init(
            id: item.id,
            position: position,
            sourceID: item.sourceID,
            sourceKindRaw: item.sourceKind.rawValue,
            sourceURLString: item.sourceURL.absoluteString,
            title: item.title,
            author: item.author,
            artworkURLString: item.artworkURL?.absoluteString,
            duration: item.duration
        )
    }

    func toPlaybackItem() -> PlaybackItem? {
        guard
            let sourceKind = PlaybackItem.SourceKind(rawValue: sourceKindRaw),
            let sourceURL = URL(string: sourceURLString),
            !sourceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return nil
        }

        let normalizedDuration: TimeInterval?
        if let duration = duration, duration.isFinite, duration > 0 {
            normalizedDuration = duration
        } else {
            normalizedDuration = nil
        }

        return PlaybackItem(
            id: id,
            sourceID: sourceID,
            sourceKind: sourceKind,
            sourceURL: sourceURL,
            title: title,
            author: author,
            artworkURL: artworkURLString.flatMap { URL(string: $0) },
            duration: normalizedDuration
        )
    }
}

@Model
final class PlaybackStateRecord {
    @Attribute(.unique) var key: String
    var currentItemID: UUID?
    var updatedAt: Date

    static var singletonKey: String { "playback_state" }

    init(key: String, currentItemID: UUID?, updatedAt: Date) {
        self.key = key
        self.currentItemID = currentItemID
        self.updatedAt = updatedAt
    }
}

@Model
final class PlaybackProgressRecord {
    @Attribute(.unique) var itemID: UUID
    var title: String
    var position: TimeInterval
    var duration: TimeInterval?
    var updatedAt: Date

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

extension PlaybackProgressRecord {
    convenience init(progress: PlaybackProgress) {
        self.init(
            itemID: progress.itemID,
            title: progress.title,
            position: progress.position,
            duration: progress.duration,
            updatedAt: progress.updatedAt
        )
    }

    func apply(_ progress: PlaybackProgress) {
        title = progress.title
        position = progress.position
        duration = progress.duration
        updatedAt = progress.updatedAt
    }

    func toPlaybackProgress() -> PlaybackProgress? {
        guard position.isFinite, position >= 0 else { return nil }
        let normalizedDuration: TimeInterval?
        if let duration = duration, duration.isFinite, duration > 0 {
            normalizedDuration = duration
        } else {
            normalizedDuration = nil
        }
        var normalizedPosition = position
        if let normalizedDuration = normalizedDuration {
            normalizedPosition = min(normalizedPosition, normalizedDuration)
        }
        return PlaybackProgress(
            itemID: itemID,
            title: title,
            position: normalizedPosition,
            duration: normalizedDuration,
            updatedAt: updatedAt
        )
    }
}
