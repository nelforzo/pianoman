import Combine
import Foundation
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers
import PianomanCore
import PianomanMedia

enum PracticeMode: String, CaseIterable, Identifiable {
    case step
    case tempo

    var id: String { rawValue }
    var title: String { self == .step ? "Step" : "Tempo" }
}

enum ScoreViewMode: String, CaseIterable, Identifiable {
    case staff
    case grand
    case lane

    var id: String { rawValue }
    var title: String {
        switch self {
        case .staff: "Staff"
        case .grand: "Grand"
        case .lane: "Lane"
        }
    }
}

enum TempoPhase: Equatable {
    case idle
    case countIn
    case running
    case finished

    var isActive: Bool { self == .countIn || self == .running }
}

struct ImportedPieceGroup: Identifiable {
    let id: String          // pieceID
    let title: String
    let rightIndex: Int?
    let leftIndex: Int?
    var primaryIndex: Int { rightIndex ?? leftIndex ?? 0 }
    var drillIndices: [Int] { [rightIndex, leftIndex].compactMap { $0 } }
}

struct TempoMessage: Equatable {
    let text: String
    let isError: Bool
    var wrongMidiNote: Int? = nil
}

enum SessionFeedback: Equatable {
    case none
    case correct(noteName: String)
    case partial(remaining: String)
    case wrong(playedMidi: Int, playedName: String, expectedMidi: Int, expectedName: String)
    case completed
}

/// Holds the drill, practice state (step or tempo mode), live input and audio.
/// A plain `ObservableObject` (not `@State`-based) because the Command Line
/// Tools SDK does not ship the SwiftUI macro plugin.
@MainActor
final class SessionModel: ObservableObject {
    let builtInChapters = DrillLibrary.chapters

    @Published private(set) var importedDrills: [Drill] = []
    @Published var isShowingImporter = false
    @Published var importError: String?

    var chapters: [DrillChapter] {
        var result = builtInChapters
        if !importedDrills.isEmpty {
            result.append(
                DrillChapter(
                    id: "imported",
                    number: 0,
                    title: "Imported music",
                    subtitle: "Your MusicXML files",
                    drills: importedDrills
                )
            )
        }
        return result
    }

    var drills: [Drill] { chapters.flatMap(\.drills) }

    @Published var drillIndex = 0 {
        didSet {
            guard drillIndex != oldValue, drills.indices.contains(drillIndex) else { return }
            resetPractice()
            stopTempo()
        }
    }

    @Published var practiceMode: PracticeMode = .step {
        didSet {
            guard practiceMode != oldValue else { return }
            stopPlayback()
            stopTempo()
            cancelTransientFeedback()
            feedback = .none
        }
    }

    @Published var viewMode: ScoreViewMode = .staff

    @Published var midiHandSplit: MIDIHandSplit = .automatic {
        didSet {
            guard midiHandSplit != oldValue else { return }
            UserDefaults.standard.set(Self.midiSplitPersistedValue(midiHandSplit), forKey: Self.midiSplitDefaultsKey)
            reloadImportedDrills()
        }
    }

    private static let midiSplitDefaultsKey = "Pianoman.midiHandSplit"

    private static func midiSplitPersistedValue(_ split: MIDIHandSplit) -> Int {
        switch split {
        case .automatic: 0
        case .pitch(let pitch): pitch
        }
    }

    private static func loadMIDIHandSplit() -> MIDIHandSplit {
        switch UserDefaults.standard.integer(forKey: midiSplitDefaultsKey) {
        case 48: .pitch(48)
        case 60: .pitch(60)
        case 72: .pitch(72)
        default: .automatic
        }
    }

    // Step mode
    @Published private(set) var cursorIndex = 0
    @Published private(set) var completed = false
    @Published private(set) var feedback: SessionFeedback = .none

    // Tempo mode
    @Published var tempoBPM: Double = 72 {
        didSet {
            let clamped = min(max(tempoBPM, 40), 160)
            if tempoBPM != clamped {
                tempoBPM = clamped
            }
        }
    }
    @Published var latencyTrimMs: Double = 0
    @Published private(set) var tempoPhase: TempoPhase = .idle
    @Published private(set) var tempoStatuses: [Int: TempoNoteStatus] = [:]
    @Published private(set) var tempoCursorNoteIndex: Int?
    @Published private(set) var tempoMessage: TempoMessage?
    @Published private(set) var tempoSummary: TempoSummary?

    // Playback (listening)
    @Published private(set) var isPlaying = false
    @Published private(set) var playbackCursorIndex: Int?
    /// When on and the current drill belongs to a multi-hand imported piece,
    /// Play/Listen plays every hand together. Off by default so Play only
    /// sounds the selected hand unless asked otherwise.
    @Published var playbackBothHands = false

    // Live input
    @Published private(set) var pressedNotes: Set<Int> = []
    @Published private(set) var lastEvent: NoteInputEvent?
    @Published private(set) var midiSources: [MIDIDevice] = []
    @Published private(set) var midiDestinations: [MIDIDevice] = []
    @Published private(set) var midiAvailable = false
    @Published private(set) var audioAvailable = true
    @Published private(set) var audioIssue: String?
    @Published private(set) var automaticLatency: TimeInterval = 0

    // Saved progress and imported music
    @Published private(set) var progress = PracticeProgress()
    private let progressStore = ProgressStore()
    private let importedStore = ImportedMusicStore()

    private var tempoDrillID: String?
    private var practice: StepPractice
    private var tempoPractice: TempoPractice?
    private var tempoTask: Task<Void, Never>?
    private var tempoMessageTask: Task<Void, Never>?
    private var playbackTask: Task<Void, Never>?
    private var playbackPlan: ScorePlayback?
    private var playbackStart: TimeInterval = 0
    private var playbackNextIndex = 0
    private struct ActivePlaybackNote {
        let midiNote: Int
        /// Elapsed time at which this event should be released.
        let endTime: TimeInterval
    }
    private var playbackActive: [String: ActivePlaybackNote] = [:]
    private var midiNotes: Set<Int> = []
    private var simulatorNotes: Set<Int> = []
    private let midi = MIDIService()
    private let sampler = PianoSampler()
    private var feedbackTask: Task<Void, Never>?

