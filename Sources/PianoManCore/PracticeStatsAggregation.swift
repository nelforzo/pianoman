import Foundation

public struct PracticeSummary: Equatable, Sendable {
    public let todayMinutes: Double
    public let weekMinutes: Double
    public let monthMinutes: Double
    public let yearMinutes: Double
    public let totalMinutes: Double
    public let totalSessions: Int
    public let totalNotes: Int
    public let currentStreakDays: Int

    public init(
        todayMinutes: Double,
        weekMinutes: Double,
        monthMinutes: Double,
        yearMinutes: Double,
        totalMinutes: Double,
        totalSessions: Int,
        totalNotes: Int,
        currentStreakDays: Int
    ) {
        self.todayMinutes = todayMinutes
        self.weekMinutes = weekMinutes
        self.monthMinutes = monthMinutes
        self.yearMinutes = yearMinutes
        self.totalMinutes = totalMinutes
        self.totalSessions = totalSessions
        self.totalNotes = totalNotes
        self.currentStreakDays = currentStreakDays
    }
}

public struct PracticePeriodBucket: Equatable, Identifiable, Sendable {
    public let start: Date
    public let minutes: Double
    public let notesPlayed: Int
    public let sessionCount: Int
    public var id: Date { start }

    public init(start: Date, minutes: Double, notesPlayed: Int, sessionCount: Int) {
        self.start = start
        self.minutes = minutes
        self.notesPlayed = notesPlayed
        self.sessionCount = sessionCount
    }
}

public struct PracticeHourBucket: Equatable, Identifiable, Sendable {
    public let hour: Int
    public let minutes: Double
    public var id: Int { hour }

    public init(hour: Int, minutes: Double) {
        self.hour = hour
        self.minutes = minutes
    }
}

public struct InstrumentPracticeBucket: Equatable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let minutes: Double
    public let notesPlayed: Int
    public let sessionCount: Int

    public init(
        id: String,
        label: String,
        minutes: Double,
        notesPlayed: Int,
        sessionCount: Int
    ) {
        self.id = id
        self.label = label
        self.minutes = minutes
        self.notesPlayed = notesPlayed
        self.sessionCount = sessionCount
    }
}

/// Pure aggregation of practice sessions into the views used by the stats
/// dashboard. All day boundaries are local to `calendar` (local midnight).
/// Weeks start on Monday.
public struct PracticeStatsAggregator: Sendable {
    public let calendar: Calendar

    public init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    // MARK: - Period buckets

    public func dailyBuckets(
        sessions: [PracticeSession],
        days: Int,
        endingAt now: Date = Date()
    ) -> [PracticePeriodBucket] {
        let count = max(1, days)
        let today = calendar.startOfDay(for: now)
        let starts: [Date] = (0..<count).reversed().compactMap {
            calendar.date(byAdding: .day, value: -$0, to: today)
        }
        return bucketSeries(
            sessions: sessions,
            starts: starts,
            bucketFor: { self.calendar.startOfDay(for: $0) },
            nextBucket: { self.calendar.date(byAdding: .day, value: 1, to: $0) ?? $0.addingTimeInterval(86_400) }
        )
    }

    public func weeklyBuckets(
        sessions: [PracticeSession],
        weeks: Int,
        endingAt now: Date = Date()
    ) -> [PracticePeriodBucket] {
        let count = max(1, weeks)
        let thisWeek = startOfWeek(now)
        let starts: [Date] = (0..<count).reversed().compactMap {
            calendar.date(byAdding: .day, value: -7 * $0, to: thisWeek)
        }
        return bucketSeries(
            sessions: sessions,
            starts: starts,
            bucketFor: { self.startOfWeek($0) },
            nextBucket: { self.calendar.date(byAdding: .day, value: 7, to: $0) ?? $0.addingTimeInterval(7 * 86_400) }
        )
    }

    public func monthlyBuckets(
        sessions: [PracticeSession],
        months: Int,
        endingAt now: Date = Date()
    ) -> [PracticePeriodBucket] {
        let count = max(1, months)
        let thisMonth = startOfMonth(now)
        let starts: [Date] = (0..<count).reversed().compactMap {
            calendar.date(byAdding: .month, value: -$0, to: thisMonth)
        }
        return bucketSeries(
            sessions: sessions,
            starts: starts,
            bucketFor: { self.startOfMonth($0) },
            nextBucket: { self.calendar.date(byAdding: .month, value: 1, to: $0) ?? $0 }
        )
    }

