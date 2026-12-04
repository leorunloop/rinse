import Testing

@testable import RinseContract
@testable import RinseUI

/// 一键清理的界面状态机：授权、记账、撤销与失败。
@MainActor
@Suite struct AppModelCleanTests {
    private func makeModel(engine: FakeEngine) -> AppModel {
        let model = AppModel(engine: engine)
        return model
    }

    /// 造一条「建议清理里有 Safe 项」的扫描结果。
    private func scanWithSafeItems() -> CompletedScan {
        let findings: [Finding] = [
            Finding(
                id: "user-caches-a",
                path: "/Users/alice/Library/Caches/Google",
                kind: .cache,
                bytes: 6_000_000,
                risk: .safe,
                ageDays: 1,
                note: "12 个文件"
            ),
            Finding(
                id: "user-caches-b",
                path: "/Users/alice/Library/Caches/go-build",
                kind: .cache,
                bytes: 4_000_000,
                risk: .safe,
                ageDays: 2,
                note: "12 个文件"
            ),
            Finding(
                id: "user-caches-playwright",
                path: "/Users/alice/Library/Caches/ms-playwright",
                kind: .cache,
                bytes: 9_000_000,
                risk: .caution,
                ageDays: 3,
                note: "12 个文件"
            ),
        ]
        let plan = Plan.fixture(
            panel: .standard,
            findings: findings,
            selectedIDs: ["user-caches-a", "user-caches-b"],
            reclaimableBytes: 10_000_000
        )
        return CompletedScan(home: "/Users/alice", plan: plan)
    }

    @Test func applyRecordsTrashedIDsAndClearsThemOnRescan() async {
        let engine = FakeEngine()
        engine.setScanResult(.success(scanWithSafeItems().plan))
        let model = makeModel(engine: engine)
        await model.scan()

        await model.applyClean(
            scopeLabel: "全部",
            items: [
                ApplyItem(
                    findingID: "user-caches-a",
                    path: "/Users/alice/Library/Caches/Google",
                    bytes: 6_000_000,
                    risk: .safe
                )
            ]
        )

        #expect(model.cleanedFindingIDs == ["user-caches-a", "user-caches-b"])
        guard case .applied(let report) = model.cleanPhase else {
            Issue.record("应进入 applied 状态")
            return
        }
        #expect(report.batchID.hasPrefix("batch-1796290805"))

        // 重新扫描：已清理标记必须清空，否则新结果里同一路径的行会被误判。
        await model.scan()
        #expect(model.cleanedFindingIDs.isEmpty)
        #expect(model.cleanPhase == .idle)
    }

    @Test func applyAuthorizesCautionOnlyWhenAnItemActuallyNeedsIt() async {
        let engine = FakeEngine()
        engine.setScanResult(.success(scanWithSafeItems().plan))
        let model = makeModel(engine: engine)
        await model.scan()

        await model.applyClean(
            scopeLabel: "全部",
            items: [
                ApplyItem(
                    findingID: "user-caches-a",
                    path: "/Users/alice/Library/Caches/Google",
                    bytes: 6_000_000,
                    risk: .safe
                )
            ]
        )
        #expect(engine.applyRequests.last?.allowCaution == false)

        await model.applyClean(
            scopeLabel: "全部",
            items: [
                ApplyItem(
                    findingID: "user-caches-playwright",
                    path: "/Users/alice/Library/Caches/ms-playwright",
                    bytes: 9_000_000,
                    risk: .caution
                )
            ]
        )
        #expect(engine.applyRequests.last?.allowCaution == true)
    }

    @Test func rollbackRestoresOnlyWhatCameBack() async {
        let engine = FakeEngine()
        engine.setScanResult(.success(scanWithSafeItems().plan))
        let model = makeModel(engine: engine)
        await model.scan()

        await model.applyClean(
            scopeLabel: "全部",
            items: [
                ApplyItem(
                    findingID: "user-caches-a",
                    path: "/Users/alice/Library/Caches/Google",
                    bytes: 6_000_000,
                    risk: .safe
                )
            ]
        )
        #expect(model.cleanedFindingIDs.count == 2)

        // 只有 a 真的放回来了；b 的原路径已被应用重建，内核安全跳过。
        engine.setRollbackResult(
            .success(
                .fixture(
                    restoredCount: 1,
                    skippedCount: 1,
                    outcomes: [
                        RollbackOutcome(
                            findingID: "user-caches-a",
                            path: "/Users/alice/Library/Caches/Google",
                            trashedPath: "/Users/alice/.Trash/Google",
                            status: .restored,
                            reason: nil
                        ),
                        RollbackOutcome(
                            findingID: "user-caches-b",
                            path: "/Users/alice/Library/Caches/go-build",
                            trashedPath: "/Users/alice/.Trash/go-build",
                            status: .skipped,
                            reason: "原路径已被重新创建，未覆盖"
                        ),
                    ]
                )
            )
        )
        await model.rollbackLastClean()

        // 跳过的那条保持已清理标记——它的文件确实还不在原处。
        #expect(model.cleanedFindingIDs == ["user-caches-b"])
        guard case .rolledBack(let report) = model.cleanPhase else {
            Issue.record("应进入 rolledBack 状态")
            return
        }
        #expect(report.restoredCount == 1)
    }