    init() {
        practice = StepPractice(drill: DrillLibrary.all[0])
        cursorIndex = practice.cursorIndex
        progress = progressStore.load()
        midiHandSplit = Self.loadMIDIHandSplit()
        importedDrills = importedStore.loadAll(midiOptions: MIDIImportOptions(handSplit: midiHandSplit))

        audioAvailable = sampler.ensureRunning()
        audioIssue = sampler.loadError
        automaticLatency = sampler.outputLatency

        midi.setEventHandler { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handle(event)
            }
        }
        midi.setDevicesHandler { [weak self] sources, destinations in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.midiSources = sources
                self.midiDestinations = destinations
                if sources.isEmpty {
                    self.midiNotes.removeAll()
                    self.pressedNotes = self.midiNotes.union(self.simulatorNotes)
                }
            }
        }
        midiAvailable = midi.start()

        applyDevLaunchArguments()
    }

    /// Dev-only launch flags (used for automated screenshots/checks):
    /// `--mode tempo`, `--bpm 100`, `--start-tempo`.
    private func applyDevLaunchArguments() {
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--mode"), index + 1 < args.count, args[index + 1] == "tempo" {
            practiceMode = .tempo
        }
        if let index = args.firstIndex(of: "--bpm"), index + 1 < args.count, let value = Double(args[index + 1]) {
            tempoBPM = value
        }
        if let index = args.firstIndex(of: "--view"), index + 1 < args.count {
            switch args[index + 1] {
            case "lane": viewMode = .lane
            case "grand": viewMode = .grand
            default: viewMode = .staff
            }
        }
        if args.contains("--start-tempo") {
            startTempo()
        }
        if let index = args.firstIndex(of: "--import"), index + 1 < args.count {
            importMusicXMLFiles([URL(fileURLWithPath: args[index + 1])])
        }
    }

    deinit {
        playbackTask?.cancel()
        midi.stop()
    }

    // MARK: - Derived state

    var drill: Drill { drills[drillIndex] }
    var currentNote: DrillNote? { practice.currentNote }
    var position: Int { practice.position }
    var playableCount: Int { practice.playableCount }
    var expectedMidiNote: Int? { practice.expectedMidiNote }

    /// All drills extracted from the same imported piece (e.g. right + left
    /// hand); just the current drill for built-in drills or single-staff files.
    var pieceDrills: [Drill] {
        guard let pieceID = drill.pieceID else { return [drill] }
        let siblings = drills.filter { $0.pieceID == pieceID }
        return siblings.isEmpty ? [drill] : siblings
    }

    var hasMultipleHands: Bool { pieceDrills.count > 1 }

    /// Right + left hand drills when the piece has both, for the grand-staff view.
    var grandStaffDrills: (right: Drill, left: Drill)? {
        let siblings = pieceDrills
        guard let right = siblings.first(where: { $0.hand == .right }),
              let left = siblings.first(where: { $0.hand == .left }) else {
            return nil
        }
        return (right, left)
    }

    var hasGrandStaff: Bool { grandStaffDrills != nil }

    /// Imported pieces grouped as one sidebar entry per piece (right/left hand
    /// drills are variants inside the piece, like a score with a hand filter).
    var importedPieceGroups: [ImportedPieceGroup] {
        var order: [String] = []
        var data: [String: (title: String, right: Int?, left: Int?)] = [:]
        for (index, drill) in drills.enumerated() {
            guard let pieceID = drill.pieceID else { continue }
            let baseTitle = drill.title.components(separatedBy: " — ").first ?? drill.title
            var entry = data[pieceID] ?? (baseTitle, nil, nil)
            if entry.title.isEmpty { entry.title = baseTitle }
            switch drill.hand {
            case .right:
                entry.right = index
            case .left:
                entry.left = index
            case nil:
                if entry.right == nil { entry.right = index }
            }
            data[pieceID] = entry
            if !order.contains(pieceID) { order.append(pieceID) }
        }
        return order.compactMap { id in
            guard let entry = data[id] else { return nil }
            return ImportedPieceGroup(id: id, title: entry.title, rightIndex: entry.right, leftIndex: entry.left)
        }
    }

    /// Row index the sidebar should highlight: for an imported piece any hand
    /// maps to the piece's single row.
    var sidebarSelectionIndex: Int {
        if let pieceID = drill.pieceID,
           let group = importedPieceGroups.first(where: { $0.id == pieceID }) {
            return group.primaryIndex
        }
        return drillIndex
    }

    func progressSummary(for group: ImportedPieceGroup) -> (completedHands: Int, totalHands: Int, bestTempo: Double?) {
        let entries = group.drillIndices.compactMap { index -> DrillProgress? in
            guard drills.indices.contains(index) else { return nil }
            return progress[drills[index].id]
        }
        let completed = entries.filter { $0.stepCompleted }.count
        let bestTempo = entries.compactMap { $0.tempoBestAccuracy }.max()
        return (completed, group.drillIndices.count, bestTempo)
    }

    var cursorState: PracticeCursorState {
        if completed { return .completed }
        if case .wrong = feedback { return .wrong }
        return .normal
    }

    var wrongNotes: Set<Int> {
        if practiceMode == .tempo {
            if let note = tempoMessage?.wrongMidiNote {
                return [note]
            }
            return []
        }
        if case .wrong(let playedMidi, _, _, _) = feedback {
            return [playedMidi]
        }
        return []
    }

    var countInBeats: Int {
        max(1, Int(drill.timeSignature.beatsPerMeasure.rounded()))
    }

    var effectiveLatency: TimeInterval {
        automaticLatency + latencyTrimMs / 1000.0
    }

    var tempoNextNoteName: String? {
        guard let index = tempoCursorNoteIndex,
              drill.notes.indices.contains(index) else { return nil }
        return drill.notes[index].note.pitch?.displayName
    }

    private func noteLabel(_ note: ScoreNote) -> String {
        note.pitches.map(\.displayName).joined(separator: " + ")
    }

    var inputStatusText: String {
        if midiSources.isEmpty {
            return midiAvailable ? "Keyboard simulator" : "Keyboard simulator (MIDI unavailable)"
        }
        return midiSources.map(\.name).joined(separator: ", ")
    }

    var hasMIDIInput: Bool { !midiSources.isEmpty }

    var outputStatusText: String? {
        guard !midiDestinations.isEmpty else { return nil }
        return "Echoing keys to \(midiDestinations.map(\.name).joined(separator: ", "))"
    }

    var lastNoteText: String? {
        guard let lastEvent else { return nil }
        return "\(lastEvent.pitch.displayName) · vel \(lastEvent.velocity)"
    }

    func drillProgress(for drill: Drill) -> DrillProgress? {
        progress[drill.id]
    }

    // MARK: - MusicXML import

    private var midiImportOptions: MIDIImportOptions {
        MIDIImportOptions(handSplit: midiHandSplit)
    }

    func importMusicXMLFiles(_ urls: [URL]) {
        var firstImportedID: String?
        var errors: [String] = []

        for url in urls {
            let didAccess = url.startAccessingSecurityScopedResource()
            defer {
                if didAccess { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let created = try importedStore.importFile(at: url, midiOptions: midiImportOptions)
                if firstImportedID == nil {
                    firstImportedID = created.first?.id
                }
            } catch {
                errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }

        reloadImportedDrills(selecting: firstImportedID)
        importError = errors.isEmpty ? nil : errors.joined(separator: "\n")
    }

    func deleteImportedPiece(_ group: ImportedPieceGroup) {
        let previousDrillID = drills.indices.contains(drillIndex) ? drills[drillIndex].id : nil
        let selectedWasDeleted = drill.pieceID == group.id
        let drillIDs = group.drillIndices.compactMap { index -> String? in
            drills.indices.contains(index) ? drills[index].id : nil
        }

        do {
            try importedStore.removeFiles(forPieceID: group.id, midiOptions: midiImportOptions)
        } catch {
            importError = "Could not delete \(group.title): \(error.localizedDescription)"
            return
        }

        for drillID in drillIDs {
            progress[drillID] = nil
        }
        progressStore.save(progress)

        stopPlayback()
        stopTempo()
        cancelTransientFeedback()
        importedDrills = importedStore.loadAll(midiOptions: midiImportOptions)

        let all = drills
        guard !all.isEmpty else { return }

        if !selectedWasDeleted,
           let previousDrillID,
           let index = all.firstIndex(where: { $0.id == previousDrillID }) {
            if index != drillIndex {
                drillIndex = index
            }
        } else {
            drillIndex = min(drillIndex, all.count - 1)
        }
        resetPractice()
    }

    /// Re-parses the imported library (e.g. after changing MIDI split options)
    /// and keeps the current selection when possible.
    private func reloadImportedDrills(selecting explicitID: String? = nil) {
        let previousID = drills.indices.contains(drillIndex) ? drills[drillIndex].id : nil
        importedDrills = importedStore.loadAll(midiOptions: midiImportOptions)

        let all = drills
        let targetID = explicitID ?? previousID
        if let targetID, let index = all.firstIndex(where: { $0.id == targetID }) {
            if index != drillIndex {
                drillIndex = index
            }
        } else if drillIndex >= all.count {
            drillIndex = max(all.count - 1, 0)
        }
        resetPractice()
        stopTempo()
    }

    private func recordStepCompletion(for drillID: String) {
        var entry = progress[drillID] ?? DrillProgress()
        entry.stepCompleted = true
        entry.lastPracticed = Date()
        progress[drillID] = entry
        progressStore.save(progress)
    }

    private func recordTempoResult(_ summary: TempoSummary, drillID: String) {
        var entry = progress[drillID] ?? DrillProgress()
        entry.lastPracticed = Date()
        if let oldAccuracy = entry.tempoBestAccuracy {
            if summary.accuracy > oldAccuracy + 1e-9 {
                entry.tempoBestAccuracy = summary.accuracy
                entry.tempoBestHits = summary.hits
                entry.tempoBestTotal = summary.totalNotes
            }
        } else {
            entry.tempoBestAccuracy = summary.accuracy
            entry.tempoBestHits = summary.hits
            entry.tempoBestTotal = summary.totalNotes
        }
        progress[drillID] = entry
        progressStore.save(progress)
    }

    // MARK: - Playback (listening)

    func togglePlayback() {
        if isPlaying {
            stopPlayback()
        } else {
            startPlayback()
        }
    }

    func startPlayback() {
        guard !isPlaying else { return }
        stopTempo()

        let playbackDrills = (playbackBothHands && hasMultipleHands) ? pieceDrills : [drill]
        let plan = ScorePlayback(drills: playbackDrills, bpm: tempoBPM, leadIn: 0.25)
        guard !plan.isEmpty else { return }

        cancelTransientFeedback()
        feedback = .none
        playbackPlan = plan
        playbackNextIndex = 0
        playbackActive = [:]
        playbackCursorIndex = plan.noteIndex(at: 0, forDrill: drill.id)
        playbackStart = CACurrentMediaTime()
        isPlaying = true

        playbackTask?.cancel()
        playbackTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.tickPlayback()
                try? await Task.sleep(for: .milliseconds(15))
            }
        }
    }

    func stopPlayback() {
        guard isPlaying || playbackTask != nil else { return }
        finishPlayback(completed: false)
    }

    private func tickPlayback() {
        guard let plan = playbackPlan, isPlaying else { return }
        let elapsed = CACurrentMediaTime() - playbackStart

        // Release finished events; only silence a pitch when no other active
        // event (e.g. the other hand) still holds it.
        let ending = playbackActive.filter { elapsed >= $0.value.endTime }
        if !ending.isEmpty {
            for (key, active) in ending {
                playbackActive.removeValue(forKey: key)
                let stillHeld = playbackActive.values.contains { $0.midiNote == active.midiNote }
                if !stillHeld {
                    sampler.noteOff(midiNote: active.midiNote)
                    midi.sendNoteOff(midiNote: active.midiNote)
                }
            }
        }

        // Trigger every note whose start time has arrived. Always re-articulate
        // if the same pitch is already sounding (e.g. repeated notes or overlap
        // between hands) so no note is silently swallowed.
        while playbackNextIndex < plan.notes.count,
              elapsed >= plan.notes[playbackNextIndex].startTime {
            let note = plan.notes[playbackNextIndex]
            playbackNextIndex += 1

            let key = "\(note.drillID)#\(note.noteIndex)#\(note.midiNote)"
            let alreadySounding = playbackActive.values.contains { $0.midiNote == note.midiNote }
            if alreadySounding {
                sampler.noteOff(midiNote: note.midiNote)
                midi.sendNoteOff(midiNote: note.midiNote)
            }
            sampler.noteOn(midiNote: note.midiNote, velocity: 88)
            midi.sendNoteOn(midiNote: note.midiNote, velocity: 88)
            playbackActive[key] = ActivePlaybackNote(
                midiNote: note.midiNote,
                endTime: note.startTime + note.duration
            )
        }

        // The cursor follows the displayed hand's line within the playback.
        let cursor = plan.noteIndex(at: elapsed, forDrill: drill.id)
        if playbackCursorIndex != cursor {
            playbackCursorIndex = cursor
        }

        if elapsed >= plan.totalDuration {
            finishPlayback(completed: true)
        }
    }

    private func finishPlayback(completed: Bool) {
        playbackTask?.cancel()
        playbackTask = nil
        for (_, active) in playbackActive {
            sampler.noteOff(midiNote: active.midiNote)
            midi.sendNoteOff(midiNote: active.midiNote)
        }
        playbackActive.removeAll()
        playbackPlan = nil
        isPlaying = false
        playbackCursorIndex = nil

        if completed, practiceMode == .step {
            practice.restart()
            syncFromPractice()
            cancelTransientFeedback()
            feedback = .none
        }
    }

    // MARK: - Step-mode controls

    func moveCursor(by delta: Int) {
        guard practiceMode == .step else { return }
        stopPlayback()
        practice.moveCursor(by: delta)
        syncFromPractice()
        cancelTransientFeedback()
        feedback = completed ? .completed : .none
    }

    func restart() {
        guard practiceMode == .step else { return }
        stopPlayback()
        practice.restart()
        syncFromPractice()
        cancelTransientFeedback()
        feedback = .none
    }

    func playHint() {
        guard practiceMode == .step, !isPlaying else { return }
        let midiNotes = practice.expectedMidiNotes
        guard !midiNotes.isEmpty else { return }
        for midiNote in midiNotes {
            sampler.playNote(midiNote: midiNote, velocity: 90, duration: 0.7)
            midi.sendNoteOn(midiNote: midiNote, velocity: 90)
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(0.7))
            for midiNote in midiNotes {
                self?.midi.sendNoteOff(midiNote: midiNote)
            }
        }
    }

    // MARK: - Tempo-mode controls

    func startTempo() {
        guard practiceMode == .tempo else { return }
        stopPlayback()
        stopTempo()

        let now = CACurrentMediaTime()
        let leadIn = 0.8
        let start = now + leadIn
        tempoDrillID = drill.id
        let session = TempoPractice(
            drill: drill,
            bpm: tempoBPM,
            startTime: start,
            tolerance: 0.22,
            latencyOffset: effectiveLatency,
            countInBeats: countInBeats
        )

        tempoPractice = session
        tempoStatuses = session.statusByNoteIndex
        tempoCursorNoteIndex = session.nextPendingTarget?.noteIndex
        tempoSummary = nil
        tempoMessage = nil
        tempoPhase = .countIn
        sampler.scheduleClicks(session.clicks, referenceNow: now)
        startTempoLoop()
    }

    func stopTempo() {
        tempoTask?.cancel()
        tempoTask = nil
        tempoMessageTask?.cancel()
        tempoMessageTask = nil
        sampler.stopClicks()
        tempoPractice = nil
        tempoDrillID = nil
        tempoStatuses = [:]
        tempoCursorNoteIndex = nil
        tempoMessage = nil
        tempoSummary = nil
        tempoPhase = .idle
    }

    private func startTempoLoop() {
        tempoTask?.cancel()
        tempoTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.tickTempo()
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
    }

    private func tickTempo() {
        guard var session = tempoPractice else { return }
        let now = CACurrentMediaTime()
        let changed = session.update(now: now)
        tempoPractice = session
        if changed {
            tempoStatuses = session.statusByNoteIndex
        }
        let next = session.nextPendingTarget?.noteIndex
        if next != tempoCursorNoteIndex {
            tempoCursorNoteIndex = next
        }

        if session.isComplete(at: now) {
            finishTempo(with: session)
        } else if now >= session.musicStartTime, tempoPhase == .countIn {
            tempoPhase = .running
        }
    }

    private func finishTempo(with session: TempoPractice) {
        tempoTask?.cancel()
        tempoTask = nil
        tempoMessageTask?.cancel()
        tempoMessageTask = nil
        sampler.stopClicks()
        tempoPractice = session
        tempoStatuses = session.statusByNoteIndex
        tempoCursorNoteIndex = nil
        tempoMessage = nil
        tempoSummary = session.summary
        tempoPhase = .finished
        recordTempoResult(session.summary, drillID: tempoDrillID ?? drill.id)
    }

    private func setTempoMessage(_ message: TempoMessage, clearAfter seconds: TimeInterval) {
        tempoMessageTask?.cancel()
        tempoMessage = message
        tempoMessageTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled else { return }
            if self.tempoMessage == message {
                self.tempoMessage = nil
            }
        }
    }

    // MARK: - Keyboard simulator

    func simulatorKeyDown(_ key: String) {
        guard let midiNote = KeyboardSimulator.midiNote(for: key) else { return }
        guard !simulatorNotes.contains(midiNote) else { return }
        midi.sendNoteOn(midiNote: midiNote, velocity: 96)
        handle(
            NoteInputEvent(
                kind: .noteOn,
                midiNote: midiNote,
                velocity: 96,
                source: .simulator,
                timestamp: Date().timeIntervalSinceReferenceDate
            )
        )
    }

    func simulatorKeyUp(_ key: String) {
        guard let midiNote = KeyboardSimulator.midiNote(for: key) else { return }
        guard simulatorNotes.contains(midiNote) else { return }
        midi.sendNoteOff(midiNote: midiNote)
        handle(
            NoteInputEvent(
                kind: .noteOff,
                midiNote: midiNote,
                velocity: 0,
                source: .simulator,
                timestamp: Date().timeIntervalSinceReferenceDate
            )
        )
    }

    // MARK: - Input handling and judging

    private func handle(_ event: NoteInputEvent) {
        var notes = event.source == .midi ? midiNotes : simulatorNotes
        switch event.kind {
        case .noteOn:
            notes.insert(event.midiNote)
        case .noteOff:
            notes.remove(event.midiNote)
        }
        if event.source == .midi {
            midiNotes = notes
        } else {
            simulatorNotes = notes
        }
        pressedNotes = midiNotes.union(simulatorNotes)

        // Simulated keys have no piano behind them, so the app sounds them.
        if event.source == .simulator {
            switch event.kind {
            case .noteOn:
                sampler.noteOn(midiNote: event.midiNote, velocity: event.velocity)
            case .noteOff:
                sampler.noteOff(midiNote: event.midiNote)
            }
        }

        if event.kind == .noteOn {
            lastEvent = event
        }
        guard event.kind == .noteOn, !isPlaying else { return }

        switch practiceMode {
        case .step:
            handleStep(event)
        case .tempo:
            handleTempo(event)
        }
    }

    private func handleStep(_ event: NoteInputEvent) {
        switch practice.handle(event) {
        case .ignored:
            break
        case .correct(let noteIndex, let finished):
            syncFromPractice()
            if finished {
                cancelTransientFeedback()
                feedback = .completed
                recordStepCompletion(for: drill.id)
            } else {
                let name = drill.notes.indices.contains(noteIndex)
                    ? noteLabel(drill.notes[noteIndex].note)
                    : event.pitch.displayName
                setTransientFeedback(.correct(noteName: name), clearAfter: 0.65)
            }
        case .chordProgress(_, let remaining):
            let names = remaining.map { Pitch.fromMIDI($0).displayName }.joined(separator: " + ")
            setTransientFeedback(.partial(remaining: names), clearAfter: 1.6)
        case .wrong(let played, let expected):
            setTransientFeedback(
                .wrong(
                    playedMidi: played,
                    playedName: Pitch.fromMIDI(played).displayName,
                    expectedMidi: expected,
                    expectedName: Pitch.fromMIDI(expected).displayName
                ),
                clearAfter: 1.6
            )
        }
    }

    private func handleTempo(_ event: NoteInputEvent) {
        guard tempoPhase.isActive, var session = tempoPractice else { return }
        let now = CACurrentMediaTime()
        let outcome = session.handle(event, at: now)
        tempoPractice = session
        tempoStatuses = session.statusByNoteIndex

        let next = session.nextPendingTarget?.noteIndex
        if next != tempoCursorNoteIndex {
            tempoCursorNoteIndex = next
        }

        switch outcome {
        case .ignored:
            break
        case .hit(_, let error):
            let ms = Int((error * 1000).rounded())
            let timing: String
            if abs(ms) < 15 {
                timing = "on time"
            } else if ms > 0 {
                timing = "+\(ms) ms late"
            } else {
                timing = "\(ms) ms early"
            }
            setTempoMessage(
                TempoMessage(text: "✓ \(event.pitch.displayName) — \(timing)", isError: false),
                clearAfter: 0.9
            )
        case .extra(let midi, _):
            setTempoMessage(
                TempoMessage(
                    text: "✗ Extra note: \(Pitch.fromMIDI(midi).displayName)",
                    isError: true,
                    wrongMidiNote: midi
                ),
                clearAfter: 1.1
            )
        }
    }

    private func syncFromPractice() {
        cursorIndex = practice.cursorIndex
        completed = practice.completed
    }

    private func resetPractice() {
        stopPlayback()
        cancelTransientFeedback()
        practice = StepPractice(drill: drill)
        syncFromPractice()
        feedback = .none
        if let defaultBPM = drill.defaultBPM {
            tempoBPM = min(max(defaultBPM.rounded(), 40), 160)
        }
    }

    private func setTransientFeedback(_ newFeedback: SessionFeedback, clearAfter seconds: TimeInterval) {
        feedbackTask?.cancel()
        feedback = newFeedback
        feedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled else { return }
            if self.feedback == newFeedback {
                self.feedback = .none
            }
        }
    }

    private func cancelTransientFeedback() {
        feedbackTask?.cancel()
        feedbackTask = nil
    }
}

