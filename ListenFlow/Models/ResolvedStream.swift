import Foundation

struct ResolvedStream: Equatable, Sendable {
    let playbackURL: URL
    let expiresAt: Date?
    let isLive: Bool
    let supportsSeeking: Bool

    init(
        playbackURL: URL,
        expiresAt: Date? = nil,
        isLive: Bool = false,
        supportsSeeking: Bool = true
    ) {
        self.playbackURL = playbackURL
        self.expiresAt = expiresAt
        self.isLive = isLive
        self.supportsSeeking = supportsSeeking
    }

    func isExpired(at referenceDate: Date) -> Bool {
        guard let expiresAt = expiresAt else {
            return false
        }
        return expiresAt <= referenceDate
    }
}
