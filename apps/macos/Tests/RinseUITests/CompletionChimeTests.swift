import Foundation
import Testing

@testable import RinseUI

/// 扫描完成提示音开关的默认状态与持久化行为。
@MainActor
@Suite struct CompletionChimeTests {
    @Test func chimeDefaultsToEnabledAndPersistsChanges() {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: CompletionChime.preferenceKey)
        defer {
            if let previous {
                defaults.set(previous, forKey: CompletionChime.preferenceKey)
            } else {
                defaults.removeObject(forKey: CompletionChime.preferenceKey)
            }
        }

        defaults.removeObject(forKey: CompletionChime.preferenceKey)
        #expect(CompletionChime.isEnabled)

        CompletionChime.isEnabled = false
        #expect(!CompletionChime.isEnabled)

        CompletionChime.isEnabled = true
        #expect(CompletionChime.isEnabled)
    }
}