    @Test func applyFailureSurfacesAsFailedPhase() async {
        let engine = FakeEngine()
        engine.setScanResult(.success(scanWithSafeItems().plan))
        let model = makeModel(engine: engine)
        await model.scan()
        engine.setApplyResult(.failure(FakeEngineFailure("磁盘只读")))

        await model.applyClean(
            scopeLabel: "全部",
            items: [
                ApplyItem(
                    findingID: "user-caches-a",
                    path: "/Users/alice/Library/Caches/Google",
                    bytes: 6_000_000,
                    risk: .safe
                )
            ]
        )

        #expect(model.cleanedFindingIDs.isEmpty)
        guard case .failed(let reason) = model.cleanPhase else {
            Issue.record("应进入 failed 状态")
            return
        }
        #expect(reason.contains("磁盘只读"))
    }

    @Test func rollbackWithoutAnAppliedBatchIsIgnored() async {
        let engine = FakeEngine()
        engine.setScanResult(.success(scanWithSafeItems().plan))
        let model = makeModel(engine: engine)
        await model.scan()

        await model.rollbackLastClean()

        #expect(engine.rollbackRequests.isEmpty)
        #expect(model.cleanPhase == .idle)
    }

    /// 撤销能力必须独立于当前阶段存活。
    ///
    /// 真实缺口：清完 A（成功）→ 又清 B（失败）时，`cleanPhase` 变成 `.failed`，
    /// 若撤销只认 `.applied`，A 那批文件就再也没有界面入口能放回来了。
    @Test func lastBatchSurvivesAFailedSecondClean() async {
        let engine = FakeEngine()
        engine.setScanResult(.success(scanWithSafeItems().plan))
        let model = makeModel(engine: engine)
        await model.scan()

        let safeItem = ApplyItem(
            findingID: "user-caches-a",
            path: "/Users/alice/Library/Caches/Google",
            bytes: 6_000_000,
            risk: .safe
        )

        // 第一次成功：记下可撤销批次。
        await model.applyClean(scopeLabel: "全部", items: [safeItem])
        #expect(model.lastBatch != nil)

        // 第二次失败：阶段变成 failed，但上一批仍应可撤销。
        engine.setApplyResult(.failure(FakeEngineFailure("磁盘只读")))
        await model.applyClean(scopeLabel: "全部", items: [safeItem])

        guard case .failed = model.cleanPhase else {
            Issue.record("应进入 failed 状态")
            return
        }
        #expect(model.lastBatch != nil, "上一批的撤销入口不能因为这一批失败而丢失")

        // 撤销仍然可用，并且作用于上一批。
        await model.rollbackLastClean()
        guard case .rolledBack(let report) = model.cleanPhase else {
            Issue.record("应能撤销上一批")
            return
        }
        #expect(report.batchID.hasPrefix("batch-1796290805"))
    }

    /// 撤销过的批次不再可撤销：重复点会把已放回的文件再处理一次，没有意义。
    @Test func rolledBackBatchIsNoLongerRollbackable() async {
        let engine = FakeEngine()
        engine.setScanResult(.success(scanWithSafeItems().plan))
        let model = makeModel(engine: engine)
        await model.scan()

        await model.applyClean(
            scopeLabel: "全部",
            items: [
                ApplyItem(
                    findingID: "user-caches-a",
                    path: "/Users/alice/Library/Caches/Google",
                    bytes: 6_000_000,
                    risk: .safe
                )
            ]
        )
        await model.rollbackLastClean()
        #expect(model.lastBatch == nil)

        let callsBefore = engine.rollbackRequests.count
        await model.rollbackLastClean()
        #expect(engine.rollbackRequests.count == callsBefore, "已撤销过的批次不应再次发起撤销")
    }
}
