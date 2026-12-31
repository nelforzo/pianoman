import Combine
import Foundation
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers
import PianoManCore
import PianoManMedia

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

@MainActor
final class RenameState: ObservableObject {
    @Published var group: ImportedPieceGroup?
    @Published var text: String = ""
}

private struct SheetNoteRowLayout: Layout {
    var spacing: CGFloat
    var leadingFraction: CGFloat

    private func widths(for totalWidth: CGFloat) -> (CGFloat, CGFloat) {
        let available = max(totalWidth - spacing, 0)
        let leading = available * leadingFraction
        return (leading, available - leading)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let totalWidth = proposal.width ?? 0
        guard subviews.count == 2 else { return .zero }
        let (leadingWidth, trailingWidth) = widths(for: totalWidth)
        let leadingSize = subviews[0].sizeThatFits(ProposedViewSize(width: leadingWidth, height: nil))
        let trailingSize = subviews[1].sizeThatFits(ProposedViewSize(width: trailingWidth, height: nil))
        return CGSize(width: totalWidth, height: max(leadingSize.height, trailingSize.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let (leadingWidth, trailingWidth) = widths(for: bounds.width)
        subviews[0].place(
            at: CGPoint(x: bounds.minX, y: bounds.minY),
            proposal: ProposedViewSize(width: leadingWidth, height: nil)
        )
        subviews[1].place(
            at: CGPoint(x: bounds.minX + leadingWidth + spacing, y: bounds.minY),
            proposal: ProposedViewSize(width: trailingWidth, height: bounds.height)
        )
    }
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
            let all = drills
            let oldPieceID = all.indices.contains(oldValue) ? all[oldValue].pieceID : nil
            let newPieceID = all[drillIndex].pieceID
            let samePiece = oldPieceID != nil && oldPieceID == newPieceID
            resetPractice(preserveTempo: samePiece)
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

    /// `.grand` is the default; single-staff drills fall back to `.staff`.
    @Published var viewMode: ScoreViewMode = .grand
    @Published var showingStats = false

    @Published var midiHandSplit: MIDIHandSplit = .automatic {
        didSet {
            guard midiHandSplit != oldValue else { return }
            UserDefaults.standard.set(Self.midiSplitPersistedValue(midiHandSplit), forKey: Self.midiSplitDefaultsKey)
            reloadImportedDrills()
        }
    }

    /// 0 means Auto (start at 1/16, refine to 1/32 or 1/64 when needed).
    @Published var midiGrid: Double = 0 {
        didSet {
            guard midiGrid != oldValue else { return }
            UserDefaults.standard.set(midiGrid, forKey: Self.midiGridDefaultsKey)
            reloadImportedDrills()
        }
    }

    @Published var midiPickup: MIDIPickup = .automatic {
        didSet {
            guard midiPickup != oldValue else { return }
            UserDefaults.standard.set(Self.midiPickupPersistedValue(midiPickup), forKey: Self.midiPickupDefaultsKey)
            reloadImportedDrills()
        }
    }

    @Published var noteNameStyle: NoteNameStyle = .letters {
        didSet {
            guard noteNameStyle != oldValue else { return }
            UserDefaults.standard.set(noteNameStyle.rawValue, forKey: Self.noteNameStyleDefaultsKey)
        }
    }

    private static let midiSplitDefaultsKey = "PianoMan.midiHandSplit"
    private static let midiGridDefaultsKey = "PianoMan.midiGrid"
    private static let midiPickupDefaultsKey = "PianoMan.midiPickup"
    private static let noteNameStyleDefaultsKey = "PianoMan.noteNameStyle"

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

    private static func midiPickupPersistedValue(_ pickup: MIDIPickup) -> String {
        switch pickup {
        case .automatic: "auto"
        case .none: "none"
        case .beats(let beats): "beats:\(beats)"
        }
    }

    private static func loadMIDIPickup() -> MIDIPickup {
        guard let raw = UserDefaults.standard.string(forKey: midiPickupDefaultsKey) else {
            return .automatic
        }
        if raw == "none" { return .none }
        if raw.hasPrefix("beats:"), let beats = Double(raw.dropFirst("beats:".count)) {
            return .beats(beats)
        }
        return .automatic
    }

    private static func loadMIDIGrid() -> Double {
        guard let stored = UserDefaults.standard.object(forKey: midiGridDefaultsKey) as? Double else {
            return 0 // 0 = Auto
        }
        return [0, 0.5, 0.25, 0.125, 0.0625].contains(stored) ? stored : 0
    }

    private static func loadNoteNameStyle() -> NoteNameStyle {
        guard let raw = UserDefaults.standard.string(forKey: noteNameStyleDefaultsKey),
              let style = NoteNameStyle(rawValue: raw) else {
            return .letters
        }
        return style
    }

    // Step mode
    @Published private(set) var cursorIndex = 0
    @Published private(set) var completed = false
    @Published private(set) var feedback: SessionFeedback = .none

    // Tempo / BPM
    @Published var tempoBPM: Double = 72 {
        didSet {
            let clamped = min(max(tempoBPM, 30), 240)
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
    private static let importedTitleOverridesKey = "importedPieceTitleOverrides"
    private var importedTitleOverrides: [String: String] = [:]
    private let statsStore = PracticeStatsStore()
    @Published private(set) var statsSessions: [PracticeSession] = []
    private var statsCompletedSessions: [PracticeSession] = []
    private var statsTracker = PracticeSessionTracker(idleTimeout: 90)
    private var statsDirty = false
    private var statsTickTask: Task<Void, Never>?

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
    private let midi = MIDIService()
    private let sampler = PianoSampler()
    private var feedbackTask: Task<Void, Never>?

    init() {
        practice = StepPractice(drill: DrillLibrary.all[0])
        cursorIndex = practice.cursorIndex
        progress = progressStore.load()
        statsCompletedSessions = statsStore.load()
        statsSessions = statsCompletedSessions
        midiHandSplit = Self.loadMIDIHandSplit()
        midiGrid = Self.loadMIDIGrid()
        midiPickup = Self.loadMIDIPickup()
        noteNameStyle = Self.loadNoteNameStyle()
        importedTitleOverrides = (UserDefaults.standard.dictionary(forKey: Self.importedTitleOverridesKey) as? [String: String]) ?? [:]
        importedDrills = loadImportedDrills()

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
                    self.pressedNotes = []
                }
            }
        }
        midiAvailable = midi.start()

        statsTickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                self?.tickStats()
            }
        }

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
        statsTickTask?.cancel()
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
        return noteLabel(drill.notes[index].note)
    }

    func pitchName(_ midi: Int) -> String {
        Pitch.fromMIDI(midi).displayName(style: noteNameStyle)
    }

    func noteLabel(_ note: ScoreNote) -> String {
        note.pitches.map { $0.displayName(style: noteNameStyle) }.joined(separator: " + ")
    }

    var inputStatusText: String {
        if midiSources.isEmpty {
            return midiAvailable ? "No MIDI keyboard connected" : "No MIDI keyboard connected (MIDI unavailable)"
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
        return "\(lastEvent.pitch.displayName(style: noteNameStyle)) · vel \(lastEvent.velocity)"
    }

    func drillProgress(for drill: Drill) -> DrillProgress? {
        progress[drill.id]
    }

    // MARK: - MusicXML import

    private var midiImportOptions: MIDIImportOptions {
        if midiGrid == 0 {
            return MIDIImportOptions(
                handSplit: midiHandSplit,
                grid: 0.25,
                pickup: midiPickup,
                autoGrid: true
            )
        }
        return MIDIImportOptions(handSplit: midiHandSplit, grid: midiGrid, pickup: midiPickup)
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
        if importedTitleOverrides.removeValue(forKey: group.id) != nil {
            UserDefaults.standard.set(importedTitleOverrides, forKey: Self.importedTitleOverridesKey)
        }

        stopPlayback()
        stopTempo()
        cancelTransientFeedback()
        importedDrills = loadImportedDrills()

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

    /// Loads stored imports and applies any user-renamed titles.
    private func loadImportedDrills() -> [Drill] {
        let loaded = importedStore.loadAll(midiOptions: midiImportOptions)
        guard !importedTitleOverrides.isEmpty else { return loaded }
        return loaded.map { drill in
            guard let pieceID = drill.pieceID,
                  let override = importedTitleOverrides[pieceID], !override.isEmpty else {
                return drill
            }
            let parts = drill.title.components(separatedBy: " — ")
            let suffix = parts.count > 1 ? parts.dropFirst().joined(separator: " — ") : nil
            let newTitle = suffix.map { "\(override) — \($0)" } ?? override
            return Drill(
                id: drill.id,
                title: newTitle,
                detail: drill.detail,
                clef: drill.clef,
                keySignatureFifths: drill.keySignatureFifths,
                timeSignature: drill.timeSignature,
                measures: drill.notesByMeasure.map { $0.map(\.note) },
                pieceID: drill.pieceID,
                hand: drill.hand,
                defaultBPM: drill.defaultBPM,
                pickupBeats: drill.pickupBeats,
                importDiagnostics: drill.importDiagnostics
            )
        }
    }

    func renameImportedPiece(_ group: ImportedPieceGroup, to newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        importedTitleOverrides[group.id] = trimmed
        UserDefaults.standard.set(importedTitleOverrides, forKey: Self.importedTitleOverridesKey)
        importedDrills = loadImportedDrills()
    }

    /// Re-parses the imported library (e.g. after changing MIDI split options)
    /// and keeps the current selection when possible.
    private func reloadImportedDrills(selecting explicitID: String? = nil) {
        let previousID = drills.indices.contains(drillIndex) ? drills[drillIndex].id : nil
        importedDrills = loadImportedDrills()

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

    /// Resets the practice pointer to the first note (and stops listening or a
    /// timed run if one is active). Bound to the R shortcut.
    func resetPointer() {
        startPractice()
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

    // MARK: - Practice / timed-run controls

    /// Enters (or restarts) wait-for-me practice at the start of the drill.
    func startPractice() {
        stopPlayback()
        stopTempo()
        cancelTransientFeedback()
        if practiceMode != .step {
            practiceMode = .step
        }
        practice.restart()
        syncFromPractice()
        feedback = .none
    }

    /// Starts a timed run (count-in + metronome + timing score) or stops it.
    func toggleTimedRun() {
        if tempoPhase.isActive {
            stopTempo()
            practiceMode = .step
            return
        }
        stopPlayback()
        if practiceMode != .tempo {
            practiceMode = .tempo
        }
        startTempo()
    }

    func resetTempoToOriginal() {
        guard let defaultBPM = drill.defaultBPM else { return }
        tempoBPM = min(max(defaultBPM.rounded(), 30), 240)
    }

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

    // MARK: - Input handling and judging

    private func handle(_ event: NoteInputEvent) {
        switch event.kind {
        case .noteOn:
            midiNotes.insert(event.midiNote)
            if event.source == .midi {
                recordStatsNoteOn(event)
            }
        case .noteOff:
            midiNotes.remove(event.midiNote)
        }
        pressedNotes = midiNotes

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

    // MARK: - Practice statistics

    private func recordStatsNoteOn(_ event: NoteInputEvent) {
        let date = Date(timeIntervalSinceReferenceDate: event.timestamp)
        if let finished = statsTracker.recordNoteOn(at: date, instrument: event.instrument) {
            statsCompletedSessions.append(finished)
        }
        statsDirty = true
    }

    /// Called periodically from the background tick task and after idle
    /// finalization; saves completed sessions plus a snapshot of the active one.
    private func tickStats(now: Date = Date()) {
        if let finished = statsTracker.finalizeIfIdle(now: now) {
            statsCompletedSessions.append(finished)
            statsDirty = true
        }
        guard statsDirty else { return }
        flushStats()
    }

    /// Refresh the dashboard immediately (e.g. when opening Statistics).
    func refreshStatsNow() {
        tickStats(now: Date())
        statsSessions = currentStatsRecords()
    }

    private func currentStatsRecords() -> [PracticeSession] {
        var records = statsCompletedSessions
        if let current = statsTracker.current {
            if let index = records.firstIndex(where: { $0.id == current.id }) {
                records[index] = current
            } else {
                records.append(current)
            }
        }
        return records
    }

    private func flushStats() {
        let records = currentStatsRecords()
        statsStore.save(records)
        statsSessions = records
        statsDirty = false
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
                    : event.pitch.displayName(style: noteNameStyle)
                setTransientFeedback(.correct(noteName: name), clearAfter: 0.65)
            }
        case .chordProgress(_, let remaining):
            let names = remaining.map { pitchName($0) }.joined(separator: " + ")
            setTransientFeedback(.partial(remaining: names), clearAfter: 1.6)
        case .wrong(let played, let expected):
            setTransientFeedback(
                .wrong(
                    playedMidi: played,
                    playedName: pitchName(played),
                    expectedMidi: expected,
                    expectedName: pitchName(expected)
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
                TempoMessage(text: "✓ \(event.pitch.displayName(style: noteNameStyle)) — \(timing)", isError: false),
                clearAfter: 0.9
            )
        case .extra(let midi, _):
            setTempoMessage(
                TempoMessage(
                    text: "✗ Extra note: \(pitchName(midi))",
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

    private func resetPractice(preserveTempo: Bool = false) {
        stopPlayback()
        cancelTransientFeedback()
        if practiceMode != .step {
            practiceMode = .step
        }
        practice = StepPractice(drill: drill)
        syncFromPractice()
        feedback = .none
        if !preserveTempo, let defaultBPM = drill.defaultBPM {
            tempoBPM = min(max(defaultBPM.rounded(), 30), 240)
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
    @ObservedObject var model: SessionModel
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var renameState = RenameState()

    private var drill: Drill { model.drill }

    private var activeCursorIndex: Int? {
        if model.isPlaying { return model.playbackCursorIndex }
        if model.practiceMode == .tempo,
           model.tempoPhase != .idle,
           let index = model.tempoCursorNoteIndex {
            return index
        }
        return model.cursorIndex
    }

    private var activeCursorState: PracticeCursorState {
        if model.isPlaying || (model.practiceMode == .tempo && model.tempoPhase != .idle) {
            return .normal
        }
        return model.cursorState
    }

    private var effectiveViewMode: ScoreViewMode {
        if model.viewMode == .grand {
            return model.hasGrandStaff ? .grand : .staff
        }
        return model.viewMode
    }

    private var viewOptions: [ScoreViewMode] {
        model.hasGrandStaff ? [.staff, .grand] : [.staff]
    }

    private var viewModeBinding: Binding<ScoreViewMode> {
        Binding(
            get: { effectiveViewMode == .grand ? .grand : .staff },
            set: { newValue in model.viewMode = newValue }
        )
    }

    private func noteLabel(_ note: ScoreNote) -> String {
        model.noteLabel(note)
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
            if model.showingStats {
                StatisticsDashboard(sessions: model.statsSessions)
            } else {
                detail
            }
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
        .onReceive(NotificationCenter.default.publisher(for: .pianoManImportScore)) { _ in
            model.isShowingImporter = true
        }
        .alert("Library error", isPresented: importErrorPresented) {
            Button("OK") { model.importError = nil }
        } message: {
            Text(model.importError ?? "")
        }
        .alert("Rename Piece", isPresented: renamePresented) {
            TextField("Piece name", text: $renameState.text)
            Button("Cancel", role: .cancel) { renameState.group = nil }
            Button("Rename") {
                if let group = renameState.group {
                    model.renameImportedPiece(group, to: renameState.text)
                }
                renameState.group = nil
            }
        } message: {
            Text("Enter a new name for this imported piece.")
        }
        .background(
            KeyboardMonitor(
                onArrow: { if !model.showingStats { model.moveCursor(by: $0) } },
                onSpace: { if !model.showingStats { model.togglePlayback() } },
                onReset: { if !model.showingStats { model.resetPointer() } }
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

    private var renamePresented: Binding<Bool> {
        Binding(
            get: { renameState.group != nil },
            set: { newValue in
                if !newValue { renameState.group = nil }
            }
        )
    }

    // MARK: - Sidebar

    private var drillSelection: Binding<Int?> {
        Binding(
            get: { model.showingStats ? nil : model.sidebarSelectionIndex },
            set: { newValue in
                guard let newValue else { return }
                model.showingStats = false
                if newValue != model.drillIndex {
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
                    Text("Piano Man")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    Text("Learn piano, one note at a time")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 10)

            Button {
                model.showingStats = true
                model.refreshStatsNow()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chart.bar.xaxis")
                        .frame(width: 18)
                    Text("Statistics")
                        .font(.callout.weight(.medium))
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(model.showingStats ? Color.accentColor.opacity(0.16) : Color.clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.bottom, 6)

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
            Button("Rename…") {
                renameState.group = group
                renameState.text = group.title
            }
            Button("Delete from Library", role: .destructive) {
                model.deleteImportedPiece(group)
            }
        }
    }

    // MARK: - Detail

    private var detailTopBar: some View {
        HStack {
            Spacer()

            VStack(alignment: .trailing, spacing: 8) {
                if model.hasGrandStaff {
                    Picker("View", selection: viewModeBinding) {
                        ForEach(viewOptions) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 160)
                }

                if model.hasMultipleHands {
                    Picker("Practice hand", selection: handSelectionBinding) {
                        Text("Left hand").tag(DrillHand.left)
                        Text("Right hand").tag(DrillHand.right)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 190)
                    .help("Active practice hand. In Grand view the other hand stays visible as reference.")
                }
            }
        }
        .padding(.horizontal, 32)
        .padding(.top, 14)
        .padding(.bottom, 2)
    }

    private var detail: some View {
        VStack(spacing: 0) {
            detailTopBar

            GeometryReader { geometry in
                let sheetRowWidth = max(geometry.size.width - 56, 360)
                let rowSpacing: CGFloat = 16
                let available = max(sheetRowWidth - rowSpacing, 200)
                let sheetWidth = available * 0.8
                let noteWidth = available * 0.2

                VStack(spacing: 14) {
                    drillHeader(width: sheetRowWidth)

                    SheetNoteRowLayout(spacing: rowSpacing, leadingFraction: 0.8) {
                        Group {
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
                        }
                        .frame(width: sheetWidth)

                        noteDisplay(width: noteWidth)
                    }
                    .frame(width: sheetRowWidth)

                    inputPanel(width: sheetRowWidth)

                    transportControls(width: sheetRowWidth)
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
                if let diagnostics = drill.importDiagnostics {
                    Text(diagnostics.summary)
                        .font(.caption)
                        .foregroundStyle(diagnostics.warnings.isEmpty ? Color.secondary : Color.orange)
                        .lineLimit(2)
                        .help(diagnostics.warnings.isEmpty ? diagnostics.summary : diagnostics.warnings.joined(separator: "\n"))
                }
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
        return VStack(spacing: 12) {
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
                    Text("Connect a MIDI keyboard to play")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: width)

            PianoKeyboardView(
                pressedNotes: model.pressedNotes,
                wrongNotes: model.wrongNotes,
                noteNameStyle: model.noteNameStyle,
                width: width
            )
            .frame(width: width)
        }
        .padding(.top, 2)
    }

    private func noteDisplay(width: CGFloat) -> some View {
        let palette = NotationPalette(colorScheme: colorScheme)
        let wrongColor = practiceCursorColor(state: .wrong, palette: palette, colorScheme: colorScheme)
        let doneColor = practiceCursorColor(state: .completed, palette: palette, colorScheme: colorScheme)

        let activeIndex: Int? = {
            if model.isPlaying { return model.playbackCursorIndex }
            if model.practiceMode == .tempo, model.tempoPhase != .idle {
                return model.tempoCursorNoteIndex
            }
            return model.cursorIndex
        }()
        let activeNote: DrillNote? = activeIndex.flatMap { index in
            drill.notes.indices.contains(index) ? drill.notes[index] : nil
        }

        var caption = model.isPlaying ? "LISTENING" : "NEXT NOTE"
        var name = "—"
        var detail = ""
        var color: Color = .primary

        if case .wrong(_, let playedName, _, let expectedName) = model.feedback {
            caption = "YOU PLAYED"
            name = playedName
            detail = "Expected \(expectedName)"
            color = wrongColor
        } else if let wrongMidi = model.wrongNotes.first {
            caption = "YOU PLAYED"
            name = model.pitchName(wrongMidi)
            if let expected = activeNote {
                detail = "Expected \(noteLabel(expected.note))"
            }
            color = wrongColor
        } else if case .completed = model.feedback {
            caption = "COMPLETE"
            name = "✓"
            detail = "Drill complete"
            color = doneColor
        } else if let note = activeNote {
            if note.note.isRest {
                caption = model.isPlaying ? "LISTENING" : "NEXT"
                name = "Rest"
                detail = note.note.value.displayName
                color = .secondary
            } else {
                name = noteLabel(note.note)
                if model.isPlaying {
                    detail = note.note.value.displayName
                } else if let pos = drill.playableNoteIndices.firstIndex(of: note.index) {
                    detail = "\(note.note.value.displayName) · \(pos + 1) of \(model.playableCount)"
                } else {
                    detail = note.note.value.displayName
                }
            }
        }

        return VStack(spacing: 2) {
            Text(caption)
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(.secondary)
            Text(name)
                .font(.system(size: 42, weight: .bold, design: .rounded))
                .foregroundStyle(color)
                .minimumScaleFactor(0.35)
                .lineLimit(1)
            if !detail.isEmpty {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        )
    }

    private func transportControls(width: CGFloat) -> some View {
        let timedActive = model.tempoPhase.isActive
        let originalBPM = drill.defaultBPM
        let showsReset = originalBPM.map { abs($0.rounded() - model.tempoBPM) > 0.5 } ?? false

        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    model.togglePlayback()
                } label: {
                    Label(
                        model.isPlaying ? "Stop" : "Listen",
                        systemImage: model.isPlaying ? "stop.fill" : "play.fill"
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(timedActive)
                .help("Listen / Stop (Space) at \(Int(model.tempoBPM)) BPM")

                Button {
                    model.startPractice()
                } label: {
                    Label("Practice", systemImage: "hand.tap")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Wait-for-me practice: the cursor waits for each correct note")

                Button {
                    model.toggleTimedRun()
                } label: {
                    Label(
                        timedActive ? "Stop run" : "Timed run",
                        systemImage: timedActive ? "stop.fill" : "stopwatch"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Play along at the chosen BPM with count-in and timing feedback")

                if model.hasMultipleHands {
                    Toggle("Both hands", isOn: $model.playbackBothHands)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                        .font(.caption)
                        .disabled(timedActive)
                        .help("Play both hands together when listening; turn off to hear only the active hand")
                }

                Spacer(minLength: 8)

                HStack(spacing: 4) {
                    TextField("", value: $model.tempoBPM, format: .number.precision(.fractionLength(0)))
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .font(.callout.weight(.semibold).monospacedDigit())
                        .frame(width: 54)
                        .disabled(timedActive)
                        .help("Tempo in BPM (30–240)")
                    Stepper("Tempo", value: $model.tempoBPM, in: 30...240, step: 1)
                        .labelsHidden()
                        .controlSize(.small)
                        .disabled(timedActive)
                        .help("Increase or decrease BPM")
                    Text("BPM")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let originalBPM {
                        Button {
                            model.resetTempoToOriginal()
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                        }
                        .buttonStyle(.borderless)
                        .disabled(timedActive || !showsReset)
                        .help("Reset to original tempo ♩ = \(Int(originalBPM.rounded()))")
                    }
                }
            }
            .frame(width: width)

            if model.practiceMode == .step {
                practiceStatusRow(width: width)
            } else {
                tempoStatusRow(width: width)
            }
        }
        .padding(.top, 2)
    }

    private func practiceStatusRow(width: CGFloat) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Button {
                    model.restart()
                } label: {
                    Label("Restart", systemImage: "arrow.counterclockwise")
                }
                .controlSize(.small)

                Button {
                    model.playHint()
                } label: {
                    Label("Hear it", systemImage: "speaker.wave.2.fill")
                }
                .controlSize(.small)
                .disabled(model.completed || model.expectedMidiNote == nil || model.isPlaying)
            }

            Spacer()

            feedbackLine

            Spacer()

            Text("Space listen · R reset · ← → browse")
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

    private func tempoStatusRow(width: CGFloat) -> some View {
        let active = model.tempoPhase.isActive
        return HStack(spacing: 12) {
            tempoStatusLine
                .multilineTextAlignment(.leading)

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
                Text("Press Timed run for a \(model.countInBeats)-beat count-in at \(Int(model.tempoBPM)) BPM · latency \(signedMs(model.effectiveLatency * 1000))")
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
