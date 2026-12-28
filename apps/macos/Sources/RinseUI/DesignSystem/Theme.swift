import AppKit
import SwiftUI

/// 设计令牌：颜色、字体、字距、间距、圆角、阴影、线宽、不透明度与动效一处定义，视图里不直接写这些数值。
///
/// 方向：**A 纸 · 温润原生桌面器物**——整窗统一暖白纸底（`#F7F4EE`，同步自适应墨黑深色模式 `#16181A`），
/// 严格收束为「暖纸底 + 墨灰阶梯 + 单一海盐青水线」三层视觉语言，消除多色杂音与对半硬切；
/// 完整响应「增强对比度」「降低透明度」与「减弱动态效果」。
///
/// 命名：要么是角色（`surface`、`accent`），要么名字里的数字就是取值（`spacing12` 是 12 点）。
/// 只属于某一个视图的版面尺寸（列宽、面板宽度）不放这里，由那个视图自己命名。
enum Theme {
    // MARK: 中性色阶（A 纸暖白基准，自适应墨黑深色模式）

    /// 主窗口统一画布底色（清润暖纸白，与深色墨黑自适应）。
    static let background = Color(light: 0xF6F4EF, dark: 0x16181A)
    /// 卡片、档位激活滑块、列表与弹窗承载面（浅色提至纯白，自然靠明度差浮起）。
    static let surface = Color(light: 0xFFFFFF, dark: 0x1E2124)
    /// 统一画布延展面（取消 50/50 割裂拼色，保持整窗一体纸感）。
    static let paperSurface = Color(light: 0xF6F4EF, dark: 0x16181A)
    /// 顶栏透明延展底（与画布融为一体）。
    static let headerSurface = Color(light: 0xF6F4EF, dark: 0x16181A)
    /// 分段拨片底槽与次级凹槽。
    static let segmentedTrack = Color(light: 0xEAE5DB, dark: 0x24282C)
    /// 悬停态、选中行与进度条底槽。
    static let surfaceRaised = Color(light: 0xEAE5DB, dark: 0x24282C)
    /// 列表次级表头与内嵌分段面板的极浅纸面底色。
    static let surfaceSubtle = Color(light: 0xFAF8F4, dark: 0x23272B)
    /// 器物微线、分隔发丝线与次按钮描边。
    static let border = Color(light: 0xDDD7CA, dark: 0x2F343A)
    /// 卡片常规态极淡半透明微边。
    static let cardBorder = Color(light: 0x16181A, lightAlpha: 0.06, dark: 0xFFFFFF, darkAlpha: 0.08)
    /// 卡片悬停态微边。
    static let cardBorderHover = Color(light: 0x16181A, lightAlpha: 0.11, dark: 0xFFFFFF, darkAlpha: 0.14)
    /// 白瓷卡片内控件底槽、徽章与轻胶囊的清透中性底色（避免暖纸深米灰在纯白卡上显脏）。
    static let cardControlFill = Color(light: 0x16181A, lightAlpha: 0.045, dark: 0xFFFFFF, darkAlpha: 0.07)
    /// 全站列表行与高密度表格行统一悬停底色（白瓷卡片上的清透中性雾底，不遮盖体积微光条）。
    static let rowHoverFill = cardControlFill
    /// 白瓷卡片内选中态与悬停态的克制中性底色。
    static let cardControlHoverFill = Color(
        light: 0x16181A,
        lightAlpha: 0.075,
        dark: 0xFFFFFF,
        darkAlpha: 0.11
    )
    /// 白瓷卡片内可编辑输入框的清脆中性描边。
    static let inputBorder = Color(light: 0x16181A, lightAlpha: 0.12, dark: 0xFFFFFF, darkAlpha: 0.14)
    /// 系统开启「增强对比度」时的边框色。
    static let borderHighContrast = Color(light: 0x8C8578, dark: 0x6A717A)
    /// 表格行之间的分隔线：比「面」的描边再退一级。
    static let borderSubtle = border.opacity(0.65)
    /// 仅用于非文字图形（刻度线、图表参考虚线）。
    static let tick = Color(light: 0xCFC9BC, dark: 0x3D4249)
    /// 主标题、主角数字与核心指标（与 A 纸墨环 `#16181A` 同源）。
    static let textPrimary = Color(light: 0x16181A, dark: 0xF2EFE9)
    /// 正文、行标签与次要按钮文字。
    static let textSecondary = Color(light: 0x4E4A42, dark: 0xABA69D)
    /// 辅助说明、单位、时间戳与行内 `ⓘ` 图标（浅/深双外观均 ≥ WCAG AA 4.8:1）。
    static let textTertiary = Color(light: 0x68635A, dark: 0x8F8A80)
    /// 系统开启「增强对比度」时的三级文字色。
    static let textTertiaryHighContrast = Color(light: 0x36332E, dark: 0xD6D2C9)