    public func yearlyBuckets(
        sessions: [PracticeSession],
        years: Int,
        endingAt now: Date = Date()
    ) -> [PracticePeriodBucket] {
        let count = max(1, years)
        let thisYear = startOfYear(now)
        let starts: [Date] = (0..<count).reversed().compactMap {
            calendar.date(byAdding: .year, value: -$0, to: thisYear)
        }
        return bucketSeries(
            sessions: sessions,
            starts: starts,
            bucketFor: { self.startOfYear($0) },
            nextBucket: { self.calendar.date(byAdding: .year, value: 1, to: $0) ?? $0 }
        )
    }

    // MARK: - Time of day / instruments

    /// Minutes practiced in each local hour of day (0…23), splitting sessions
    /// that cross hour (or midnight) boundaries.
    public func timeOfDayBuckets(sessions: [PracticeSession]) -> [PracticeHourBucket] {
        var seconds = [Double](repeating: 0, count: 24)
        for session in sessions {
            let totalDuration = session.endedAt.timeIntervalSince(session.startedAt)
            if totalDuration <= 1e-6 {
                if session.activeSeconds > 0 {
                    let hour = calendar.component(.hour, from: session.startedAt)
                    seconds[min(max(hour, 0), 23)] += session.activeSeconds
                }
                continue
            }
            let rate = max(0, session.activeSeconds) / totalDuration
            var cursor = session.startedAt
            var iterations = 0
            while cursor < session.endedAt && iterations < 100_000 {
                iterations += 1
                let hourStart = calendar.dateInterval(of: .hour, for: cursor)?.start ?? cursor
                let hourEnd = calendar.date(byAdding: .hour, value: 1, to: hourStart) ?? session.endedAt
                let end = min(session.endedAt, hourEnd)
                if end > cursor {
                    let hour = calendar.component(.hour, from: cursor)
                    seconds[min(max(hour, 0), 23)] += end.timeIntervalSince(cursor) * rate
                }
                if end <= cursor { break }
                cursor = end
            }
        }
        return (0..<24).map { PracticeHourBucket(hour: $0, minutes: seconds[$0] / 60) }
    }

    public func instrumentBuckets(sessions: [PracticeSession]) -> [InstrumentPracticeBucket] {
        struct Accumulator {
            let key: String
            let label: String
            var seconds: Double
            var notes: Int
            var sessions: Int
        }
        var byKey: [String: Accumulator] = [:]
        for session in sessions {
            let label = session.instrument?.label ?? "Unknown keyboard"
            let key: String
            if let uniqueID = session.instrument?.uniqueID {
                key = "id:\(uniqueID)"
            } else {
                key = "name:\(label)"
            }
            var acc = byKey[key] ?? Accumulator(key: key, label: label, seconds: 0, notes: 0, sessions: 0)
            acc.seconds += max(0, session.activeSeconds)
            acc.notes += session.notesPlayed
            acc.sessions += 1
            byKey[key] = acc
        }

        let sorted = byKey.values.sorted { lhs, rhs in
            if abs(lhs.seconds - rhs.seconds) > 1e-9 { return lhs.seconds > rhs.seconds }
            return lhs.label.localizedCaseInsensitiveCompare(rhs.label) == .orderedAscending
        }

        var seenLabels: [String: Int] = [:]
        return sorted.map { item in
            let count = (seenLabels[item.label] ?? 0) + 1
            seenLabels[item.label] = count
            let label = count > 1 ? "\(item.label) (\(count))" : item.label
            return InstrumentPracticeBucket(
                id: item.key,
                label: label,
                minutes: item.seconds / 60,
                notesPlayed: item.notes,
                sessionCount: item.sessions
            )
        }
    }

    // MARK: - Summary

    public func summary(sessions: [PracticeSession], now: Date = Date()) -> PracticeSummary {
        let today = dailyBuckets(sessions: sessions, days: 1, endingAt: now).last?.minutes ?? 0
        let week = weeklyBuckets(sessions: sessions, weeks: 1, endingAt: now).last?.minutes ?? 0
        let month = monthlyBuckets(sessions: sessions, months: 1, endingAt: now).last?.minutes ?? 0
        let year = yearlyBuckets(sessions: sessions, years: 1, endingAt: now).last?.minutes ?? 0
        let totalMinutes = sessions.reduce(0) { $0 + max(0, $1.activeSeconds) } / 60
        let totalSessions = sessions.count
        let totalNotes = sessions.reduce(0) { $0 + max(0, $1.notesPlayed) }
        return PracticeSummary(
            todayMinutes: today,
            weekMinutes: week,
            monthMinutes: month,
            yearMinutes: year,
            totalMinutes: totalMinutes,
            totalSessions: totalSessions,
            totalNotes: totalNotes,
            currentStreakDays: currentStreakDays(sessions: sessions, now: now)
        )
    }

