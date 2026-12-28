import Foundation

struct SearchRequest: Equatable, Sendable {
    let query: String
    let cursor: String?
    let pageSize: Int

    init(query: String, cursor: String? = nil, pageSize: Int = 20) {
        self.query = query
        self.cursor = cursor
        self.pageSize = pageSize
    }
}

struct ChannelItemsRequest: Equatable, Sendable {
    let channelURL: URL
    let cursor: String?
    let pageSize: Int

    init(channelURL: URL, cursor: String? = nil, pageSize: Int = 20) {
        self.channelURL = channelURL
        self.cursor = cursor
        self.pageSize = pageSize
    }
}

struct SearchPage: Equatable, Sendable {
    let items: [PlaybackItem]
    let nextCursor: String?

    init(items: [PlaybackItem], nextCursor: String? = nil) {
        self.items = items
        self.nextCursor = nextCursor
    }
}
