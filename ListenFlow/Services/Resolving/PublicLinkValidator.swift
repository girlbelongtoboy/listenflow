import Foundation

enum PublicLinkValidator {
    static func validate(_ url: URL) throws {
        guard
            let scheme = url.scheme?.lowercased(),
            scheme == "https",
            let host = url.host,
            !host.isEmpty,
            url.user == nil,
            url.password == nil
        else {
            throw StreamResolverError.invalidInput
        }
    }
}
