import Combine
import Foundation

enum SearchFlowState: Equatable {
    case idle
    case loading
    case loaded(SearchPage)
    case empty
    case failed(SearchProviderError)
}

enum ChannelFlowState: Equatable {
    case idle
    case loading(URL)
    case loaded(URL, SearchPage)
    case empty
    case failed(SearchProviderError)
}

struct PlayerPresentation: Identifiable, Equatable, Sendable {
    let id: UUID
    let target: ResolveTarget
    let title: String
    let duration: TimeInterval?
    let stream: ResolvedStream

    init(
        id: UUID = UUID(),
        target: ResolveTarget,
        title: String,
        duration: TimeInterval?,
        stream: ResolvedStream
    ) {
        self.id = id
        self.target = target
        self.title = title
        self.duration = duration
        self.stream = stream
    }
}

enum ResolveFlowState: Equatable {
    case idle
    case loading
    case resolved(PlayerPresentation)
    case failed(StreamResolverError)
}

@MainActor
final class SearchFlowModel: ObservableObject {
    @Published var inputText: String
    @Published private(set) var searchState: SearchFlowState
    @Published private(set) var channelState: ChannelFlowState
    @Published private(set) var resolveState: ResolveFlowState
    @Published private(set) var isLoadingMore: Bool
    @Published private(set) var loadMoreError: SearchProviderError?
    @Published private(set) var statusMessage: String?

    private let searchProvider: any SearchProvider
    private let resolver: any StreamResolver
    private var activeTask: Task<Void, Never>?
    private var activeOperationID: UUID
    private var activeSearchRequest: SearchRequest?
    private var activeChannelRequest: ChannelItemsRequest?

    init(
        searchProvider: any SearchProvider,
        resolver: any StreamResolver,
        initialInput: String = SimulationFixtures.sampleQuery
    ) {
        self.searchProvider = searchProvider
        self.resolver = resolver
        self.inputText = initialInput
        self.searchState = .idle
        self.channelState = .idle
        self.resolveState = .idle
        self.isLoadingMore = false
        self.loadMoreError = nil
        self.statusMessage = nil
        self.activeTask = nil
        self.activeOperationID = UUID()
        self.activeSearchRequest = nil
        self.activeChannelRequest = nil
    }

    func search() {
        cancelActiveTask()

        let query = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            searchState = .failed(.invalidRequest)
            channelState = .idle
            resolveState = .idle
            isLoadingMore = false
            loadMoreError = nil
            statusMessage = nil
            activeSearchRequest = nil
            activeChannelRequest = nil
            return
        }

        let request = SearchRequest(query: query, pageSize: 20)
        activeSearchRequest = request
        activeChannelRequest = nil
        searchState = .loading
        resolveState = .idle
        isLoadingMore = false
        loadMoreError = nil
        statusMessage = nil

