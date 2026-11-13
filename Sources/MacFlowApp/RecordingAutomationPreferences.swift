import Foundation

extension AppPreferences {
    static let automaticallyCreatesZoomsKey = "recording.automatically-creates-zooms"

    static var automaticallyCreatesZooms: Bool {
        let defaults = UserDefaults.standard
        return defaults.object(forKey: automaticallyCreatesZoomsKey) == nil
            || defaults.bool(forKey: automaticallyCreatesZoomsKey)
    }
}
