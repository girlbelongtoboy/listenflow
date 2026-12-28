import Foundation

struct PlaceholderStreamResolver: StreamResolver {
    func resolve(_ target: ResolveTarget) async throws -> ResolvedStream {
        throw StreamResolverError.sourceNotConfigured
    }
}
