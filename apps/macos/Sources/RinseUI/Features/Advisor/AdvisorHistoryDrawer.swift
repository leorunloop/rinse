import SwiftUI

/// 右上角悬停白瓷历史会话抽屉：无冗余标题栏，顶部复用 `SearchField`，按时间分组呈现本地历史会话。
struct AdvisorHistoryDrawer: View {
    private static let drawerWidth: CGFloat = 276
    private static let footerHeight: CGFloat = 38
    private static let footerFont = Font.system(size: 12.5, weight: .regular)
    private static let weekdaySymbols = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]

    private static let timeFormatter: DateFormatter = makeFormatter("HH:mm")
    private static let sameYearFormatter: DateFormatter = makeFormatter("M月d日")
    private static let fullDateFormatter: DateFormatter = makeFormatter("yyyy年M月d日")

    private static func makeFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = format
        return formatter
    }

    private enum TimeBucket: Int, CaseIterable, Identifiable {
        case today
        case lastSevenDays
        case earlier

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .today: "今天"
            case .lastSevenDays: "最近 7 天"
            case .earlier: "更早"
            }
        }
    }

    private struct SessionGroup: Identifiable {
        let bucket: TimeBucket
        let sessions: [AdvisorConversationSession]
        var id: Int { bucket.id }
    }

    /// 退出动画期间冻结的列表与高亮快照，确保单拍丝滑退场不跳变。
    private struct DismissSnapshot {
        let sessions: [AdvisorConversationSession]
        let activeSessionID: String?
    }

    @Bindable var advisor: AdvisorViewModel
    let onDismiss: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var searchText = ""
    @State private var hoveredSessionID: String?
    @State private var hoveredDeleteID: String?
    @State private var isClearHovered = false
    @State private var dismissSnapshot: DismissSnapshot?

    private var isDismissing: Bool { dismissSnapshot != nil }

    private var hasSearchKeyword: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var groupedSessions: [SessionGroup] {
        let sourceSessions = dismissSnapshot?.sessions ?? advisor.historySessions
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered: [AdvisorConversationSession] =
            if keyword.isEmpty {
                sourceSessions
            } else {
                sourceSessions.filter { session in
                    session.title.localizedCaseInsensitiveContains(keyword)
                        || session.messages.contains { $0.text.localizedCaseInsensitiveContains(keyword) }
                }
            }

        let calendar = Calendar.current
        let now = Date()
        let sevenDaysAgo = calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: now)) ?? now

        var buckets: [TimeBucket: [AdvisorConversationSession]] = [:]
        for session in filtered {
            let bucket: TimeBucket
            if calendar.isDateInToday(session.updatedAt) {
                bucket = .today
            } else if session.updatedAt >= sevenDaysAgo {
                bucket = .lastSevenDays
            } else {
                bucket = .earlier
            }
            buckets[bucket, default: []].append(session)
        }

        return TimeBucket.allCases.compactMap { bucket in
            guard let items = buckets[bucket], !items.isEmpty else { return nil }
            return SessionGroup(bucket: bucket, sessions: items)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SearchField(
                placeholder: "搜索历史记录…",
                text: $searchText,
                style: .roundedRect,
                clearLabel: "清除搜索词"
            )
            .padding(.horizontal, Theme.spacing8)
            .padding(.top, Theme.spacing8)
            .padding(.bottom, Theme.spacing6)

            if groupedSessions.isEmpty, hasSearchKeyword {
                emptySearchState
            } else {
                sessionList
            }

            Hairline(color: Theme.cardBorder)
            clearFooter
        }
        .frame(width: Self.drawerWidth)
        .frame(maxHeight: .infinity)
        .porcelainPopoverSurface()
        .onReliableHover { inside in
            guard !isDismissing else { return }
            if !inside {
                hoveredSessionID = nil
                hoveredDeleteID = nil
            }
        }
    }

    private var sessionList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(groupedSessions.enumerated()), id: \.element.id) { index, group in
                    VStack(alignment: .leading, spacing: 0) {
                        if index > 0 {
                            Rectangle()
                                .fill(Theme.cardBorder)
                                .frame(height: Theme.hairlineWidth)
                                .padding(.horizontal, Theme.spacing8)
                                .padding(.vertical, Theme.spacing8)
                        }

                        VStack(alignment: .leading, spacing: Theme.spacing4) {
                            Text(group.bucket.title)
                                .font(Theme.fontMicro)
                                .foregroundStyle(Theme.textTertiary(for: contrast))
                                .padding(.horizontal, Theme.spacing8)

                            VStack(alignment: .leading, spacing: Theme.spacing2) {
                                ForEach(group.sessions) { session in
                                    sessionRow(session)
                                        .transition(.opacity)
                                }
                            }
                        }
                    }
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, Theme.spacing8)
            .padding(.top, Theme.spacing6)
            .padding(.bottom, Theme.spacing12)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sessionRow(_ session: AdvisorConversationSession) -> some View {
        let activeID = dismissSnapshot?.activeSessionID ?? advisor.activeSessionID
        let isActive = activeID == session.id
        let isHovered = hoveredSessionID == session.id
        let isDeleteHovered = hoveredDeleteID == session.id

        return HStack(spacing: Theme.spacing8) {
            Button {
                guard !isDismissing else { return }
                dismissSnapshot = DismissSnapshot(
                    sessions: advisor.historySessions,
                    activeSessionID: advisor.activeSessionID
                )
                advisor.selectSession(session)
                onDismiss()
            } label: {
                VStack(alignment: .leading, spacing: Theme.spacing2) {
                    Text(session.title)
                        .font(isActive ? Theme.fontBodyMedium : Theme.fontBody)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text(subtitle(for: session))
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onReliableHover { hovering in
                guard !isDismissing else { return }
                if hovering, hoveredDeleteID == session.id {
                    hoveredDeleteID = nil
                }
            }

            ZStack {
                if isHovered {
                    Button {
                        handleDeleteSession(session.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(Theme.fontCaption)
                            .foregroundStyle(isDeleteHovered ? Theme.danger : Theme.textTertiary(for: contrast))
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("删除这条记录")
                    .accessibilityLabel("删除历史会话")
                    .onReliableHover { hovering in
                        guard !isDismissing else { return }
                        if hovering {
                            hoveredDeleteID = session.id
                        } else if hoveredDeleteID == session.id {
                            hoveredDeleteID = nil
                        }
                    }
                } else if isActive {
                    Image(systemName: "checkmark")
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.accent)
                }
            }
            .frame(width: 24, height: 24)
        }
        .padding(.horizontal, Theme.spacing8)
        .padding(.vertical, Theme.spacing6)
        .background(
            isHovered ? Theme.cardControlFill : Theme.cardControlFill.opacity(0),
            in: RoundedRectangle(cornerRadius: Theme.popoverRowCornerRadius, style: .continuous)
        )
        .contentShape(
            RoundedRectangle(cornerRadius: Theme.popoverRowCornerRadius, style: .continuous)
        )
        .onReliableHover { hovering in
            guard !isDismissing else { return }
            if hovering {
                hoveredSessionID = session.id
            } else if hoveredSessionID == session.id {
                hoveredSessionID = nil
                if hoveredDeleteID == session.id {
                    hoveredDeleteID = nil
                }
            }
        }
    }

    private func handleDeleteSession(_ id: String) {
        guard !isDismissing else { return }
        if advisor.historySessions.count <= 1 {
            dismissSnapshot = DismissSnapshot(
                sessions: advisor.historySessions,
                activeSessionID: advisor.activeSessionID
            )
            advisor.deleteSession(id: id)
            onDismiss()
        } else {
            hoveredSessionID = nil
            hoveredDeleteID = nil
            withAnimation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration)) {
                advisor.deleteSession(id: id)
            }
        }
    }

    private func handleClearHistory() {
        guard !isDismissing else { return }
        dismissSnapshot = DismissSnapshot(
            sessions: advisor.historySessions,
            activeSessionID: advisor.activeSessionID
        )
        advisor.clearHistory()
        onDismiss()
    }

    private var emptySearchState: some View {
        VStack {
            Spacer(minLength: 0)
            Text("未找到匹配的历史记录")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary(for: contrast))
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var clearFooter: some View {
        Button(action: handleClearHistory) {
            Text("清空历史记录")
                .font(Self.footerFont)
                .foregroundStyle(isClearHovered ? Theme.textPrimary : Theme.textSecondary)
                .frame(maxWidth: .infinity)
                .frame(height: Self.footerHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: isClearHovered
        )
        .onReliableHover { isClearHovered = $0 }
    }

    private func subtitle(for session: AdvisorConversationSession) -> String {
        if advisor.diagnosingSessionIDs.contains(session.id) {
            return "正在思考…"
        }
        let timeLabel = Self.relativeTimeLabel(for: session.updatedAt)
        let proposals = session.proposalCount
        return proposals > 0 ? "\(timeLabel) · \(proposals) 条建议" : timeLabel
    }

    private static func relativeTimeLabel(for date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            let elapsed = max(0, Int(now.timeIntervalSince(date)))
            if elapsed < 60 { return "刚刚" }
            if elapsed < 3_600 { return "\(elapsed / 60) 分钟前" }
            return timeFormatter.string(from: date)
        }
        if calendar.isDateInYesterday(date) { return "昨天" }
        let sevenDaysAgo = calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: now)) ?? now
        if date >= sevenDaysAgo {
            let weekday = calendar.component(.weekday, from: date)
            if weekday >= 1 && weekday <= weekdaySymbols.count {
                return weekdaySymbols[weekday - 1]
            }
        }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return (sameYear ? sameYearFormatter : fullDateFormatter).string(from: date)
    }
}