    /// 适配系统「增强对比度（`ColorSchemeContrast.increased`）」的边框色。
    static func border(for contrast: ColorSchemeContrast) -> Color {
        contrast == .increased ? borderHighContrast : border
    }

    /// 适配系统「增强对比度」的输入框描边色。
    static func inputBorder(for contrast: ColorSchemeContrast) -> Color {
        contrast == .increased ? borderHighContrast : inputBorder
    }

    /// 适配增强对比度与悬停态的卡片描边。
    static func cardBorder(for contrast: ColorSchemeContrast, isHovered: Bool) -> Color {
        if contrast == .increased {
            return borderHighContrast
        }
        return isHovered ? cardBorderHover : cardBorder
    }

    /// 适配系统「增强对比度（`ColorSchemeContrast.increased`）」的三级文字色。
    static func textTertiary(for contrast: ColorSchemeContrast) -> Color {
        contrast == .increased ? textTertiaryHighContrast : textTertiary
    }

    // MARK: 强调色（唯一主色：海盐青，用于主按钮、品牌水线、存储主区与 CPU 曲线）

    static let accent = Color(light: 0x0F766E, dark: 0x76D6CE)
    /// 实心强调色按钮上的前景色。
    static let onAccent = Color(light: 0xFFFFFF, dark: 0x121517)
    /// 强调徽章与水线提示的极淡底色。
    static let accentSubtle = Color(light: 0xE2F2EF, dark: 0x19312F)
    /// 左侧导览卡片内选中项的柔润海盐青浅晕底色。
    static let railSelectedFill = Color(light: 0xEAF3F1, dark: 0x76D6CE, darkAlpha: 0.11)
    /// 存储条「可清除」区段清透浅水绿（呼应 A 纸图标 `#8FD9D3` 水线）。
    static let purgeableTint = Color(light: 0x8FD9D3, dark: 0x2B6F69)
    /// 内存最重段（App）深青墨，与海盐青同源不杂。
    static let memoryAppFill = Color(light: 0x1E4E5A, dark: 0x5BB6C2)
    /// Swap 温润石墨比例条填充，与内存单色阶梯保持同一色域。
    static let swapFill = Color(light: 0x5E5A52, dark: 0x9C978E)
    /// 键盘焦点外描边。
    static let focusRing = accent.opacity(0.65)

    // MARK: 空间透视专用语义色（四段构成与行内占比）

    /// 已扫描目录段：主海盐青。
    static let spaceCompositionScanned = accent
    /// 未扫描或受保护段：深暖灰。
    static let spaceCompositionUnscanned = spaceProtectedFill
    /// APFS 可清除空间段：浅暖灰。
    static let spaceCompositionPurgeable = spacePurgeableFill
    /// 真实可用空间段：极浅纸底，保留呼吸留白。
    static let spaceCompositionAvailable = spaceAvailableFill

    // MARK: 空间透视（四段构成条与目录占比条）

