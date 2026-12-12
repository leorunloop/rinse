import RinseContract
import Testing

@testable import RinseUI

@Suite("MemoryDrainPressureBadge")
struct MemoryDrainPressureBadgeTests {
    @Test func pressureTitlesUseInterfaceCopy() {
        #expect(MemoryDrainPressureBadge.title(for: .normal) == "正常")
        #expect(MemoryDrainPressureBadge.title(for: .warning) == "偏高")
        #expect(MemoryDrainPressureBadge.title(for: .critical) == "紧张")
        #expect(MemoryDrainPressureBadge.title(for: .unknown) == "未知")
    }
}