struct ContentView: View {
    @StateObject private var model = SessionModel()
    @Environment(\.colorScheme) private var colorScheme

    private var drill: Drill { model.drill }

    private var activeCursorIndex: Int? {
        if model.isPlaying { return model.playbackCursorIndex }
        return model.practiceMode == .tempo ? model.tempoCursorNoteIndex : model.cursorIndex
    }

    private var activeCursorState: PracticeCursorState {
        if model.isPlaying || model.practiceMode == .tempo { return .normal }
        return model.cursorState
    }

    private var effectiveViewMode: ScoreViewMode {
        if model.viewMode == .grand {
            return model.hasGrandStaff ? .grand : .staff
        }
        return model.viewMode
    }

    private var viewOptions: [ScoreViewMode] {
        model.hasGrandStaff ? [.staff, .grand, .lane] : [.staff, .lane]
    }

    private var viewModeBinding: Binding<ScoreViewMode> {
        Binding(
            get: { effectiveViewMode },
            set: { newValue in model.viewMode = newValue }
        )
    }

    private func noteLabel(_ note: ScoreNote) -> String {
        note.pitches.map(\.displayName).joined(separator: " + ")
    }

    private var playbackStatusText: String {
        if let index = model.playbackCursorIndex,
           drill.notes.indices.contains(index),
           !drill.notes[index].note.isRest {
            return "▶ Playing \(noteLabel(drill.notes[index].note)) · \(Int(model.tempoBPM)) BPM"
        }
        return "▶ Playing…"
    }

