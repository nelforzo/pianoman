import Foundation

/// Note-on/note-off message extracted from a MIDI 1.0 byte stream.
public struct MIDINoteMessage: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        case noteOn
        case noteOff
    }

    public let kind: Kind
    public let channel: Int
    public let note: Int
    public let velocity: Int

    public init(kind: Kind, channel: Int, note: Int, velocity: Int) {
        self.kind = kind
        self.channel = channel
        self.note = note
        self.velocity = velocity
    }
}

/// Incremental MIDI 1.0 byte-stream parser: keeps running status across
/// packets and emits note-on/note-off messages. Other channel messages
/// (control changes, pitch bend, etc.) are consumed and ignored for now.
public struct MIDIByteParser: Sendable {
    private var runningStatus: UInt8 = 0
    private var dataBytes: [UInt8] = []

    public init() {}

    public mutating func feed(_ bytes: some Sequence<UInt8>) -> [MIDINoteMessage] {
        var messages: [MIDINoteMessage] = []

        for byte in bytes {
            // Real-time messages (0xF8…0xFF) may appear anywhere and must not
            // disturb running status.
            if byte >= 0xF8 { continue }

            if byte & 0x80 != 0 {
                dataBytes.removeAll(keepingCapacity: true)
                if byte >= 0xF0 {
                    // System common / SysEx: not handled; running status is cancelled.
                    runningStatus = 0
                } else {
                    runningStatus = byte
                }
                continue
            }

            guard runningStatus != 0 else { continue }
            dataBytes.append(byte)

            let statusType = runningStatus & 0xF0
            let expectedDataCount = (statusType == 0xC0 || statusType == 0xD0) ? 1 : 2
            guard dataBytes.count >= expectedDataCount else { continue }

            let data1 = dataBytes[0]
            let data2 = expectedDataCount > 1 ? dataBytes[1] : 0
            dataBytes.removeAll(keepingCapacity: true)

            let channel = Int(runningStatus & 0x0F)
            switch statusType {
            case 0x80:
                messages.append(MIDINoteMessage(kind: .noteOff, channel: channel, note: Int(data1), velocity: Int(data2)))
            case 0x90:
                if data2 == 0 {
                    messages.append(MIDINoteMessage(kind: .noteOff, channel: channel, note: Int(data1), velocity: 0))
                } else {
                    messages.append(MIDINoteMessage(kind: .noteOn, channel: channel, note: Int(data1), velocity: Int(data2)))
                }
            default:
                break
            }
        }

        return messages
    }
}
