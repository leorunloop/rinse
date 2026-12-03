import SwiftUI

/// 扫描进行中页面（`ScanFluidHorizonView` + 3×2 Bento 卡片）的单页动效物理与波形参数。
///
/// 这些数值只服务这一个页面：水线丝绸的振幅、相位、光珠半径，卡片的抬升与滑行扫光。
/// 它们不是设计系统的一部分——跨页面复用的颜色、字体、间距、圆角、阴影一律仍从 `Theme` 读取，
/// 放在这里只是为了让 `Theme` 只保留真正的全局令牌。
enum ScanStageMetrics {
    // MARK: 扫描页版面与列表行（只服务本模块，跨页面不复用）

    /// 顶栏纯图标返回按钮热区（紧贴右侧状态标题，保持 macOS 原生返回视觉间距）。
    static let backButtonWidth: CGFloat = 18
    static let backButtonHeight: CGFloat = 24
    /// 扫描计时刷新节拍（秒）。
    static let timerInterval: TimeInterval = 1.0
    /// 结果行悬停高亮、体积微光洗色与结果态入场收敛位移。
    static let hoverRowOpacity = 0.72
    static let rowWashOpacity = 0.10
    static let revealOffsetY: CGFloat = 8
    /// 结果行「已过滤」微徽章的底：比表头更实一点，保证小字仍读得清。
    static let filteredTagFillOpacity = 0.85
    /// 结果行悬停时 Finder 按钮的柔底与图标显隐。
    static let finderButtonHoverFillOpacity = 0.65
    static let finderIconIdleOpacity = 0.25
    static let finderIconHoverOpacity = 0.92

    // MARK: 结果页侧栏局部间距（脱离 Theme 阶梯的两处小余量，在此具名）

    /// 左栏选项行之间的呼吸：比 `Theme.spacing2` 松一点点，让 6 行选项不粘成一堵墙。
    static let railRowSpacing: CGFloat = 3
    /// 左栏选项行的上下内边距：略小于左右，保持行高 34pt 的紧凑手感。
    static let railRowPaddingV: CGFloat = 9
    /// 左栏底部合计条的上下内边距：与选项行同高，让分割线上下留白对等。
    static let railFooterPaddingV: CGFloat = 10
    /// 左栏图标与标题之间的内容间距。
    static let railRowContentSpacing: CGFloat = 9

    // MARK: 舞台纵向几何

    static let horizonMinHeight: CGFloat = 116
    static let horizonMaxHeight: CGFloat = 204
    static let horizonBaselineFraction: CGFloat = 0.52

    // MARK: 巡检节奏（卡片高亮与丝绸光珠共用 ``ScanFocusTimeline``）

    static let cycleDuration: TimeInterval = 6.6
    static let stepDuration: TimeInterval = 1.1
    static let cardCrossfadeDuration: TimeInterval = 0.28

    /// Bento 卡片与光珠同步切换的柔和缓动。
    static var cardAnimation: Animation {
        .easeInOut(duration: cardCrossfadeDuration)
    }

    // MARK: 丝绸波形轮廓

    static let edgeTaperPower = 1.05
    static let focusSpread = 0.28
    static let focusBaseEnergy = 0.56
    static let focusPeakEnergy = 0.62
    static let waveStepX: CGFloat = 6
    static let turnaroundSwingU = 0.028
    static let rowDeltaY: CGFloat = 3.5
    static let staticFocusU = 0.50
    static let secondaryHarmonicRatio = 1.68
    static let secondaryHarmonicWeight = 0.32
    static let primaryHarmonicWeight = 0.68

    /// 丝绸分层：振幅、周期数、流速、初相、线宽、填充不透明度、描边不透明度。
    struct SilkWave {
        let amplitude: CGFloat
        let cycles: Double
        let speed: Double
        let phase: Double
        let lineWidth: CGFloat
        let fillOpacity: Double
        let strokeOpacity: Double
    }

    static let veilWave = SilkWave(
        amplitude: 25, cycles: 1.85, speed: 0.72, phase: 0.4,
        lineWidth: 1.0, fillOpacity: 0.14, strokeOpacity: 0.22
    )
    static let counterFoldWave = SilkWave(
        amplitude: 31, cycles: 2.35, speed: -1.10, phase: 1.85,
        lineWidth: 1.15, fillOpacity: 0.11, strokeOpacity: 0.34
    )
    static let midTideWave = SilkWave(
        amplitude: 37, cycles: 2.75, speed: 1.45, phase: 3.1,
        lineWidth: 1.4, fillOpacity: 0.10, strokeOpacity: 0.52
    )
    static let coreCrestWave = SilkWave(
        amplitude: 42, cycles: 2.25, speed: 1.85, phase: 4.35,
        lineWidth: 1.9, fillOpacity: 0.13, strokeOpacity: 0.92
    )

