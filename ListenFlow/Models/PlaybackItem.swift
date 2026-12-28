import Foundation

struct PlaybackItem: Identifiable, Codable, Equatable, Sendable {
    enum SourceKind: String, Codable, Sendable {
        case video
        case channel
    }

    let id: UUID
    let sourceID: String
    let sourceKind: SourceKind
    let sourceURL: URL
    let title: String
    let author: String?
    let artworkURL: URL?
    let duration: TimeInterval?

    init(
        id: UUID = UUID(),
        sourceID: String,
        sourceKind: SourceKind,
        sourceURL: URL,
        title: String,
        author: String? = nil,
        artworkURL: URL? = nil,
        duration: TimeInterval? = nil
    ) {
        self.id = id
        self.sourceID = sourceID
        self.sourceKind = sourceKind
        self.sourceURL = sourceURL
        self.title = title
        self.author = author
        self.artworkURL = artworkURL
        self.duration = duration
    }
}
