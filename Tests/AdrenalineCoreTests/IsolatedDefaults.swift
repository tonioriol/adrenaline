import Foundation
import XCTest

extension XCTestCase {
    /// A throwaway defaults suite for one test. A suite named by an absolute path keeps its plist there, in the
    /// temporary directory: cfprefsd leaves an empty plist behind even after `removePersistentDomain`, and a plain
    /// suite name would leave it in `~/Library/Preferences`.
    func makeIsolatedDefaults() -> UserDefaults {
        let suiteName = FileManager.default.temporaryDirectory
            .appendingPathComponent("AdrenalineTests/\(UUID().uuidString)").path
        let defaults = UserDefaults(suiteName: suiteName)!
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suiteName)
        }
        return defaults
    }
}