    /// 四段构成条中的未扫描或受保护空间：深暖灰。
    static let spaceProtectedFill = Color(light: 0x8D8273, dark: 0x706B63)
    /// 四段构成条中的 APFS 可清除空间：浅暖灰。
    static let spacePurgeableFill = Color(light: 0xCFC6B6, dark: 0x4B4742)
    /// 四段构成条中的真实可用空间：极浅纸底。
    static let spaceAvailableFill = Color(light: 0xEDE8DE, dark: 0x41474E)
    /// 空间列表行内占比微条宽度。
    static let spaceShareBarWidth: CGFloat = 76
    /// 空间列表行内占比微条高度。
    static let spaceShareBarHeight: CGFloat = 5
    /// 空间列表单行高度。
    static let spaceRowHeight: CGFloat = 52
    /// 空间右侧检查器卡片固定宽度。
    static let spaceInspectorWidth: CGFloat = 324
    /// 空间右侧检查器顶部缩略图区域高度。
    static let spaceInspectorPreviewHeight: CGFloat = 132
    /// 空间右侧检查器紧凑头部图标尺寸。
    static let spaceInspectorHeaderIconSize: CGFloat = 44
    /// 空间右侧检查器主要占用子项图标尺寸。
    static let spaceInspectorChildIconSize: CGFloat = 16
    /// 空间右侧检查器主要占用微条宽度。
    static let spaceInspectorMiniBarWidth: CGFloat = 56
    /// 空间右侧检查器底部行动按钮高度。
    static let spaceInspectorButtonHeight: CGFloat = 36
    /// 空间右侧检查器目录态 Finder 按钮最小宽度。
    static let spaceInspectorFinderMinWidth: CGFloat = 104
    /// 空间右侧检查器文件态 Finder 按钮最小宽度。
    static let spaceInspectorFileFinderMinWidth: CGFloat = 84
    /// 空间左卡头部目录小图标尺寸。
    static let spaceHeaderFolderIconSize: CGFloat = 18
    /// 空间右侧检查器主指标数字。
    static let fontInspectorHero = Font.system(size: 24, weight: .semibold)
    /// 空间构成条高度。
    static let spaceBarHeight: CGFloat = 8
    /// 图例圆点尺寸。
    static let spaceLegendDot: CGFloat = 6
    /// 空间列表的物理体积列宽。
    static let spaceSizeColumnWidth: CGFloat = 76
    /// 空间列表行的文件图标尺寸。
    static let spaceRowIconSize: CGFloat = 24
    /// 初始入口态快捷目录卡的圆形图标底托边长。
    static let spaceQuickIconSize: CGFloat = 32
    /// 扫描/查重计数 Bento 卡最小高度。
    static let spaceMetricCardMinHeight: CGFloat = 88
    /// 暂存二次确认弹窗宽度。
    static let spaceConfirmSheetWidth: CGFloat = 540
    /// 暂存二次确认清单最大高度。
    static let spaceConfirmListMaxHeight: CGFloat = 320
    /// 本地快照弹窗宽度。
    static let spaceSnapshotSheetWidth: CGFloat = 620
    /// 本地快照弹窗高度。
    static let spaceSnapshotSheetHeight: CGFloat = 520
    /// 空间诊断说明 Popover 宽度。
    static let spaceInsightPopoverWidth: CGFloat = 320
    /// 快照行最小高度。
    static let spaceSnapshotRowMinHeight: CGFloat = 58
    /// 复制快照命令后的反馈停留时长。
    static let spaceCopiedFeedbackNanoseconds: UInt64 = 1_200_000_000

    // MARK: 语义色（只用于风险等级、内存压力警告与错误）

    static let safe = Color(light: 0x157A4B, dark: 0x4ADE80)
    static let caution = Color(light: 0xB45309, dark: 0xF59E0B)
    static let danger = Color(light: 0xC23030, dark: 0xF87171)