        let operationID = UUID()
        activeOperationID = operationID
        activeTask = Task { [weak self] in
            guard let self = self else {
                return
            }
            await self.performSearch(request, append: false, operationID: operationID)
        }
    }

    func loadMoreResults() {
        guard !isLoadingMore,
              let baseRequest = activeSearchRequest,
              case .loaded(let page) = searchState,
              let nextCursor = page.nextCursor else {
            return
        }

        let request = SearchRequest(
            query: baseRequest.query,
            cursor: nextCursor,
            pageSize: baseRequest.pageSize
        )
        isLoadingMore = true
        loadMoreError = nil
        activeTask?.cancel()

        let operationID = UUID()
        activeOperationID = operationID
        activeTask = Task { [weak self] in
            guard let self = self else {
                return
            }
            await self.performSearch(request, append: true, operationID: operationID)
        }
    }

    func openChannel(_ url: URL) {
        cancelActiveTask()
        beginChannel(url)
    }

    func loadMoreChannelItems() {
        guard !isLoadingMore,
              case .loaded(let url, let page) = channelState,
              let nextCursor = page.nextCursor else {
            return
        }

        let pageSize = activeChannelRequest?.pageSize ?? 20
        let request = ChannelItemsRequest(
            channelURL: url,
            cursor: nextCursor,
            pageSize: pageSize
        )
        isLoadingMore = true
        loadMoreError = nil
        activeTask?.cancel()

        let operationID = UUID()
        activeOperationID = operationID
        activeTask = Task { [weak self] in
            guard let self = self else {
                return
            }
            await self.performChannel(request, append: true, operationID: operationID)
        }
    }

    func pasteFixtureLink() {
        cancelActiveTask()
        inputText = SimulationFixtures.publicLink.absoluteString
        searchState = .idle
        channelState = .idle
        resolveState = .idle
        isLoadingMore = false
        loadMoreError = nil
        statusMessage = nil
        activeSearchRequest = nil
        activeChannelRequest = nil
    }

    func playPastedLink() {
        let normalized = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: normalized) else {
            cancelActiveTask()
            resolveState = .failed(.invalidInput)
            return
        }
        beginResolve(.publicLink(url), title: "公开链接", duration: nil)
    }

    func play(_ item: PlaybackItem) {
        beginResolve(.item(item), title: item.title, duration: item.duration)
    }

    func cancel() {
        let hadLoadingMore = isLoadingMore
        var didCancelLoading = false

        cancelActiveTask()
        isLoadingMore = false
        loadMoreError = nil

        if case .loading = searchState {
            searchState = .idle
            didCancelLoading = true
        }
        if case .loading = channelState {
            channelState = .idle
            didCancelLoading = true
        }
        if case .loading = resolveState {
            resolveState = .idle
            didCancelLoading = true
        }

        if didCancelLoading || hadLoadingMore {
            statusMessage = "已取消"
        }
    }

    func clearStatusMessage() {
        statusMessage = nil
    }

    func dismissSearchResults() {
        searchState = .idle
        activeSearchRequest = nil
        isLoadingMore = false
        loadMoreError = nil
    }

    func dismissChannel() {
        channelState = .idle
        activeChannelRequest = nil
        isLoadingMore = false
        loadMoreError = nil
    }

    func dismissPlayer() {
        resolveState = .idle
    }

    private func beginChannel(_ url: URL) {
        let request = ChannelItemsRequest(channelURL: url, pageSize: 20)
        activeChannelRequest = request
        activeSearchRequest = nil
        channelState = .loading(url)
        resolveState = .idle
        isLoadingMore = false
        loadMoreError = nil
        statusMessage = nil

        let operationID = UUID()
        activeOperationID = operationID
        activeTask = Task { [weak self] in
            guard let self = self else {
                return
            }
            await self.performChannel(request, append: false, operationID: operationID)
        }
    }

    private func beginResolve(
        _ target: ResolveTarget,
        title: String,
        duration: TimeInterval?
    ) {
        cancelActiveTask()
        resolveState = .loading
        statusMessage = nil

        let operationID = UUID()
        activeOperationID = operationID
        activeTask = Task { [weak self] in
            guard let self = self else {
                return
            }
            await self.performResolve(
                target,
                title: title,
                duration: duration,
                operationID: operationID
            )
        }
    }

    private func performSearch(
        _ request: SearchRequest,
        append: Bool,
        operationID: UUID
    ) async {
        do {
            let page = try await searchProvider.search(request)
            guard activeOperationID == operationID, !Task.isCancelled else {
                return
            }

            if append {
                appendSearchPage(page)
            } else if page.items.isEmpty {
                searchState = .empty
            } else {
                searchState = .loaded(page)
            }
        } catch let error as SearchProviderError {
            guard activeOperationID == operationID, !Task.isCancelled else {
                return
            }
            handleSearchError(error, append: append)
        } catch {
            guard activeOperationID == operationID, !Task.isCancelled else {
                return
            }
            handleSearchError(.requestFailed, append: append)
        }
    }

    private func performChannel(
        _ request: ChannelItemsRequest,
        append: Bool,
        operationID: UUID
    ) async {
        do {
            let page = try await searchProvider.channelItems(request)
            guard activeOperationID == operationID, !Task.isCancelled else {
                return
            }

            if append {
                appendChannelPage(page)
            } else if page.items.isEmpty {
                channelState = .empty
            } else {
                channelState = .loaded(request.channelURL, page)
            }
        } catch let error as SearchProviderError {
            guard activeOperationID == operationID, !Task.isCancelled else {
                return
            }
            handleChannelError(error, append: append)
        } catch {
            guard activeOperationID == operationID, !Task.isCancelled else {
                return
            }
            handleChannelError(.requestFailed, append: append)
        }
    }

    private func performResolve(
        _ target: ResolveTarget,
        title: String,
        duration: TimeInterval?,
        operationID: UUID
    ) async {
        do {
            let stream = try await resolver.resolve(target)
            guard activeOperationID == operationID, !Task.isCancelled else {
                return
            }
            let presentationID: UUID
            if case .item(let item) = target {
                presentationID = item.id
            } else {
                presentationID = UUID()
            }
            resolveState = .resolved(
                PlayerPresentation(
                    id: presentationID,
                    target: target,
                    title: title,
                    duration: duration,
                    stream: stream
                )
            )
        } catch let error as StreamResolverError {
            guard activeOperationID == operationID, !Task.isCancelled else {
                return
            }

            if error == .channelRequiresSelection, case .publicLink(let url) = target {
                resolveState = .idle
                beginChannel(url)
                return
            }

            if error == .cancelled {
                resolveState = .idle
                statusMessage = "已取消"
            } else {
                resolveState = .failed(error)
            }
        } catch {
            guard activeOperationID == operationID, !Task.isCancelled else {
                return
            }
            resolveState = .failed(.requestFailed)
        }
    }

    private func appendSearchPage(_ page: SearchPage) {
        defer {
            isLoadingMore = false
        }

        guard case .loaded(let current) = searchState else {
            return
        }

        if page.items.isEmpty {
            searchState = .loaded(SearchPage(items: current.items, nextCursor: nil))
        } else {
            var seen = Set(current.items.map { $0.id })
            var merged = current.items
            for item in page.items where !seen.contains(item.id) {
                merged.append(item)
                seen.insert(item.id)
            }
            searchState = .loaded(SearchPage(items: merged, nextCursor: page.nextCursor))
        }
        loadMoreError = nil
    }

    private func appendChannelPage(_ page: SearchPage) {
        defer {
            isLoadingMore = false
        }

        guard case .loaded(let currentURL, let current) = channelState else {
            return
        }

        if page.items.isEmpty {
            channelState = .loaded(currentURL, SearchPage(items: current.items, nextCursor: nil))
        } else {
            var seen = Set(current.items.map { $0.id })
            var merged = current.items
            for item in page.items where !seen.contains(item.id) {
                merged.append(item)
                seen.insert(item.id)
            }
            channelState = .loaded(
                currentURL,
                SearchPage(items: merged, nextCursor: page.nextCursor)
            )
        }
        loadMoreError = nil
    }

    private func handleSearchError(_ error: SearchProviderError, append: Bool) {
        if append {
            isLoadingMore = false
            loadMoreError = error
            return
        }

        switch error {
        case .noResults:
            searchState = .empty
        case .cancelled:
            searchState = .idle
            statusMessage = "已取消"
        default:
            searchState = .failed(error)
        }
    }

    private func handleChannelError(_ error: SearchProviderError, append: Bool) {
        if append {
            isLoadingMore = false
            loadMoreError = error
            return
        }

        switch error {
        case .noResults:
            channelState = .empty
        case .cancelled:
            channelState = .idle
            statusMessage = "已取消"
        default:
            channelState = .failed(error)
        }
    }

    private func cancelActiveTask() {
        activeTask?.cancel()
        activeTask = nil
        activeOperationID = UUID()
    }
}

