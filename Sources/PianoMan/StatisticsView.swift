import Charts
import SwiftUI
import PianoManCore

enum StatsActivityRange: String, CaseIterable, Identifiable {
    case days = "Days"
    case weeks = "Weeks"
    case months = "Months"
    case years = "Years"

    var id: String { rawValue }
    var unit: Calendar.Component {
        switch self {
        case .days: .day
        case .weeks: .weekOfYear
        case .months: .month
        case .years: .year
        }
    }
    var tickCount: Int {
        switch self {
        case .days, .weeks, .months: 6
        case .years: 5
        }
    }
    var axisFormat: Date.FormatStyle {
        switch self {
        case .days, .weeks: .dateTime.month(.abbreviated).day()
        case .months: .dateTime.month(.abbreviated).year(.twoDigits)
        case .years: .dateTime.year()
        }
    }
    var rangeLabel: String {
        switch self {
        case .days: "Last 30 days"
        case .weeks: "Last 12 weeks"
        case .months: "Last 12 months"
        case .years: "Last 5 years"
        }
    }
}

@MainActor
final class StatisticsViewModel: ObservableObject {
    @Published var activityRange: StatsActivityRange = .days
}

/// Main-window statistics dashboard: summary cards, activity over time,
/// time-of-day distribution, and per-instrument breakdown.
struct StatisticsDashboard: View {
    let sessions: [PracticeSession]

    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var ui = StatisticsViewModel()

    private var activityRange: StatsActivityRange { ui.activityRange }

