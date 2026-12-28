import Foundation

@MainActor
final class InMemoryPreferenceStore: PreferenceStoring {
    private(set) var preferences: PlaybackPreferences
    private(set) var saveCalls: [PlaybackPreferences] = []

    init(preferences: PlaybackPreferences = .standard) {
        self.preferences = preferences
    }

    func load() -> PlaybackPreferences {
        preferences
    }

    func save(_ preferences: PlaybackPreferences) {
        self.preferences = preferences
        saveCalls.append(preferences)
    }
}
