import Foundation

struct InMemorySearchProvider: SearchProvider {
    enum Response: Equatable, Sendable {
        case page(SearchPage)
        case failure(SearchProviderError)
    }

    struct SearchKey: Hashable, Sendable {
        let query: String
        let cursor: String?
    }

    struct ChannelKey: Hashable, Sendable {
        let channelURL: URL
        let cursor: String?
    }

    let searchResponses: [SearchKey: Response]
    let channelResponses: [ChannelKey: Response]
    let defaultResponse: Response

    init(
        searchResponses: [SearchKey: Response] = [:],
        channelResponses: [ChannelKey: Response] = [:],
        defaultResponse: Response = .failure(.noResults)
    ) {
        self.searchResponses = searchResponses
        self.channelResponses = channelResponses
        self.defaultResponse = defaultResponse
    }

    func search(_ request: SearchRequest) async throws -> SearchPage {
        if Task.isCancelled {
            throw SearchProviderError.cancelled
        }

        let query = try normalizedQuery(request.query)
        let cursor = try normalizedCursor(request.cursor)
        try validatePageSize(request.pageSize)

        let key = SearchKey(query: query, cursor: cursor)
        return try output(for: searchResponses[key] ?? defaultResponse)
    }

    func channelItems(_ request: ChannelItemsRequest) async throws -> SearchPage {
        if Task.isCancelled {
            throw SearchProviderError.cancelled
        }

        do {
            try PublicLinkValidator.validate(request.channelURL)
        } catch {
            throw SearchProviderError.invalidRequest
        }

        let cursor = try normalizedCursor(request.cursor)
        try validatePageSize(request.pageSize)

        let key = ChannelKey(channelURL: request.channelURL, cursor: cursor)
        return try output(for: channelResponses[key] ?? defaultResponse)
    }

    private func normalizedQuery(_ query: String) throws -> String {
        let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, normalized.count <= 100 else {
            throw SearchProviderError.invalidRequest
        }
        return normalized
    }

    private func normalizedCursor(_ cursor: String?) throws -> String? {
        guard let cursor = cursor else {
            return nil
        }
        let normalized = cursor.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            throw SearchProviderError.invalidRequest
        }
        return normalized
    }

    private func validatePageSize(_ pageSize: Int) throws {
        guard (1...50).contains(pageSize) else {
            throw SearchProviderError.invalidRequest
        }
    }

    private func output(for response: Response) throws -> SearchPage {
        switch response {
        case .page(let page):
            return page
        case .failure(let error):
            throw error
        }
    }
}
