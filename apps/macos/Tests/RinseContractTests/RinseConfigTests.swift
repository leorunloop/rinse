import Foundation
import Testing

@testable import RinseContract

@Suite struct RinseConfigTests {
    @Test func missingFieldsUseDefaults() throws {
        let config = try ContractCodec.decodeUnversioned(
            RinseConfig.self,
            from: Data(#"{"sound_enabled":false}"#.utf8)
        )
        #expect(config.schemaVersion == 1)
        #expect(config.defaultPanel == .auto)
        #expect(config.excludedPaths.isEmpty)
        #expect(!config.soundEnabled)
        #expect(config.schedule.intervalHours == 168)
        #expect(!config.schedule.enabled)
    }

    @Test func encodeUsesSnakeCase() throws {
        let data = try ContractCodec.encode(RinseConfig.default)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["schema_version"] as? Int == 1)
        #expect(object["default_panel"] as? String == "auto")
        #expect(object["sound_enabled"] as? Bool == true)
        #expect(object["excluded_paths"] is [Any])
        #expect((object["schedule"] as? [String: Any])?["interval_hours"] as? Int == 168)
    }

    @Test func reviewAdviceDecodes() throws {
        let advice = try ContractCodec.decodeUnversioned(
            ApplyReviewAdvice.self,
            from: Data(
                #"{"policy":"heuristic-v1","headline":"已移入废纸篓","suggestions":["可撤销"]}"#
                    .utf8
            )
        )
        #expect(advice.policy == "heuristic-v1")
        #expect(advice.suggestions == ["可撤销"])
    }

    @Test func unknownPanelDecodesWithoutThrowing() throws {
        let config = try ContractCodec.decodeUnversioned(
            RinseConfig.self,
            from: Data(
                #"{"default_panel":"future_panel","schedule":{"panel":"future_panel"}}"#.utf8
            )
        )
        #expect(config.defaultPanel == .unknown)
        #expect(config.schedule.panel == .unknown)
    }
}
