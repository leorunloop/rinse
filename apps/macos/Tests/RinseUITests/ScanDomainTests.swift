import Testing

@testable import RinseContract
@testable import RinseUI

/// 扫描域归类映射与巡检时间源的防漂移护栏。
///
/// 这两处都是「前端复制了内核/动画的一份映射」，一旦有人改了枚举或调了参数却没同步，
/// 界面会静默出错而不报错。这里用完整矩阵把每一格都钉住。
@Suite struct ScanDomainTests {
    private static let home = "/Users/alice"

    // MARK: participates(in:) 全矩阵

    /// 三大档位 × 五大域的参与矩阵。
    ///
    /// 口径与内核 `crates/rinse-macos/src/targets.rs` 一致：缓存与日志永远参与；
    /// 包管理器缓存从 quick 起参与；开发产物与恢复状态只在 standard / heavy 参与。
    @Test func participatesCoversEveryPanelAndDomain() {
        let expectations: [PlanPanel: [Bool]] = [
            // 顺序对应 ScanDomain.resultOrder: appCaches, pkgCaches, logs, devArtifacts, savedState
            .quick: [true, true, true, false, false],
            .standard: [true, true, true, true, true],
            .heavy: [true, true, true, true, true],
            // delicate / unknown 只走缓存与日志：连包管理器缓存都不碰。
            .delicate: [true, false, true, false, false],
            .unknown: [true, false, true, false, false],
        ]

        for (panel, expected) in expectations {
            let actual = ScanDomain.resultOrder.map { $0.participates(in: panel) }
            #expect(actual == expected, "\(panel) 的参与矩阵不符：\(actual)")
        }
    }

    /// 五个档位收敛成三种形状：`standard`/`heavy` 全开，`quick` 少两个开发域，
    /// `delicate`/`unknown` 最保守（只碰缓存与日志）。
    @Test func participatesGroupsPanelsIntoThreeShapes() {
        for domain in ScanDomain.allCases {
            #expect(domain.participates(in: .delicate) == domain.participates(in: .unknown))
            #expect(domain.participates(in: .heavy) == domain.participates(in: .standard))
            // 保守档不会比 quick 更激进。
            if domain.participates(in: .delicate) {
                #expect(domain.participates(in: .quick))
            }
            // 参与的档位单调不减：quick ⊆ standard ⊆ heavy
            if domain.participates(in: .quick) {
                #expect(domain.participates(in: .standard))
            }
            if domain.participates(in: .standard) {
                #expect(domain.participates(in: .heavy))
            }
        }
    }

    /// 「其他项目」兜底类目在任何档位都算参与（它承载的是域外发现，不是某个目录）。
    @Test func otherCategoryAlwaysParticipates() {
        for panel in [PlanPanel.quick, .standard, .heavy, .delicate, .unknown] {
            #expect(ScanResultCategory.other.participates(in: panel))
        }
    }

    // MARK: classify 全枚举

    /// 全部 `EntryKind` 都必须落在一个确定的域上，不允许漏网。
    @Test func classifyCoversEveryEntryKind() {
        let expectations: [(EntryKind, ScanResultCategory)] = [
            (.cache, .domain(.appCaches)),
            (.log, .domain(.logs)),
            (.savedState, .domain(.savedState)),
            (.derivedData, .domain(.devArtifacts)),
            (.archive, .domain(.devArtifacts)),
            (.deviceSupport, .domain(.devArtifacts)),
            (.trash, .other),
            (.largeFile, .other),
            (.uninstallResidue, .other),
            (.other, .other),
            (.unknown, .other),
        ]

        for (kind, expected) in expectations {
            let finding = Finding(
                id: "unmarked-\(kind.rawValue)",
                path: "/Users/alice/Downloads/thing-\(kind.rawValue)",
                kind: kind,
                bytes: 1_000,
                risk: .safe,
                ageDays: 1,
                note: "12 个文件"
            )
            #expect(ScanDomain.classify(finding, home: Self.home) == expected, "\(kind) 归类不符")
        }
    }