extension SearchProviderError {
    var displayMessage: String {
        switch self {
        case .sourceNotConfigured:
            return "搜索服务尚未配置"
        case .invalidRequest:
            return "请输入有效的搜索内容"
        case .cancelled:
            return "已取消"
        case .noResults:
            return "没有找到相关结果"
        case .unsupportedSource:
            return "当前来源暂不支持"
        case .authorizationRequired:
            return "当前内容需要授权，暂时无法访问"
        case .networkUnavailable:
            return "网络暂时不可用，请稍后重试"
        case .requestFailed:
            return "请求失败，请稍后重试"
        }
    }
}

extension StreamResolverError {
    var displayMessage: String {
        switch self {
        case .sourceNotConfigured:
            return "播放服务尚未配置"
        case .invalidInput:
            return "链接无效，请输入公开的 HTTPS 链接"
        case .unsupportedSource:
            return "当前链接暂不支持"
        case .channelRequiresSelection:
            return "请先选择频道中的内容"
        case .cancelled:
            return "已取消"
        case .expiredStream:
            return "播放链接已过期，请重新尝试"
        case .liveContentUnsupported:
            return "暂不支持直播内容"
        case .restrictedContent:
            return "当前内容受限，无法播放"
        case .networkUnavailable:
            return "网络暂时不可用，请稍后重试"
        case .requestFailed:
            return "播放准备失败，请稍后重试"
        }
    }
}
