# Rinse UI 间距、布局与交互规范

适用于 `apps/macos/Sources/RinseUI/` 下全部界面组件与页面。
标有 **〔机检〕** 的规则由 `scripts/check-standards.sh` 自动拦截，标有 **〔评审〕** 的规则在代码评审时把关。

## 1. 页面外框唯一归属〔评审〕

- 一级页与二级子页的外边距统一由最外层页面容器挂 `.pageContentFrame()` 提供：
  - 顶部：`Theme.pageTopPadding`（16pt，配合 52pt 顶栏居中的 33pt 导航胶囊，视觉距顶栏约 24pt）
  - 左、右、底：`Theme.pagePadding`（24pt）
  - 最大内容宽度：`Theme.pageMaxWidth`（1180pt）
- 子页面与内部 `ScrollView` **不得**重复叠加页面级 `.padding(...)` 或 `maxWidth: Theme.pageMaxWidth` 包装，避免双重留白。
- 当页面包含需要保留左右投影的独立滚动卡片流（如重复文件页）时，可在外层撤掉水平 padding、在 `ScrollView` 内部补回 `.padding(.horizontal, Theme.pagePadding)`，但垂直方向必须严格裁剪在 24pt 边距之内。

## 2. 卡片网格与区块间距〔评审〕

- 同级浮卡之间的横向间距、纵向行距、主工作台双栏间距、底部暂存栏与主卡间距，一律固定使用 **`Theme.cardGap`（16pt）**，不再混用 `spacing12` 或 `spacing20`。
- 禁止使用私有魔数定义页面或卡片间距（如 `private static let pageInset: CGFloat = 24`），全部引用 `Theme.*` 令牌。

## 3. 纵向弹性 `Spacer` 约束〔评审〕

- **严禁**在内容区块之间放置弹性 `Spacer`（如 `storageHero` 与卡片区之间、上下两排卡片之间）。窗口拉高或卡片高度微调时，多处弹性 `Spacer` 会平分剩余空间，直接撑散 16pt 网格节奏。
- 整页纵向布局中，最多只允许在**底部页脚（铭牌）之前**保留 1 个 `Spacer(minLength: Theme.cardGap)` 用于将页脚托底；所有内容区块之间一律使用固定 `spacing`（`Theme.cardGap`）。

## 4. 列表与分割线语汇〔评审〕

全站只允许以下两套列表语汇，绝不混搭：

- **交互清单与导航行（方案 A）**：适用于目录入口、视角卡片、侧栏导航、应用列表、关联文件清单、空间结果、重复文件行与悬浮菜单。
  - **无行间分割线**，行与行之间靠 `Theme.spacing2` 留白分离。
  - 悬停与选中态统一通过 `.listRowBackground(...)` 呈现内缩圆角底块（`Theme.radiusChip` / `Theme.radiusRow` / `Theme.radiusSurface`），选中使用 `Theme.railSelectedFill`，悬停统一使用 `Theme.rowHoverFill`。
  - 卡片标题与行内图标左缘对齐（如卡片 8pt 外边距 + 标题/行内各 8pt 水平内边距 = 16pt 视觉左缘）。
- **高密度数据表格**：仅适用于带体积微光条的扫描明细表（`ScanResultRows`）、异常路径对照表（`ApplyProblemTable`）与顾问嵌入式提案表（`AdvisorResultView`）。
  - 保持全宽直角悬停（统一使用 `Theme.rowHoverFill`）+ 行底 `Hairline`，不混入圆角底块。
- **结构性 `Hairline`**：仅用于区分卡片顶栏/表头、列表本体、页脚等不同功能区块，不作为交互清单的行间分隔。

## 5. 可靠悬停检测〔机检〕

- macOS SwiftUI 原生 `.onHover` 在快速划过相邻行、嵌套悬停区、滚动或窗口失焦时容易丢失退出事件。
- 全项目**禁止**直接调用 SwiftUI 原生 `.onHover`，统一使用 `DesignSystem/ReliableHover.swift` 提供的 **`.onReliableHover`**。
- 多行列表与卡片组应将 `hoveredID` 提升至父容器单一托管，并在容器离场与数据源切换时清空，保证同一时刻最多只高亮一行；行级悬停背景不叠加 `.animation(..., value: isHovered)`。

## 6. 悬浮轻提示（FloatingToast）〔评审〕

- 瞬态操作结果（如缓存回收完成、子进程重置、取消操作）一律使用 `DesignSystem/FloatingToast.swift` 提供的 `.floatingToast(...)` 浮层展示，严禁插入主内容 `VStack` 流里顶动卡片。
- **落位规则**：二级子页（顶栏中央留空）默认使用 `.topChrome` 居中停靠在 52pt 顶栏正中，与一级页 `TopNavPill` 保持同一视觉锚点且对内容零遮挡；顶栏中央已被导航胶囊占用的一级页使用 `.bottom`。
- 视觉采用**浅色海盐青浅晕胶囊**（成功态 `Theme.toastSuccessSurface`，中性态 `Theme.toastNeutralSurface`，异常态 `Theme.toastDangerSurface`），紧贴内容宽度，单行精炼结论。
- 成功态默认 **4 秒**自动淡出、取消态 **2.5 秒**自动淡出；悬停时通过 `.onReliableHover` 暂停倒计时，移出后 1.5 秒关闭；**失败提示不自动消失**，保留手动关闭按钮。
