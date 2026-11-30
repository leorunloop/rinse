import Foundation
import Testing

@testable import RinseContract

/// 格式版本的核对、解码失败时的分类、请求的编码。
@Suite struct ContractCodecTests {
    /// 解码失败时抛出的契约错误；成功或抛了别的错误都返回 `nil`。
    private func failure<Payload: Decodable>(decoding type: Payload.Type, from json: String) -> ContractError? {
        do {
            _ = try ContractCodec.decode(type, from: Data(json.utf8))
            return nil
        } catch {
            return error as? ContractError
        }
    }

    @Test func newerSchemaVersionIsRejectedBeforeAnyFieldIsRead() {
        // 除了版本什么都没有：如果先解码字段，报出来的会是「缺字段」而不是「版本不对」。
        let failure = failure(decoding: StatusReport.self, from: #"{"schema_version": 3}"#)

        guard case .unsupportedSchemaVersion(let found, let supported) = failure else {
            Issue.record("应当因格式版本被拒绝，实际：\(String(describing: failure))")
            return
        }
        #expect(found == 3)
        #expect(supported == ContractCodec.supportedSchemaVersion)
    }

    @Test func olderSchemaVersionIsRejectedToo() {
        let failure = failure(decoding: Plan.self, from: #"{"schema_version": 1}"#)

        guard case .unsupportedSchemaVersion(found: 1, supported: _) = failure else {
            Issue.record("版本 1 的字段含义不同，不能按版本 2 解读，实际：\(String(describing: failure))")
            return
        }
    }

    @Test(arguments: [
        "这不是 JSON",
        "[]",
        #"{"home": "/Users/alice"}"#,
        #"{"schema_version": 2, "home": "/Users/alice"}"#,
    ])
    func malformedPayloadIsReportedAsUndecodable(json: String) {
        let failure = failure(decoding: StatusReport.self, from: json)

        guard case .undecodablePayload = failure else {
            Issue.record("「\(json)」应当报告为无法解析，实际：\(String(describing: failure))")
            return
        }
    }

    @Test func everyContractErrorExplainsItselfInChinese() {
        let errors: [ContractError] = [
            .unsupportedSchemaVersion(found: 3, supported: 2),
            .undecodablePayload(CocoaError(.coderReadCorrupt)),
            .unencodableRequest(CocoaError(.coderInvalidValue)),
        ]
        for error in errors {
            let description = error.localizedDescription
            #expect(description.unicodeScalars.contains { $0.value > 0x4E00 }, "说明不是中文：\(description)")
        }
        #expect(
            ContractError.unsupportedSchemaVersion(found: 3, supported: 2).localizedDescription
                == "内核返回的数据格式版本是 3，本 App 只认识 2，请重新构建"
        )
    }

    @Test(arguments: [
        (PanelChoice.auto, "auto"),
        (PanelChoice.quick, "quick"),
        (PanelChoice.standard, "standard"),
        (PanelChoice.heavy, "heavy"),
        (PanelChoice.delicate, "delicate"),
    ])
    func scanRequestCarriesTheHomeAndThePanelWireName(panel: PanelChoice, wireName: String) throws {
        let request = ScanRequest(home: "/Users/alice", panel: panel)

        let json = String(decoding: try ContractCodec.encode(request), as: UTF8.self)

        // 只有这两个键：可省略的字段不发送，由内核取默认值。
        #expect(json == #"{"home":"/Users/alice","panel":"\#(wireName)"}"#)
    }

    @Test func panelChoicesAreOfferedFromAutomaticToTheGentlest() {
        // 声明顺序就是界面上的排列顺序。
        #expect(PanelChoice.allCases == [.auto, .quick, .standard, .heavy, .delicate])
    }
}
