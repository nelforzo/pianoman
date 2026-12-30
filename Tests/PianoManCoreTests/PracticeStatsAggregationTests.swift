import Foundation
import Testing
@testable import PianoManCore

private func gmtCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    calendar.locale = Locale(identifier: "en_US_POSIX")
    return calendar
}

private func date(
    _ year: Int,
    _ month: Int,
    _ day: Int,
    _ hour: Int = 0,
    _ minute: Int = 0,
    calendar: Calendar
) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

private func session(
    start: Date,
    minutes: Double,
    instrument: PianoInstrument?,
    notes: Int
) -> PracticeSession {
    PracticeSession(
        startedAt: start,
        endedAt: start.addingTimeInterval(minutes * 60),
        activeSeconds: minutes * 60,
        instrument: instrument,
        notesPlayed: notes
    )
}

@Test func practiceAggregationBucketsAndSummary() {
    let calendar = gmtCalendar()
    let aggregator = PracticeStatsAggregator(calendar: calendar)
    let casio = PianoInstrument(
        uniqueID: 1,
        displayName: "CASIO USB-MIDI",
        manufacturer: "CASIO",
        model: "CDP-S110"
    )
    let yamaha = PianoInstrument(
        uniqueID: 2,
        displayName: "Yamaha",
        manufacturer: "Yamaha",
        model: "P-125"
    )

    // Crosses local midnight from Dec 28 into Dec 29.
    let crossMidnight = session(
        start: date(2026, 12, 28, 23, 50, calendar: calendar),
        minutes: 20,
        instrument: casio,
        notes: 50
    )
    let todayMorning = session(
        start: date(2026, 12, 29, 9, 0, calendar: calendar),
        minutes: 30,
        instrument: casio,
        notes: 100
    )
    let sunday = session(
        start: date(2026, 12, 27, 14, 0, calendar: calendar),
        minutes: 15,
        instrument: yamaha,
        notes: 20
    )
    let november = session(
        start: date(2026, 11, 15, 10, 0, calendar: calendar),
        minutes: 45,
        instrument: casio,
        notes: 200
    )
    let lastYear = session(
        start: date(2025, 6, 1, 10, 0, calendar: calendar),
        minutes: 60,
        instrument: casio,
        notes: 150
    )
    let sessions = [crossMidnight, todayMorning, sunday, november, lastYear]
    let now = date(2026, 12, 29, 12, 0, calendar: calendar)

    let summary = aggregator.summary(sessions: sessions, now: now)
    #expect(abs(summary.todayMinutes - 40) < 1e-6)
    #expect(abs(summary.weekMinutes - 50) < 1e-6) // A(20) + B(30) in week of Mon Dec 28
    #expect(abs(summary.monthMinutes - 65) < 1e-6) // C(15) + A(20) + B(30)
    #expect(abs(summary.yearMinutes - 110) < 1e-6) // + Nov 15
    #expect(abs(summary.totalMinutes - 170) < 1e-6) // + Jun 2025
    #expect(summary.totalSessions == 5)
    #expect(summary.totalNotes == 520)
    #expect(summary.currentStreakDays == 3) // Dec 27, 28, 29

    let daily = aggregator.dailyBuckets(sessions: sessions, days: 3, endingAt: now)
    #expect(daily.count == 3)
    #expect(abs(daily[0].minutes - 15) < 1e-6)
    #expect(abs(daily[1].minutes - 10) < 1e-6)
    #expect(abs(daily[2].minutes - 40) < 1e-6)
    #expect(daily[1].sessionCount == 1)
    #expect(daily[1].notesPlayed == 50)

    let weekly = aggregator.weeklyBuckets(sessions: sessions, weeks: 2, endingAt: now)
    #expect(weekly.count == 2)
    #expect(abs(weekly[0].minutes - 15) < 1e-6) // week of Mon Dec 21 (Sunday Dec 27)
    #expect(abs(weekly[1].minutes - 50) < 1e-6) // week of Mon Dec 28

    let monthly = aggregator.monthlyBuckets(sessions: sessions, months: 2, endingAt: now)
    #expect(monthly.count == 2)
    #expect(abs(monthly[0].minutes - 45) < 1e-6) // November
    #expect(abs(monthly[1].minutes - 65) < 1e-6) // December

    let yearly = aggregator.yearlyBuckets(sessions: sessions, years: 2, endingAt: now)
    #expect(yearly.count == 2)
    #expect(abs(yearly[0].minutes - 60) < 1e-6) // 2025
    #expect(abs(yearly[1].minutes - 110) < 1e-6) // 2026
}