    /// 全部已知 targetID 前缀都要按目标语义归域，不依赖路径或类型猜测。
    @Test func classifyCoversEveryKnownTargetIDPrefix() {
        let expectations: [(String, ScanResultCategory)] = [
            ("app-support-caches", .domain(.appCaches)),
            ("pkg-manager-caches", .domain(.pkgCaches)),
            ("homebrew-cache", .domain(.pkgCaches)),
            ("user-logs", .domain(.logs)),
            ("xcode-derived", .domain(.devArtifacts)),
            ("xcode-archives", .domain(.devArtifacts)),
            ("ios-device-support", .domain(.devArtifacts)),
            ("simulator-caches", .domain(.devArtifacts)),
            ("saved-state", .domain(.savedState)),
            ("trash", .other),
        ]

        for (prefix, expected) in expectations {
            // 故意给一个「类型上看不出归属」的 kind，确保归域来自 targetID 而不是兜底分类。
            let finding = Finding(
                id: "\(prefix)-0123456789abcdef",
                path: "/Users/alice/neutral/place",
                kind: .unknown,
                bytes: 1_000,
                risk: .safe,
                ageDays: 1,
                note: "12 个文件"
            )
            #expect(ScanDomain.classify(finding, home: Self.home) == expected, "\(prefix) 归域不符")
        }

        // user-caches 是「路径敏感」的一支：普通缓存与应用缓存同域，嵌套包管理器要提升。
        let plainCache = Finding(
            id: "user-caches-abc", path: "/Users/alice/Library/Caches/go-build",
            kind: .cache, bytes: 1, risk: .safe, ageDays: 1, note: "12 个文件"
        )
        let nestedBrew = Finding(
            id: "user-caches-brew", path: "/Users/alice/Library/Caches/Homebrew",
            kind: .cache, bytes: 1, risk: .safe, ageDays: 1, note: "12 个文件"
        )
        #expect(ScanDomain.classify(plainCache, home: Self.home) == .domain(.appCaches))
        #expect(ScanDomain.classify(nestedBrew, home: Self.home) == .domain(.pkgCaches))
    }

    /// 完全未知的路径必须稳定落到 `.other`，既不抛错也不误并进某个具体域。
    @Test func unknownPathsFallBackToOther() {
        let paths = [
            "/Users/alice/Desktop/random.bin",
            "/Users/alice/Documents/report.pdf",
            "/opt/third-party/cache",
            "/tmp/scratch",
            "/Users/alice/Library/LogsArchive",  // 前缀相似但不是 /Library/Logs 之下
        ]

        for path in paths {
            #expect(ScanDomain.classifyPath(path, home: Self.home) == .other, "\(path) 应为 .other")
        }
    }

    // MARK: 巡检时间源

    /// `elapsed = 0` 与任意负值都钉在第一步，负值不会绕回末尾。
    @Test func focusTimelineClampsNegativeElapsedToStart() {
        #expect(ScanFocusTimeline.stepIndex(at: 0) == 0)
        #expect(ScanFocusTimeline.domainIndex(at: 0) == ScanFocusTimeline.snakeOrder[0])
        #expect(ScanFocusTimeline.stepIndex(at: -1) == 0)
        #expect(ScanFocusTimeline.stepIndex(at: -1_000) == 0)
        #expect(ScanFocusTimeline.domainIndex(at: -5) == ScanFocusTimeline.snakeOrder[0])
    }

    /// 一个完整周期正好走完 6 步并回到起点，不会多走或少走一步。
    @Test func focusTimelineLoopsExactlyAfterOneCycle() {
        let cycle = ScanStageMetrics.cycleDuration
        let steps = ScanFocusTimeline.snakeOrder.count

        #expect(ScanFocusTimeline.stepIndex(at: cycle) == 0)
        #expect(ScanFocusTimeline.domainIndex(at: cycle) == ScanFocusTimeline.domainIndex(at: 0))

        // 步索引按「就近取整」吸附，因此第 k 步的中心在 phase = k，即 t = cycle * k / steps。
        for step in 0..<steps {
            let centre = cycle * Double(step) / Double(steps)
            #expect(
                ScanFocusTimeline.domainIndex(at: centre) == ScanFocusTimeline.snakeOrder[step],
                "第 \(step) 步中心应命中 \(ScanFocusTimeline.snakeOrder[step])"
            )
        }
    }

    /// 步边界前后会切换：每步长度是「周期 ÷ 步数」，边界在半点处。
    @Test func focusTimelineSwitchesAtStepBoundary() {
        let stepLength = ScanStageMetrics.cycleDuration / Double(ScanFocusTimeline.snakeOrder.count)
        let epsilon = stepLength * 0.1

        // 吸附按就近取整，所以切换点在 phase 的半点处。
        #expect(ScanFocusTimeline.stepIndex(at: stepLength * 0.5 - epsilon) == 0)
        #expect(ScanFocusTimeline.stepIndex(at: stepLength * 0.5 + epsilon) == 1)
        #expect(ScanFocusTimeline.stepIndex(at: stepLength - epsilon) == 1)
        #expect(ScanFocusTimeline.stepIndex(at: stepLength + epsilon) == 1)
    }

    /// 光珠的连续焦点落在蛇形锚点上，且与卡片高亮同源（列一致）。
    @Test func focusTimelineAnchorAgreesWithStepIndex() {
        let cycle = ScanStageMetrics.cycleDuration
        let steps = ScanFocusTimeline.snakeOrder.count
        let anchors = ScanFocusTimeline.columnAnchorsU
        #expect(anchors.count == steps)
        #expect(ScanFocusTimeline.rowWeightsY.count == steps)

        for step in 0..<steps {
            // 步的中点正好是两个锚点缓动到一半的位置，用起点对齐更直接：取步起点。
            let start = cycle * Double(step) / Double(steps)
            let u = ScanFocusTimeline.focus(at: start).u
            let expected = anchors[step]
            #expect(abs(u - expected) < 0.08, "第 \(step) 步的 u=\(u) 应接近锚点 \(expected)")
        }
    }
}
