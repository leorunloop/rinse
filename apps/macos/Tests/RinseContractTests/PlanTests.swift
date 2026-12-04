import Foundation
import Testing

@testable import RinseContract

/// `plan` 载荷的解码，以及「结果只是下界」的判定。
@Suite struct PlanTests {
    private func decode(_ json: String) throws -> Plan {
        try ContractCodec.decode(Plan.self, from: Data(json.utf8))
    }

    @Test func documentedSampleDecodes() throws {
        let plan = try decode(ContractSamples.plan)

        #expect(plan.panel == .heavy)
        #expect(plan.generatedAtUnix == 1_795_159_331)
        #expect(
            plan.findings == [
                Finding(
                    id: "user-caches-ee01a8e2cf5969bd",
                    path: "/Users/alice/Library/Caches/Google",
                    kind: .cache,
                    bytes: 9_699_635_335,
                    risk: .safe,
                    ageDays: 0,
                    note: "366674 个文件"
                ),
                Finding(
                    id: "saved-state-9ae2c5f10b3d8a77",
                    path: "/Users/alice/Library/Saved Application State/com.apple.Safari.savedState",
                    kind: .savedState,
                    bytes: 8_388_608,
                    risk: .caution,
                    ageDays: nil,
                    note: "3 个文件"
                ),
            ]
        )
        #expect(plan.selected == [SelectedItem(findingID: "user-caches-ee01a8e2cf5969bd")])
        #expect(
            plan.skipped == [
                SkipNote(
                    path: "/Users/alice/Library/Saved Application State/com.apple.Safari.savedState",
                    reason: "无法确定变动时间，保守跳过"
                )
            ]
        )
        #expect(plan.reclaimableBytes == 9_699_635_335)
        #expect(plan.dispatch.reasons == ["用户指定档位"])
        #expect(
            plan.scan
                == ScanStats(files: 1_051_712, elapsedMs: 8433, walker: .fast, isPartial: false, unreadableDirs: 11)
        )
    }

    @Test(arguments: [
        ("cache", EntryKind.cache),
        ("log", EntryKind.log),
        ("saved_state", EntryKind.savedState),
        ("derived_data", EntryKind.derivedData),
        ("archive", EntryKind.archive),
        ("device_support", EntryKind.deviceSupport),
        ("trash", EntryKind.trash),
        ("large_file", EntryKind.largeFile),
        ("uninstall_residue", EntryKind.uninstallResidue),
        ("other", EntryKind.other),
    ])
    func everyDocumentedKindDecodes(wireName: String, expected: EntryKind) throws {
        let json = ContractSamples.plan.replacingOccurrences(
            of: #""kind": "cache""#,
            with: #""kind": "\#(wireName)""#
        )

        #expect(try decode(json).findings[0].kind == expected)
    }

    @Test(arguments: [("safe", Risk.safe), ("caution", Risk.caution), ("high", Risk.high)])
    func everyDocumentedRiskDecodes(wireName: String, expected: Risk) throws {
        // 示例里只有第一条候选是 safe（入选项里那个同名字段界面不读）。
        let json = ContractSamples.plan.replacingOccurrences(
            of: #""risk": "safe""#,
            with: #""risk": "\#(wireName)""#
        )

        #expect(try decode(json).findings[0].risk == expected)
    }

    @Test(arguments: [
        ("quick", PlanPanel.quick),
        ("standard", PlanPanel.standard),
        ("heavy", PlanPanel.heavy),
        ("delicate", PlanPanel.delicate),
    ])
    func everyDocumentedPanelDecodes(wireName: String, expected: PlanPanel) throws {
        let json = ContractSamples.plan.replacingOccurrences(
            of: #""panel": "heavy""#,
            with: #""panel": "\#(wireName)""#
        )

        #expect(try decode(json).panel == expected)
    }

    @Test func unrecognizedEnumValuesDecodeAsUnknown() throws {
        let json = ContractSamples.plan
            .replacingOccurrences(of: #""panel": "heavy""#, with: #""panel": "turbo""#)
            .replacingOccurrences(of: #""kind": "cache""#, with: #""kind": "browser_profile""#)
            .replacingOccurrences(of: #""risk": "caution""#, with: #""risk": "catastrophic""#)
            .replacingOccurrences(of: #""walker": "fast""#, with: #""walker": "spotlight""#)

        let plan = try decode(json)

        #expect(plan.panel == .unknown)
        #expect(plan.findings[0].kind == .unknown)
        // 不认识的风险等级不能被当成安全。
        #expect(plan.findings[1].risk == .unknown)
        #expect(plan.scan.walker == .unknown)
    }

    @Test(arguments: [
        (false, UInt64(0), false),
        (false, UInt64(11), true),
        (true, UInt64(0), true),
        (true, UInt64(11), true),
    ])
    func reclaimableIsALowerBoundWheneverTheScanIsIncomplete(
        isPartial: Bool,
        unreadableDirs: UInt64,
        expected: Bool
    ) {
        let plan = Plan(
            panel: .quick,
            generatedAtUnix: 0,
            findings: [],
            selected: [],
            skipped: [],
            reclaimableBytes: 0,
            dispatch: DispatchTrace(reasons: ["用户指定档位"]),
            scan: ScanStats(
                files: 0,
                elapsedMs: 0,
                walker: .fast,
                isPartial: isPartial,
                unreadableDirs: unreadableDirs
            )
        )

        #expect(plan.isLowerBound == expected)
    }
}