    // MARK: 清透冷调水系数据可视化辅助色（与暖纸底拉开冷暖清透反差）

    /// 次级数据分段（如内存联动 / 内存进程条 / 网络上行），清透冷雾蓝。
    static let chartSecondary = Color(light: 0x5A8DEE, dark: 0x6EA8FE)
    /// 第三数据分段（如被压缩内存），柔和冷靛紫。
    static let chartTertiary = Color(light: 0x8E7CC3, dark: 0xA997E0)
    /// 可回收 / 文件缓存，浅冷灰。
    static let chartCache = Color(light: 0xD6DCE2, dark: 0x454D57)

    // MARK: 阴影（轻量大半径漫射悬浮层次）

    static let cardShadow = Color(light: 0x16181A, lightAlpha: 0.04, dark: 0x000000, darkAlpha: 0.28)
    static let cardShadowHover = Color(light: 0x16181A, lightAlpha: 0.08, dark: 0x000000, darkAlpha: 0.36)
    static let cardShadowRadius: CGFloat = 16
    static let cardShadowY: CGFloat = 6
    /// 悬浮白瓷浮层（历史抽屉、模型选择弹窗）的双层环境/抬升落影。
    static let popoverAmbientShadow = Color(
        light: 0x16181A,
        lightAlpha: 0.06,
        dark: 0x000000,
        darkAlpha: 0.28
    )
    static let popoverElevatedShadow = Color(
        light: 0x16181A,
        lightAlpha: 0.12,
        dark: 0x000000,
        darkAlpha: 0.44
    )
    static let popoverRowCornerRadius: CGFloat = radiusRow
    /// 主行动按钮的柔和浅青微光投影与顶缘高光。
    static let accentGlowOpacity = 0.20
    static let accentGlowRadius: CGFloat = 8
    static let accentGlowY: CGFloat = 3
    static let accentGlowHoverRadius: CGFloat = 10
    static let accentGlowHoverY: CGFloat = 4
    static let accentGlowPressedRadius: CGFloat = 2
    static let accentGlowPressedY: CGFloat = 1

    /// 全站行动按钮统一高度与最小宽度。
    static let buttonHeight: CGFloat = 32
    static let buttonHoverOpacity = 0.9
    static let buttonMinWidth: CGFloat = 68
    /// 白底次按钮的中性短落影。
    static let secondaryShadowRadius: CGFloat = 3
    static let secondaryShadowY: CGFloat = 1
    static let secondaryShadowHoverRadius: CGFloat = 5
    static let secondaryShadowHoverY: CGFloat = 2
    static let buttonGradientTopOpacity = 0.94
    static let buttonTopHighlightOpacity = 0.18
    static let topInnerHighlight = Color(hex: 0xFFFFFF, alpha: buttonTopHighlightOpacity)
    /// 存储条底槽顶部内阴影与液面水线高光。
    static let gaugeInnerShadowOpacity = 0.06
    static let gaugeInnerShadow = Color(hex: 0x000000, alpha: gaugeInnerShadowOpacity)
    static let waterlineHighlightWidth: CGFloat = 1.5
    static let waterlineHighlightOpacity = 0.65
    static let waterlineHighlight = Color(hex: 0xFFFFFF, alpha: waterlineHighlightOpacity)
    /// 边框与文本的轻量交互透明度。
    static let bannerBorderOpacity = 0.35
    /// CPU 波形面积图顶部渐变不透明度。
    static let trendFillTopOpacity = 0.18
    /// 分段滑块微投影与未选中项悬停微晕。
    static let segmentedShadowOpacity = 0.08
    static let segmentedShadowRadius: CGFloat = 4
    static let segmentedShadowY: CGFloat = 1.5
    static let segmentedThumbShadow = Color(
        light: 0x16181A,
        lightAlpha: 0.08,
        dark: 0x000000,
        darkAlpha: 0.34
    )
    static let segmentedHoverFill = Color(
        light: 0x16181A,
        lightAlpha: 0.045,
        dark: 0xFFFFFF,
        darkAlpha: 0.06
    )