@Test func practiceAggregationTimeOfDayAndInstruments() {
    let calendar = gmtCalendar()
    let aggregator = PracticeStatsAggregator(calendar: calendar)
    let casio = PianoInstrument(
        uniqueID: 1,
        displayName: "CASIO USB-MIDI",
        manufacturer: "CASIO",
        model: "CDP-S110"
    )
    let yamaha = PianoInstrument(
        uniqueID: 2,
        displayName: "Yamaha",
        manufacturer: "Yamaha",
        model: "P-125"
    )

    let sessions = [
        session(
            start: date(2026, 12, 28, 23, 50, calendar: calendar),
            minutes: 20,
            instrument: casio,
            notes: 50
        ),
        session(
            start: date(2026, 12, 29, 9, 0, calendar: calendar),
            minutes: 30,
            instrument: casio,
            notes: 100
        ),
        session(
            start: date(2026, 12, 27, 14, 0, calendar: calendar),
            minutes: 15,
            instrument: yamaha,
            notes: 20
        ),
        session(
            start: date(2026, 12, 29, 10, 0, calendar: calendar),
            minutes: 45,
            instrument: casio,
            notes: 200
        ),
    ]

    let hours = aggregator.timeOfDayBuckets(sessions: sessions)
    #expect(hours.count == 24)
    #expect(abs(hours[23].minutes - 10) < 1e-6)
    #expect(abs(hours[0].minutes - 10) < 1e-6)
    #expect(abs(hours[9].minutes - 30) < 1e-6)
    #expect(abs(hours[10].minutes - 45) < 1e-6)
    #expect(abs(hours[14].minutes - 15) < 1e-6)

    let instruments = aggregator.instrumentBuckets(sessions: sessions)
    #expect(instruments.count == 2)
    #expect(instruments[0].label == "CASIO CDP-S110")
    #expect(abs(instruments[0].minutes - 95) < 1e-6)
    #expect(instruments[0].notesPlayed == 350)
    #expect(instruments[0].sessionCount == 3)
    #expect(instruments[1].label == "Yamaha P-125")
    #expect(abs(instruments[1].minutes - 15) < 1e-6)
    #expect(instruments[1].notesPlayed == 20)
}

@Test func practiceAggregationHandlesEmptyAndSingleNoteSessions() {
    let calendar = gmtCalendar()
    let aggregator = PracticeStatsAggregator(calendar: calendar)
    let now = date(2026, 12, 29, 12, 0, calendar: calendar)
    let empty = aggregator.summary(sessions: [], now: now)
    #expect(empty.totalMinutes == 0)
    #expect(empty.currentStreakDays == 0)
    #expect(aggregator.timeOfDayBuckets(sessions: []).allSatisfy { $0.minutes == 0 })
    #expect(aggregator.instrumentBuckets(sessions: []).isEmpty)

    let singleNote = PracticeSession(
        startedAt: date(2026, 12, 29, 8, 0, calendar: calendar),
        endedAt: date(2026, 12, 29, 8, 0, calendar: calendar),
        activeSeconds: 0,
        instrument: nil,
        notesPlayed: 1
    )
    let summary = aggregator.summary(sessions: [singleNote], now: now)
    #expect(summary.currentStreakDays == 1)
    #expect(summary.totalSessions == 1)
    #expect(summary.totalNotes == 1)
    let instruments = aggregator.instrumentBuckets(sessions: [singleNote])
    #expect(instruments.map(\.label) == ["Unknown keyboard"])
}