    // MARK: 描边柔光（替代 120Hz 离屏阴影）

    /// 柔光底描边相对主描边的加宽倍数与透明度系数：
    /// 用一条更宽、更低透明度的同色描边替代 `addFilter(.shadow)`，视觉等价但零离屏合成开销。
    static let bloomStrokeWidthScale: CGFloat = 4.0
    static let bloomStrokeOpacityScale = 0.42

    // MARK: 谐波与微粒系数

    /// 次谐波的时间推进速率相对主波的比例（主波为 1）。
    static let secondaryHarmonicSpeedRatio = 0.6
    /// 微粒闪烁相位倍率与纵向漂移的相位/种子系数。
    static let moteTwinkleRate = 1.9
    static let moteDriftRate = 1.35
    static let moteSeedRate = 0.7
    /// 微粒不透明度低于此值即跳过绘制（视觉不可见的阈值）。
    static let moteVisibilityThreshold = 0.02
    /// 黄金角：让相邻微粒相位均匀铺开而不聚成一束。
    static let moteGoldenAngle = 2.399963229728653

    // MARK: 光晕、参考轴、焦点光柱与光珠

    static let glowRadius: CGFloat = 96
    static let glowOpacity = 0.16
    static let axisOpacity = 0.28
    static let focalBeamWidth: CGFloat = 1.0
    static let focalBeamGlowWidth: CGFloat = 34
    static let focalBeamOpacity = 0.22
    static let focalBeamWashOpacity = 0.05
    static let focalDotSize: CGFloat = 6
    static let focalInnerDotSize: CGFloat = 2.5
    static let focalGlowSize: CGFloat = 26
    static let focalGlowOpacity = 0.34
    static let coreGlowRadius: CGFloat = 9
    static let coreGlowOpacity = 0.26
    static let edgeFadeOpacity = 0.28
    static let specularOpacity = 0.72
    static let specularWidth: CGFloat = 0.9
    static let symmetricalFillFactor: CGFloat = 1.25
    static let fillMidOpacityRatio = 0.18

    // MARK: 光尘

    static let moteCount = 16
    static let moteMinRadius: CGFloat = 1.0
    static let moteMaxRadius: CGFloat = 2.2
    static let moteSpreadY: CGFloat = 26
    static let moteSpreadU = 0.24
    static let moteMaxOpacity = 0.64
    static let moteSpeed = 0.58

    // MARK: Bento 卡片矩阵

    static let gridColumns = 3
    static let cardMinHeight: CGFloat = 132
    static let cardMaxHeight: CGFloat = 148
    static let iconBoxSize: CGFloat = 42
    static let activeLiftY: CGFloat = -3
    static let activeScale: CGFloat = 1.016
    static let activeIconScale: CGFloat = 1.05
    static let activeBorderWidth: CGFloat = 1.5
    static let activeGlowOpacity = 0.14
    static let activeGlowRadius: CGFloat = 18
    static let sweepBandHalfWidth: CGFloat = 0.26
    static let surfaceSheenOpacity = 0.14
    static let entranceOffsetY: CGFloat = 10
    static let entranceScale: CGFloat = 0.985
    static let entranceStagger: TimeInterval = 0.04
    static let highlightBorderOpacity = 0.72
    static let iconBgOpacity = 0.80
    static let iconTopHighlightOpacity = 0.24
    static let iconHighlightStrokeOpacity = 0.30
    static let ambientAuraRadius: CGFloat = 160
    static let ambientAuraOpacity = 0.35

    // MARK: 卡片内嵌水线轨道

    static let trackHeight: CGFloat = 18
    static let trackAmplitude: CGFloat = 4.8
    static let trackCycles = 2.4
    static let trackSpeed = 3.2
    static let trackStepX: CGFloat = 4
    static let trackBaseEnergy = 0.45
    static let trackBoostEnergy = 0.65
    static let trackEndDotSize: CGFloat = 3
    static let trackBeaconSize: CGFloat = 4.5
    static let trackBeaconGlowSize: CGFloat = 16
    static let trackStrokeWidth: CGFloat = 1.5
    static let trackFillOpacity = 0.16
    static let trackBeaconGlowOpacity = 0.34

    // MARK: 卡片右上角光学微谱条

    static let meterBarCount = 4
    static let meterBarWidth: CGFloat = 2
    static let meterBarSpacing: CGFloat = 2.5
    static let meterBarMinHeight: CGFloat = 4
    static let meterBarMaxHeight: CGFloat = 12
    static let meterSpeed = 4.2
    static let meterPhaseStep = 0.65
}