    // MARK: 字体

    static let fontMicro = Font.system(size: 11, weight: .medium)
    static let fontMicroMono = Font.system(size: 11, weight: .regular, design: .monospaced)
    static let fontCaption = Font.system(size: 12, weight: .medium)
    static let fontCaptionMono = Font.system(size: 12, weight: .regular, design: .monospaced)
    static let fontBody = Font.system(size: 13, weight: .regular)
    static let fontBodyMedium = Font.system(size: 13, weight: .medium)
    static let fontCardTitle = Font.system(size: 14, weight: .semibold)
    static let fontCardIcon = Font.system(size: 16, weight: .medium)
    static let fontTitle = Font.system(size: 18, weight: .semibold)
    /// 三列指标卡主数字（内存 / CPU / Swap），一眼扫读。
    static let fontMetric = Font.system(size: 26, weight: .semibold)
    /// 展示级主角数字。一屏只允许一个。
    static let fontHero = Font.system(size: 44, weight: .semibold)
    /// 展示级主角数字后的单位后缀（如 GB），克制承托主角数字。
    static let fontHeroUnit = Font.system(size: 16, weight: .medium)
    /// 扫描结果页主角体积数字：紧凑摘要头的主角尺寸，比首页 `fontHero` 小一档，给下方工作台让位。
    static let fontScanHero = Font.system(size: 33, weight: .semibold, design: .rounded)
    /// 等宽读数与可回收高亮数值。
    static let fontReadout = Font.system(size: 14, weight: .medium, design: .monospaced)
    /// 空间扫描中态的等宽大号计时器。
    static let fontScanClock = Font.system(size: 24, weight: .medium, design: .monospaced)
    static let fontTableNumber = Font.system(size: 13, design: .monospaced)
    /// 主操作按钮上的字。
    static let fontAction = Font.system(size: 13, weight: .semibold)
    /// 顶栏返回按钮箭头图标。
    static let fontBackChevron = Font.system(size: 12, weight: .semibold)
    /// 复选框内的小对勾图标。
    static let fontCheckboxCheck = Font.system(size: 9, weight: .bold)
    /// 标签旁的小图标（ⓘ）。
    static let fontInlineIcon = Font.system(size: 11)
    /// 空态、出错说明上方的图标。
    static let fontMessageIcon = Font.system(size: 22)

    // MARK: 字距

    /// 顶栏的产品名。
    static let trackingWordmark: CGFloat = 3
    /// 展示级大数字紧致字距，强化海报级张力。
    static let trackingHero: CGFloat = -1.5
    /// 段落标签与栏目名。
    static let trackingLabel: CGFloat = 0.6

    // MARK: 间距（名字里的数字就是点数）

    static let spacing2: CGFloat = 2
    static let spacing4: CGFloat = 4
    static let spacing6: CGFloat = 6
    static let spacing8: CGFloat = 8
    static let spacing12: CGFloat = 12
    static let spacing16: CGFloat = 16
    static let spacing20: CGFloat = 20
    static let spacing24: CGFloat = 24
    static let spacing28: CGFloat = 28
    static let spacing32: CGFloat = 32

    // MARK: 圆角与线宽

