import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import PianomanCore

/// Renders the notation view to a PNG without opening a window.
/// Useful for checking engraving changes from the command line.
@MainActor
enum SnapshotMode {
    static func runIfRequested() -> Bool {
        let arguments = CommandLine.arguments
        guard let flagIndex = arguments.firstIndex(of: "--snapshot"), flagIndex + 1 < arguments.count else {
            return false
        }
        let path = arguments[flagIndex + 1]

        var width: CGFloat = 900
        var cursor = 0
        var drillIndex = 0

        if let i = arguments.firstIndex(of: "--width"), i + 1 < arguments.count, let value = Double(arguments[i + 1]) {
            width = CGFloat(value)
        }
        if let i = arguments.firstIndex(of: "--cursor"), i + 1 < arguments.count, let value = Int(arguments[i + 1]) {
            cursor = value
        }
        if let i = arguments.firstIndex(of: "--drill"), i + 1 < arguments.count, let value = Int(arguments[i + 1]),
           DrillLibrary.all.indices.contains(value) {
            drillIndex = value
        }

        let drill = DrillLibrary.all[drillIndex]
        cursor = min(max(cursor, 0), max(drill.notes.count - 1, 0))

        let content = VStack(spacing: 18) {
            HStack(alignment: .lastTextBaseline) {
                Text(drill.title)
                    .font(.title2.weight(.semibold))
                Spacer()
                Text(drill.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(width: width)

            NotationSheet(drill: drill, cursorIndex: cursor, maxWidth: width)
        }
        .padding(28)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, .light)

        let renderer = ImageRenderer(content: content)
        renderer.scale = 2

        guard let image = renderer.cgImage else {
            fputs("snapshot: failed to render image\n", stderr)
            exit(1)
        }
        let url = URL(fileURLWithPath: path)
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            fputs("snapshot: cannot write \(path)\n", stderr)
            exit(1)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            fputs("snapshot: failed to finalize png\n", stderr)
            exit(1)
        }
        print("wrote \(path) (\(image.width)x\(image.height))")
        return true
    }
}