    // MARK: - Helpers

    private func bucketSeries(
        sessions: [PracticeSession],
        starts: [Date],
        bucketFor: (Date) -> Date,
        nextBucket: (Date) -> Date
    ) -> [PracticePeriodBucket] {
        guard let rangeStart = starts.first, let lastStart = starts.last else { return [] }
        let rangeEnd = nextBucket(lastStart)
        let startSet = Set(starts)
        var minutes: [Date: Double] = [:]
        var notes: [Date: Int] = [:]
        var sessionCounts: [Date: Int] = [:]

        for session in sessions {
            if session.startedAt >= rangeStart, session.startedAt < rangeEnd {
                let key = bucketFor(session.startedAt)
                if startSet.contains(key) {
                    notes[key, default: 0] += max(0, session.notesPlayed)
                    sessionCounts[key, default: 0] += 1
                }
            }

            let totalDuration = session.endedAt.timeIntervalSince(session.startedAt)
            if totalDuration <= 1e-6 {
                if session.activeSeconds > 0 {
                    let key = bucketFor(session.startedAt)
                    if startSet.contains(key) {
                        minutes[key, default: 0] += session.activeSeconds / 60
                    }
                }
                continue
            }

            let clampedStart = max(session.startedAt, rangeStart)
            let clampedEnd = min(session.endedAt, rangeEnd)
            guard clampedEnd > clampedStart else { continue }
            let rate = max(0, session.activeSeconds) / totalDuration
            var cursor = clampedStart
            var iterations = 0
            while cursor < clampedEnd && iterations < 100_000 {
                iterations += 1
                let key = bucketFor(cursor)
                let next = nextBucket(key)
                let end = min(clampedEnd, next)
                if end > cursor, startSet.contains(key) {
                    minutes[key, default: 0] += end.timeIntervalSince(cursor) * rate / 60
                }
                if end <= cursor { break }
                cursor = end
            }
        }

        return starts.map { start in
            PracticePeriodBucket(
                start: start,
                minutes: minutes[start] ?? 0,
                notesPlayed: notes[start] ?? 0,
                sessionCount: sessionCounts[start] ?? 0
            )
        }
    }

    private func startOfWeek(_ date: Date) -> Date {
        let day = calendar.startOfDay(for: date)
        // Gregorian weekday: 1 = Sunday … 7 = Saturday. Monday = 0 offset.
        let weekday = calendar.component(.weekday, from: day)
        let daysSinceMonday = (weekday + 5) % 7
        return calendar.date(byAdding: .day, value: -daysSinceMonday, to: day) ?? day
    }

    private func startOfMonth(_ date: Date) -> Date {
        let components = calendar.dateComponents([.year, .month], from: date)
        return calendar.date(from: components) ?? calendar.startOfDay(for: date)
    }

    private func startOfYear(_ date: Date) -> Date {
        let components = calendar.dateComponents([.year], from: date)
        return calendar.date(from: components) ?? calendar.startOfDay(for: date)
    }

    private func currentStreakDays(sessions: [PracticeSession], now: Date) -> Int {
        var activeDays: Set<Date> = []
        for session in sessions where session.notesPlayed > 0 || session.activeSeconds > 0 {
            let end = max(session.startedAt, session.endedAt)
            var cursor = session.startedAt
            var iterations = 0
            while cursor <= end && iterations < 100_000 {
                iterations += 1
                let day = calendar.startOfDay(for: cursor)
                activeDays.insert(day)
                guard let nextDay = calendar.date(byAdding: .day, value: 1, to: day), nextDay > cursor else {
                    break
                }
                cursor = nextDay
            }
        }

        let today = calendar.startOfDay(for: now)
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return 0 }
        var cursor = activeDays.contains(today) ? today : yesterday
        var streak = 0
        while activeDays.contains(cursor) {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return streak
    }
}