    /// 首页主存储卡与指标卡的柔和圆角。
    static let radiusCard: CGFloat = 14
    /// 20pt 胶囊存储条圆角。
    static let radiusMediumGauge: CGFloat = 10
    /// 常规面板、分段控件这类「面」。
    static let radiusSurface: CGFloat = 10
    /// 侧栏导航、分组列表行与浮层菜单行的统一内缩圆角。
    static let radiusRow: CGFloat = 8
    /// 徽标、按钮这类小元素。
    static let radiusChip: CGFloat = 6
    /// 细微进度条、核心柱状条这类微图形。
    static let radiusMicro: CGFloat = 2
    /// 扫描结果页 8pt 分段构成段的圆角：取段高的一半，端头是完整半圆。
    static let radiusSegment: CGFloat = 4
    /// 扫描结果页构成段的段间缝隙：3pt，让色块切片在暖纸底上各自独立又不散开。
    static let spacingSegmentGap: CGFloat = 3
    /// 分段胶囊内边距。
    static let segmentedPadding: CGFloat = 3
    static let hairlineWidth: CGFloat = 1
    /// 所有主页面内容区（顶栏以下）的左右、底部外边距与最大可读宽度。
    static let pagePadding: CGFloat = spacing24
    /// 顶部内容内边距：扣除 52pt 顶栏内部留白，使视觉顶部外边距与 `pagePadding` 对齐。
    static let pageTopPadding: CGFloat = spacing16
    /// 并列卡片、双栏工作台与底部暂存栏的统一卡间缝隙。
    static let cardGap: CGFloat = spacing16
    static let pageMaxWidth: CGFloat = 1_180
    /// 原生设置窗的固定内容宽度。
    static let settingsWindowWidth: CGFloat = 560
    /// 菜单栏弹窗内容宽度。
    static let menuBarPopoverWidth: CGFloat = 288
    /// 完全磁盘访问权限引导页宽度。
    static let fdaGuideWidth: CGFloat = 520
    /// 应用内更新弹窗宽度。
    static let updateSheetWidth: CGFloat = 460
    /// 应用内更新说明滚动区域最大高度。
    static let updateReleaseNotesMaxHeight: CGFloat = 180
    /// 菜单栏待处理提示圆点直径。
    static let menuBarBadgeSize: CGFloat = 6
    /// 统一标题栏高度与非全屏交通灯安全内缩。
    static let chromeBarHeight: CGFloat = 52
    static let trafficLightInset: CGFloat = 84

    // MARK: 不透明度与动效

    /// 主操作按钮被按下时。
    static let pressedOpacity = 0.78
    /// 按钮按下时的轻盈物理回弹缩放。
    static let buttonPressedScale: CGFloat = 0.98
    /// 所有禁用控件的统一不透明度。
    static let disabledOpacity = 0.38
    /// 徽标的底与细描边：在语义色上取清淡通透的一层，常规与增强对比度下都保持可读性。
    static let tintFillOpacity = 0.12
    static let tintBorderOpacity = 0.24
    /// 悬停、按压与状态切换的短促缓出时长（秒）。
    static let transitionDuration = 0.16
    /// 实时数字 `.contentTransition(.numericText())` 的过渡时长（秒）。
    static let numericTransitionDuration = 0.25
    /// 扫描条微扫光周期（秒）。
    static let shimmerDuration = 1.4
    /// CPU 实时光点呼吸周期（秒）。
    static let pulseDuration = 1.6
    /// 卡片入场与水位条生长的柔和弹簧参数。
    static let springResponse = 0.40
    static let springDamping = 0.86

    // MARK: 悬浮轻提示（FloatingToast）

