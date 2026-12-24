import Combine
import SwiftUI
import PianomanCore

/// Holds the current drill and cursor position. A plain `ObservableObject`
/// (not `@State`-based) because the Command Line Tools SDK does not ship the
/// SwiftUI macro plugin.
@MainActor
final class SessionModel: ObservableObject {
    let drills = DrillLibrary.all

    @Published var drillIndex = 0 {
        didSet {
            guard drills.indices.contains(drillIndex) else { return }
            cursorIndex = drills[drillIndex].firstPlayableIndex ?? 0
        }
    }

    @Published var cursorIndex = 0

    var drill: Drill { drills[drillIndex] }

    func moveCursor(by delta: Int) {
        if let next = drill.stepIndex(from: cursorIndex, by: delta) {
            cursorIndex = next
        }
    }

    func resetCursor() {
        cursorIndex = drill.firstPlayableIndex ?? 0
    }
}

struct ContentView: View {
    @StateObject private var model = SessionModel()
    @FocusState private var isFocused: Bool

    private var drill: Drill { model.drill }

    var body: some View {
        VStack(spacing: 0) {
            topBar

            GeometryReader { geometry in
                let sheetWidth = min(max(geometry.size.width - 64, 360), 900)

                ScrollView {
                    VStack(spacing: 18) {
                        drillHeader(width: sheetWidth)
                        NotationSheet(drill: drill, cursorIndex: model.cursorIndex, maxWidth: sheetWidth)
                        controls(width: sheetWidth)
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(.leftArrow) {
            model.moveCursor(by: -1)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            model.moveCursor(by: 1)
            return .handled
        }
        .onAppear {
            model.resetCursor()
            isFocused = true
        }
        .onChange(of: model.drillIndex) { _, _ in
            isFocused = true
        }
    }

    private var topBar: some View {
        HStack(spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "pianokeys")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Color.accentColor)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Pianoman")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                    Text("Learn piano, one note at a time")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Picker("Drill", selection: $model.drillIndex) {
                ForEach(Array(model.drills.enumerated()), id: \.offset) { index, drill in
                    Text(drill.title).tag(index)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 300)
        }
        .padding(.horizontal, 32)
        .padding(.top, 20)
        .padding(.bottom, 12)
    }

    private func drillHeader(width: CGFloat) -> some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(drill.title)
                    .font(.title2.weight(.semibold))
                Text(drill.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 6) {
                chip(drill.clef.displayName)
                chip(drill.timeSignature.display)
            }
        }
        .frame(width: width)
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
    }

    private func controls(width: CGFloat) -> some View {
        let cursorIndex = model.cursorIndex
        let note = drill.notes.indices.contains(cursorIndex) ? drill.notes[cursorIndex] : nil
        let position = drill.playableNoteIndices.firstIndex(of: cursorIndex).map { $0 + 1 } ?? 0
        let playableCount = drill.playableNoteIndices.count

        return HStack(spacing: 12) {
            Button {
                model.moveCursor(by: -1)
            } label: {
                Label("Previous", systemImage: "chevron.left")
            }
            .disabled(drill.stepIndex(from: cursorIndex, by: -1) == nil)

            Button {
                model.moveCursor(by: 1)
            } label: {
                Label("Next", systemImage: "chevron.right")
            }
            .buttonStyle(.borderedProminent)
            .disabled(drill.stepIndex(from: cursorIndex, by: 1) == nil)

            Spacer()

            if let note, let pitch = note.note.pitch {
                HStack(spacing: 8) {
                    Text(pitch.displayName)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .monospaced()
                    Text("\(note.note.value.displayName) · \(position) of \(playableCount)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Text("Use ← → to step through")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(width: width)
        .padding(.top, 2)
    }
}