    private var tempoNoteColors: [Int: Color] {
        guard model.practiceMode == .tempo else { return [:] }
        let good = colorScheme == .dark
            ? Color(red: 0.40, green: 0.85, blue: 0.52)
            : Color(red: 0.13, green: 0.60, blue: 0.29)
        let bad = colorScheme == .dark
            ? Color(red: 1.0, green: 0.42, blue: 0.38)
            : Color(red: 0.85, green: 0.20, blue: 0.18)

        var colors: [Int: Color] = [:]
        for (noteIndex, status) in model.tempoStatuses {
            switch status {
            case .hit:
                colors[noteIndex] = good
            case .missed:
                colors[noteIndex] = bad
            case .pending:
                break
            }
        }
        return colors
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 300)
        } detail: {
            detail
        }
        .fileImporter(
            isPresented: $model.isShowingImporter,
            allowedContentTypes: supportedImportTypes,
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                model.importMusicXMLFiles(urls)
            case .failure(let error):
                model.importError = error.localizedDescription
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pianomanImportScore)) { _ in
            model.isShowingImporter = true
        }
        .alert("Library error", isPresented: importErrorPresented) {
            Button("OK") { model.importError = nil }
        } message: {
            Text(model.importError ?? "")
        }
        .background(
            KeyboardMonitor(
                onKeyDown: { model.simulatorKeyDown($0) },
                onKeyUp: { model.simulatorKeyUp($0) },
                onArrow: { model.moveCursor(by: $0) },
                onSpace: { model.togglePlayback() }
            )
            .frame(width: 0, height: 0)
        )
    }

    private var supportedImportTypes: [UTType] {
        var types: [UTType] = [.xml]
        if let musicxml = UTType(filenameExtension: "musicxml") {
            types.append(musicxml)
        }
        if let mxl = UTType(filenameExtension: "mxl") {
            types.append(mxl)
        }
        if let mid = UTType(filenameExtension: "mid") {
            types.append(mid)
        }
        if let midi = UTType(filenameExtension: "midi") {
            types.append(midi)
        }
        return types
    }

    private var importErrorPresented: Binding<Bool> {
        Binding(
            get: { model.importError != nil },
            set: { newValue in
                if !newValue { model.importError = nil }
            }
        )
    }

    // MARK: - Sidebar

    private var drillSelection: Binding<Int?> {
        Binding(
            get: { model.sidebarSelectionIndex },
            set: { newValue in
                if let newValue, newValue != model.drillIndex {
                    model.drillIndex = newValue
                }
            }
        )
    }

    private var handSelectionBinding: Binding<DrillHand> {
        Binding(
            get: { model.drill.hand == .left ? .left : .right },
            set: { newHand in
                guard let target = model.pieceDrills.first(where: { $0.hand == newHand }),
                      let index = model.drills.firstIndex(where: { $0.id == target.id }),
                      index != model.drillIndex else { return }
                model.drillIndex = index
            }
        )
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "pianokeys")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.accentColor)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Pianoman")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    Text("Learn piano, one note at a time")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 10)

            List(selection: drillSelection) {
                ForEach(Array(model.builtInChapters.enumerated()), id: \.element.id) { _, chapter in
                    Section {
                        ForEach(chapter.drills) { item in
                            sidebarRow(item)
                        }
                    } header: {
                        Text("\(chapter.number) · \(chapter.title)")
                    }
                }

                if !model.importedPieceGroups.isEmpty {
                    Section("Imported music") {
                        ForEach(model.importedPieceGroups) { group in
                            importedPieceRow(group)
                        }
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Button {
                    model.isShowingImporter = true
                } label: {
                    Label("Import Score…", systemImage: "plus.circle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Import a MusicXML (.musicxml, .xml, .mxl) or MIDI (.mid, .midi) file")

                HStack(spacing: 6) {
                    Text("MIDI hands")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Picker("MIDI hands", selection: $model.midiHandSplit) {
                        Text("Auto").tag(MIDIHandSplit.automatic)
                        Text("Split at C3").tag(MIDIHandSplit.pitch(48))
                        Text("Split at C4").tag(MIDIHandSplit.pitch(60))
                        Text("Split at C5").tag(MIDIHandSplit.pitch(72))
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .frame(width: 112)
                    .help("How a single MIDI stream is split between hands. Changing this re-parses imported MIDI files.")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private func sidebarRow(_ item: Drill) -> some View {
        let index = model.drills.firstIndex(where: { $0.id == item.id }) ?? 0
        let entry = model.drillProgress(for: item)

        return HStack(spacing: 6) {
            Text(item.title)
                .font(.callout.weight(.medium))
                .lineLimit(1)

            Spacer(minLength: 4)

            if let accuracy = entry?.tempoBestAccuracy {
                Text("\(Int((accuracy * 100).rounded()))%")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            if entry?.stepCompleted == true {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .imageScale(.small)
            }
        }
        .tag(index)
        .help(item.detail)
    }

    private func importedPieceRow(_ group: ImportedPieceGroup) -> some View {
        let summary = model.progressSummary(for: group)
        let handNames = group.drillIndices.compactMap { index -> String? in
            guard model.drills.indices.contains(index) else { return nil }
            return model.drills[index].hand == .left ? "Left hand" : "Right hand"
        }.joined(separator: " · ")

        return HStack(spacing: 6) {
            Text(group.title)
                .font(.callout.weight(.medium))
                .lineLimit(1)

            Spacer(minLength: 4)

            if let accuracy = summary.bestTempo {
                Text("\(Int((accuracy * 100).rounded()))%")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            if summary.totalHands > 0, summary.completedHands == summary.totalHands {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .imageScale(.small)
            } else if summary.completedHands > 0 {
                Text("\(summary.completedHands)/\(summary.totalHands)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .tag(group.primaryIndex)
        .help(handNames.isEmpty ? group.title : "\(group.title) — \(handNames)")
        .contextMenu {
            Button("Delete from Library", role: .destructive) {
                model.deleteImportedPiece(group)
            }
        }
    }

    // MARK: - Detail

    private var detailTopBar: some View {
        HStack(spacing: 10) {
            Spacer()

            if model.hasMultipleHands {
                Picker("Hand", selection: handSelectionBinding) {
                    Text("Right hand").tag(DrillHand.right)
                    Text("Left hand").tag(DrillHand.left)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 190)
            }

            Picker("View", selection: viewModeBinding) {
                ForEach(viewOptions) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: model.hasGrandStaff ? 184 : 128)

            Picker("Mode", selection: $model.practiceMode) {
                ForEach(PracticeMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 150)
        }
        .padding(.horizontal, 32)
        .padding(.top, 14)
        .padding(.bottom, 2)
    }

    private var detail: some View {
        VStack(spacing: 0) {
            detailTopBar

            GeometryReader { geometry in
                let sheetWidth = max(geometry.size.width - 56, 360)

                VStack(spacing: 14) {
                    drillHeader(width: sheetWidth)

                        switch effectiveViewMode {
                        case .staff:
                            NotationSheet(
                                drill: drill,
                                cursorIndex: activeCursorIndex,
                                maxWidth: sheetWidth,
                                cursorState: activeCursorState,
                                noteColors: tempoNoteColors
                            )
                        case .lane:
                            NoteLaneSheet(
                                drill: drill,
                                cursorIndex: activeCursorIndex,
                                maxWidth: sheetWidth,
                                cursorState: activeCursorState,
                                noteColors: tempoNoteColors
                            )
                        case .grand:
                            if let pair = model.grandStaffDrills {
                                GrandStaffSheet(
                                    rightDrill: pair.right,
                                    leftDrill: pair.left,
                                    activeHand: model.drill.hand,
                                    cursorIndex: activeCursorIndex,
                                    maxWidth: sheetWidth,
                                    cursorState: activeCursorState,
                                    noteColors: tempoNoteColors
                                )
                            } else {
                                NotationSheet(
                                    drill: drill,
                                    cursorIndex: activeCursorIndex,
                                    maxWidth: sheetWidth,
                                    cursorState: activeCursorState,
                                    noteColors: tempoNoteColors
                                )
                            }
                        }
                    inputPanel(width: sheetWidth)

                    if model.practiceMode == .step {
                        controls(width: sheetWidth)
                    } else {
                        tempoControls(width: sheetWidth)
                    }
                }
                .padding(.top, 6)
                .padding(.bottom, 22)
                .frame(maxWidth: .infinity, alignment: .top)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func drillHeader(width: CGFloat) -> some View {
        let displayedTitle = model.hasMultipleHands
            ? (drill.title.components(separatedBy: " — ").first ?? drill.title)
            : drill.title

        return HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(displayedTitle)
                    .font(.title2.weight(.semibold))
                Text(drill.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 6) {
                chip(drill.clef.displayName)
                chip(drill.timeSignature.display)

                let entry = model.drillProgress(for: drill)
                if entry?.stepCompleted == true {
                    chip("Step ✓", tint: .green)
                }
                if let accuracy = entry?.tempoBestAccuracy {
                    chip("Tempo \(Int((accuracy * 100).rounded()))%")
                }
            }
        }
        .frame(width: width)
    }

    private func chip(_ text: String, tint: Color? = nil) -> some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(tint ?? Color.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill((tint ?? Color.primary).opacity(tint == nil ? 0.06 : 0.14)))
    }

    private func inputPanel(width: CGFloat) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(model.hasMIDIInput ? Color.green : Color.secondary.opacity(0.45))
                    .frame(width: 8, height: 8)

                Text("Input: \(model.inputStatusText)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                if let last = model.lastNoteText {
                    Text("· Last: \(last)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Spacer()

                if let audioIssue = model.audioIssue {
                    Text("Audio: \(audioIssue)")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                } else if let output = model.outputStatusText {
                    Text(output)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("Play with A W S E D F T G Y H U J K")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: width)

            PianoKeyboardView(
                pressedNotes: model.pressedNotes,
                wrongNotes: model.wrongNotes,
                width: min(width, 600)
            )
        }
        .padding(.top, 2)
    }

    private func controls(width: CGFloat) -> some View {
        let playbackIndex = model.isPlaying ? model.playbackCursorIndex : nil
        let note: DrillNote? = {
            if let playbackIndex, drill.notes.indices.contains(playbackIndex) {
                return drill.notes[playbackIndex]
            }
            return model.currentNote
        }()
        let position: Int = {
            if let playbackIndex,
               let pos = drill.playableNoteIndices.firstIndex(of: playbackIndex) {
                return pos + 1
            }
            return model.position
        }()
        let count = model.playableCount

        return HStack(alignment: .center, spacing: 12) {
            HStack(spacing: 8) {
                Button {
                    model.togglePlayback()
                } label: {
                    Label(
                        model.isPlaying ? "Stop" : "Play",
                        systemImage: model.isPlaying ? "stop.fill" : "play.fill"
                    )
                }
                .buttonStyle(.borderedProminent)
                .help("Play/Stop (Space) · listens at \(Int(model.tempoBPM)) BPM — change the speed in Tempo mode")

                if model.hasMultipleHands {
                    Toggle("Both hands", isOn: $model.playbackBothHands)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                        .font(.caption)
                        .help("Play both hands of this piece together; turn off to hear only the displayed hand")
                }

                Button {
                    model.playHint()
                } label: {
                    Label("Hear it", systemImage: "speaker.wave.2.fill")
                }
                .disabled(model.completed || model.expectedMidiNote == nil || model.isPlaying)

                Button {
                    model.restart()
                } label: {
                    Label("Restart", systemImage: "arrow.counterclockwise")
                }
            }

            Spacer()

            VStack(spacing: 2) {
                if let note, !note.note.isRest {
                    HStack(spacing: 8) {
                        Text(noteLabel(note.note))
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .monospaced()
                        Text("\(note.note.value.displayName) · \(position) of \(count)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                feedbackLine
            }

            Spacer()

            Text(model.completed ? "Space play · restart or pick another drill" : "Space play · ← → browse")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(width: width)
        .padding(.top, 2)
    }

    @ViewBuilder
    private var feedbackLine: some View {
        if model.isPlaying {
            Text(playbackStatusText)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
        } else {
            switch model.feedback {
            case .none:
                if let note = model.currentNote, !note.note.isRest {
                    Text("Play \(noteLabel(note.note)) to continue")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                } else {
                    Text(" ")
                        .font(.callout)
                }
            case .correct(let noteName):
                Text("✓ \(noteName) — correct")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.green)
            case .partial(let remaining):
                Text("Keep going — still need \(remaining)")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.orange)
            case .wrong(_, let playedName, _, let expectedName):
                Text("✗ Heard \(playedName) — play \(expectedName)")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.red)
            case .completed:
                Text("✓ Drill complete — nice work!")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.green)
            }
        }
    }

    // MARK: - Tempo mode controls

    private func tempoControls(width: CGFloat) -> some View {
        let active = model.tempoPhase.isActive

        return VStack(spacing: 10) {
            HStack(spacing: 12) {
                Button {
                    if active {
                        model.stopTempo()
                    } else {
                        model.startTempo()
                    }
                } label: {
                    Label(
                        active ? "Stop" : (model.tempoPhase == .finished ? "Play again" : "Start"),
                        systemImage: active ? "stop.fill" : "play.fill"
                    )
                }
                .buttonStyle(.borderedProminent)

                Button {
                    model.togglePlayback()
                } label: {
                    Label(
                        model.isPlaying ? "Stop" : "Listen",
                        systemImage: model.isPlaying ? "stop.fill" : "play.fill"
                    )
                }
                .disabled(active)
                .help("Listen (Space) · plays at \(Int(model.tempoBPM)) BPM")

                if model.hasMultipleHands {
                    Toggle("Both hands", isOn: $model.playbackBothHands)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                        .font(.caption)
                        .disabled(active)
                        .help("Play both hands of this piece together; turn off to hear only the displayed hand")
                }

                HStack(spacing: 6) {
                    Text("\(Int(model.tempoBPM)) BPM")
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()
                        .frame(width: 64, alignment: .leading)
                    Slider(value: $model.tempoBPM, in: 40...160, step: 1)
                        .frame(width: 115)
                }
                .disabled(active)

                Spacer()

                HStack(spacing: 6) {
                    Text("Latency trim \(signedMs(model.latencyTrimMs))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Stepper("", value: $model.latencyTrimMs, in: -150...150, step: 5)
                        .labelsHidden()
                }
                .disabled(active)
            }
            .frame(width: width)

            tempoStatusLine
                .multilineTextAlignment(.center)
                .frame(width: width)
        }
        .padding(.top, 2)
    }

    @ViewBuilder
    private var tempoStatusLine: some View {
        if model.isPlaying {
            Text(playbackStatusText)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
        } else {
            switch model.tempoPhase {
            case .idle:
                Text("Start for a \(model.countInBeats)-beat count-in at \(Int(model.tempoBPM)) BPM · latency \(signedMs(model.effectiveLatency * 1000))")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
            case .countIn:
                Text("Count-in… get ready")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.orange)
            case .running:
                if let message = model.tempoMessage {
                    Text(message.text)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(message.isError ? .red : .green)
                } else if let next = model.tempoNextNoteName {
                    Text("Play along — next: \(next)")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                } else {
                    Text("Play along")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            case .finished:
                if let summary = model.tempoSummary {
                    Text(summaryText(summary))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(summary.isPerfect ? .green : .primary)
                } else {
                    Text("Finished")
                }
            }
        }
    }

    private func summaryText(_ summary: TempoSummary) -> String {
        var parts: [String] = [
            "\(summary.hits) / \(summary.totalNotes) notes (\(Int((summary.accuracy * 100).rounded()))%)",
        ]
        if let meanAbsolute = summary.meanAbsoluteError {
            parts.append(String(format: "avg timing ±%.0f ms", meanAbsolute * 1000))
        }
        if let mean = summary.meanError, abs(mean) >= 0.005 {
            parts.append(mean > 0 ? "tends late" : "tends early")
        }
        if summary.extras > 0 {
            parts.append("\(summary.extras) extra")
        }
        if summary.missed > 0 {
            parts.append("\(summary.missed) missed")
        }
        return (summary.isPerfect ? "✓ " : "") + parts.joined(separator: " · ")
    }

    private func signedMs(_ ms: Double) -> String {
        let value = Int(ms.rounded())
        return value > 0 ? "+\(value) ms" : "\(value) ms"
    }
}