    /// 成功态轻提示：极淡海盐青陶瓷底与轻柔青微边。
    static let toastSuccessSurface = Color(light: 0xF2F8F7, dark: 0x192B29)
    static let toastSuccessBorder = Color(
        light: 0x0F766E,
        lightAlpha: 0.18,
        dark: 0x76D6CE,
        darkAlpha: 0.26
    )
    /// 中性态轻提示（取消 / 一般状态）：微暖纸雾底与淡墨微边。
    static let toastNeutralSurface = Color(light: 0xF7F5F0, dark: 0x24282C)
    static let toastNeutralBorder = Color(
        light: 0x16181A,
        lightAlpha: 0.10,
        dark: 0xFFFFFF,
        darkAlpha: 0.14
    )
    /// 异常态轻提示（失败驻留）：淡暖绯底与警示微边。
    static let toastDangerSurface = Color(light: 0xFDF3F3, dark: 0x2E1C1C)
    static let toastDangerBorder = Color(
        light: 0xC23030,
        lightAlpha: 0.22,
        dark: 0xF87171,
        darkAlpha: 0.30
    )
    /// 轻提示前景漫射落影（底部浮在白卡上用较深落影，顶栏暖纸底上用更清透的轻落影）。
    static let toastShadow = Color(light: 0x16181A, lightAlpha: 0.10, dark: 0x000000, darkAlpha: 0.40)
    static let toastShadowRadius: CGFloat = 14
    static let toastShadowY: CGFloat = 5
    static let toastTopShadow = Color(
        light: 0x16181A,
        lightAlpha: 0.06,
        dark: 0x000000,
        darkAlpha: 0.28
    )
    static let toastTopShadowRadius: CGFloat = 10
    static let toastTopShadowY: CGFloat = 3
    /// 轻提示胶囊高度、最大宽度、顶栏左右安全内缩与关闭按钮尺寸。
    static let toastMinHeight: CGFloat = 34
    static let toastMaxWidth: CGFloat = 480
    static let toastTopChromeHorizontalInset: CGFloat = 192
    static let toastCloseSize: CGFloat = 20
    /// 轻提示默认自动消失时长（秒）与悬停移出后宽限时长（秒）。
    static let toastSuccessDurationSeconds: Double = 4.0
    static let toastNeutralDurationSeconds: Double = 2.5
    static let toastHoverResumeSeconds: Double = 1.5

    /// 顶栏分段滑块切换的轻快丝滑弹簧参数。
    static let navSpringResponse = 0.22
    static let navSpringDamping = 0.88

    /// 顶栏导航滑块丝滑切换动效。
    static var navSpring: Animation {
        .spring(response: navSpringResponse, dampingFraction: navSpringDamping)
    }

    /// 页面内容切换时长（短促缓出，消除残影、闪烁与生硬感）。
    static let pageRevealDuration = 0.14
    /// Push / Back 导航切换时长（零回弹临界阻尼弹簧，与顶栏 `navSpring` 同频，适配 Z 轴微景深对焦）。
    static let pagePushDuration = 0.20

    /// 统一的柔和弹簧动效（无夸张弹跳）。
    static var gentleSpring: Animation {
        .spring(response: springResponse, dampingFraction: springDamping)
    }

    /// Push / Back 导航动效（临界阻尼弹簧，支持中途丝滑打断）。
    static func pagePushAnimation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(duration: pagePushDuration, bounce: 0.0)
    }

    /// 页面内容切换缓出动效（配合纯不透明底色 `.opacity` 过渡使用）。
    static func pageRevealAnimation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: pageRevealDuration)
    }

    /// 页面内容区纯透明过渡：无位移、不晃动顶栏；调用方需给子分支铺上不透明 `Theme.background` 以防重影与闪白。
    static func pageRevealTransition(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .identity : .opacity
    }

    /// 顶栏导航胶囊切态：无位移、无延迟淡出，与 52pt 标题栏严格同步。
    static func chromeRevealTransition(reduceMotion: Bool) -> AnyTransition {
        .identity
    }
}

extension Color {
    /// 由 `0xRRGGBB` 构造不透明的 sRGB 颜色。
    init(hex: UInt32, alpha: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }

    /// 构造自动跟随 macOS 浅色 / 深色系统外观的动态 sRGB 颜色。
    init(light: UInt32, lightAlpha: Double = 1.0, dark: UInt32, darkAlpha: Double = 1.0) {
        self.init(
            nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let hex = isDark ? dark : light
                let alpha = isDark ? darkAlpha : lightAlpha
                return NSColor(
                    srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
                    green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                    blue: CGFloat(hex & 0xFF) / 255.0,
                    alpha: CGFloat(alpha)
                )
            }
        )
    }
}
