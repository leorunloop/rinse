import Foundation
import Testing

@testable import RinseContract
@testable import RinseUI

/// 「给人看的写法」与 Rust 侧共用的用例：`crates/rinse-core/tests/fixtures/wording.json`。
///
/// 同一份文件也被 `rinse-core` 与 `rinse-cli` 的测试读取，所以同一个数、同一个取值，
/// 在命令行和界面上写出来是一样的。
@Suite struct SharedWordingTests {
    private struct Wording: Decodable {
        struct ByteCase: Decodable {
            let bytes: UInt64
            let text: String
        }

        struct PercentCase: Decodable {
            let percent: Double
            let text: String
        }

        /// 「最近变动」的一行。命令行与界面在取值缺失时写法相反（「时间未知」对「—」），
        /// 所以这份用例把两列值都记下来，每一侧只断言自己那一列：`cli` 由 `rinse-cli` 的用例读，
        /// 这里读 `ui`。这样任何一侧单独改了写法，改动的那一侧就会失败。
        struct AgeCase: Decodable {
            /// `null` 表示取值缺失。
            let days: UInt64?
            let ui: String
        }

        let bytes: [ByteCase]
        let percent: [PercentCase]
        let age: [AgeCase]
        let panelLabels: [String: String]
        let pressureLabels: [String: String]
        let riskLabels: [String: String]
        let kindLabels: [String: String]

        // 键名在这里逐个写明，不用解码器的 snake_case 转换：那个转换连字典的键也会改写，
        // 而这几个字典的键正是要核对的契约取值（`saved_state` 等）。
        private enum CodingKeys: String, CodingKey {
            case bytes
            case percent
            case age
            case panelLabels = "panel_labels"
            case pressureLabels = "pressure_labels"
            case riskLabels = "risk_labels"
            case kindLabels = "kind_labels"
        }
    }

    private let wording: Wording

    init() throws {
        // 本文件在 apps/macos/Tests/RinseUITests/ 下：去掉文件名，再往上四层是仓库根。
        var repositoryRoot = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 {
            repositoryRoot.deleteLastPathComponent()
        }
        let fixture = repositoryRoot.appendingPathComponent("crates/rinse-core/tests/fixtures/wording.json")
        wording = try JSONDecoder().decode(Wording.self, from: Data(contentsOf: fixture))
    }

    @Test func bytesAreWrittenAsTheSharedCasesSay() {
        #expect(!wording.bytes.isEmpty)
        for testCase in wording.bytes {
            #expect(DisplayFormat.byteCount(testCase.bytes) == testCase.text, "\(testCase.bytes) B")
        }
    }

    @Test func percentagesAreWrittenAsTheSharedCasesSay() {
        #expect(!wording.percent.isEmpty)
        for testCase in wording.percent {
            #expect(DisplayFormat.percent(testCase.percent) == testCase.text, "\(testCase.percent)")
        }
    }

    @Test func agesAreWrittenAsTheSharedCasesSay() {
        #expect(!wording.age.isEmpty)
        for testCase in wording.age {
            let days = testCase.days.map(String.init) ?? "null"
            #expect(DisplayFormat.age(days: testCase.days) == testCase.ui, "age_days = \(days)")
        }
    }

    @Test func everyPanelIsNamedAsTheSharedCasesSay() throws {
        // 「自动」只是界面上的一个选项，不是内核的档位，所以共用用例里没有它。
        #expect(wording.panelLabels.count == PanelChoice.allCases.count - 1)
        for (wireName, label) in wording.panelLabels {
            #expect(try #require(PanelChoice(rawValue: wireName)).title == label, "\(wireName)")
            #expect(try #require(PlanPanel(rawValue: wireName)).label == label, "\(wireName)")
        }
    }

    @Test func everyPressureLevelIsNamedAsTheSharedCasesSay() throws {
        for (wireName, label) in wording.pressureLabels {
            #expect(try #require(PressureLevel(rawValue: wireName)).label == label, "\(wireName)")
        }
    }

    @Test func everyRiskIsNamedAsTheSharedCasesSay() throws {
        for (wireName, label) in wording.riskLabels {
            #expect(try #require(Risk(rawValue: wireName)).label == label, "\(wireName)")
        }
    }

    @Test func everyKindIsNamedAsTheSharedCasesSay() throws {
        for (wireName, label) in wording.kindLabels {
            #expect(try #require(EntryKind(rawValue: wireName)).label == label, "\(wireName)")
        }
    }
}