    var body: some View {
        let now = Date()
        let aggregator = PracticeStatsAggregator()
        let palette = NotationPalette(colorScheme: colorScheme)
        let summary = aggregator.summary(sessions: sessions, now: now)
        let activity = activityBuckets(aggregator: aggregator, now: now)
        let hours = aggregator.timeOfDayBuckets(sessions: sessions)
        let instruments = aggregator.instrumentBuckets(sessions: sessions)

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Statistics")
                        .font(.title.weight(.semibold))
                    Text("Active practice time from connected MIDI input")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                summaryGrid(summary, palette: palette)

                panel(
                    title: "Practice time",
                    subtitle: activityRange.rangeLabel,
                    trailing: {
                        Picker("Range", selection: $ui.activityRange) {
                            ForEach(StatsActivityRange.allCases) { range in
                                Text(range.rawValue).tag(range)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 250)
                    },
                    content: {
                        if activity.contains(where: { $0.minutes > 0 }) {
                            activityChart(activity, palette: palette)
                        } else {
                            emptyChartMessage("No practice recorded in this range yet.")
                        }
                    }
                )

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 340), spacing: 16)],
                    spacing: 16
                ) {
                    panel(title: "Time of day", subtitle: "Minutes practiced by local hour") {
                        if hours.contains(where: { $0.minutes > 0 }) {
                            timeOfDayChart(hours, palette: palette)
                        } else {
                            emptyChartMessage("Practice at different times to see your daily rhythm.")
                        }
                    }

                    panel(title: "By piano", subtitle: "Practice time per connected instrument") {
                        if instruments.isEmpty {
                            emptyChartMessage("Connect a MIDI piano and start playing to see it here.")
                        } else {
                            instrumentChart(instruments, palette: palette)
                        }
                    }
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Summary cards

    private func summaryGrid(_ summary: PracticeSummary, palette: NotationPalette) -> some View {
        let cards: [(String, String, String?)] = [
            ("Today", durationText(summary.todayMinutes), nil),
            ("This week", durationText(summary.weekMinutes), nil),
            ("This month", durationText(summary.monthMinutes), nil),
            ("This year", durationText(summary.yearMinutes), nil),
            (
                "Current streak",
                summary.currentStreakDays == 1 ? "1 day" : "\(summary.currentStreakDays) days",
                nil
            ),
            (
                "All time",
                durationText(summary.totalMinutes),
                "\(summary.totalSessions) sessions · \(summary.totalNotes) notes"
            ),
        ]

        return LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 140), spacing: 12)],
            spacing: 12
        ) {
            ForEach(Array(cards.enumerated()), id: \.offset) { _, card in
                VStack(alignment: .leading, spacing: 5) {
                    Text(card.0)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(card.1)
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(card.0 == "Current streak" ? palette.accent : .primary)
                    if let subtitle = card.2 {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(cardBackground)
            }
        }
    }

    // MARK: - Charts

    private func activityChart(_ buckets: [PracticePeriodBucket], palette: NotationPalette) -> some View {
        Chart(buckets) { bucket in
            BarMark(
                x: .value("Period", bucket.start, unit: activityRange.unit),
                y: .value("Minutes", bucket.minutes)
            )
            .foregroundStyle(palette.accent.gradient)
            .cornerRadius(3)
        }
        .chartYAxisLabel("min")
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: activityRange.tickCount)) { _ in
                AxisGridLine()
                AxisTick()
                AxisValueLabel(format: activityRange.axisFormat)
            }
        }
        .frame(height: 220)
    }

    private func timeOfDayChart(_ hours: [PracticeHourBucket], palette: NotationPalette) -> some View {
        Chart(hours) { bucket in
            BarMark(
                x: .value("Hour", bucket.hour),
                y: .value("Minutes", bucket.minutes)
            )
            .foregroundStyle(palette.accent.gradient)
            .cornerRadius(2)
        }
        .chartXScale(domain: 0...23)
        .chartXAxis {
            AxisMarks(values: [0, 3, 6, 9, 12, 15, 18, 21]) { value in
                AxisGridLine()
                AxisTick()
                AxisValueLabel {
                    if let hour = value.as(Int.self) {
                        Text(String(format: "%02d:00", hour))
                    }
                }
            }
        }
        .chartYAxisLabel("min")
        .frame(height: 210)
    }

    private func instrumentChart(
        _ instruments: [InstrumentPracticeBucket],
        palette: NotationPalette
    ) -> some View {
        VStack(spacing: 10) {
            Chart(instruments) { bucket in
                SectorMark(
                    angle: .value("Minutes", bucket.minutes),
                    innerRadius: .ratio(0.60),
                    angularInset: 1.5
                )
                .foregroundStyle(by: .value("Piano", bucket.label))
                .cornerRadius(4)
            }
            .chartLegend(position: .bottom, alignment: .center)
            .frame(height: 200)

            VStack(alignment: .leading, spacing: 4) {
                ForEach(instruments) { bucket in
                    HStack(spacing: 8) {
                        Text(bucket.label)
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                        Text(durationText(bucket.minutes))
                            .font(.caption.monospacedDigit())
                        Text("· \(bucket.notesPlayed) notes")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - Chrome helpers

    private func panel<Content: View, Trailing: View>(
        title: String,
        subtitle: String,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                trailing()
            }
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private func panel<Content: View>(
        title: String,
        subtitle: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        panel(title: title, subtitle: subtitle, trailing: { EmptyView() }, content: content)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.04))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }

    private func emptyChartMessage(_ message: String) -> some View {
        Text(message)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 140)
    }

    private func activityBuckets(
        aggregator: PracticeStatsAggregator,
        now: Date
    ) -> [PracticePeriodBucket] {
        switch activityRange {
        case .days:
            return aggregator.dailyBuckets(sessions: sessions, days: 30, endingAt: now)
        case .weeks:
            return aggregator.weeklyBuckets(sessions: sessions, weeks: 12, endingAt: now)
        case .months:
            return aggregator.monthlyBuckets(sessions: sessions, months: 12, endingAt: now)
        case .years:
            return aggregator.yearlyBuckets(sessions: sessions, years: 5, endingAt: now)
        }
    }

    private func durationText(_ minutes: Double) -> String {
        guard minutes > 0 else { return "0 min" }
        if minutes < 1 { return "<1 min" }
        if minutes >= 60 {
            let hours = Int(minutes / 60)
            let mins = Int((minutes - Double(hours) * 60).rounded())
            if mins == 0 { return "\(hours)h" }
            if mins == 60 { return "\(hours + 1)h" }
            return "\(hours)h \(mins)m"
        }
        if minutes < 10 {
            return String(format: "%.1f min", minutes)
        }
        return "\(Int(minutes.rounded())) min"
    }
}
