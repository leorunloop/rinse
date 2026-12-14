import Testing

@testable import RinseContract
@testable import RinseUI

/// 设置保存后的单点广播：主窗口档位与配置快照同步。
@MainActor
@Suite struct AppModelConfigTests {
    @Test func adoptingSavedConfigFallsBackFromUnknownPanel() async {
        let model = AppModel(engine: FakeEngine())
        var saved = RinseConfig.default
        saved.defaultPanel = .unknown
        saved.soundEnabled = false
        saved.excludedPaths = ["/Users/test/Downloads"]

        await model.adoptSavedConfig(saved)

        #expect(model.config == saved)
        #expect(model.panel == .auto)
        #expect(model.configError == nil)
    }
}
