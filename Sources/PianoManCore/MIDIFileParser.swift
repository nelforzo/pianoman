import Foundation

public enum MIDIImportError: Error, LocalizedError, Equatable {
    case unreadableFile(String)
    case invalidMIDI
    case unsupportedFormat(Int)
    case noNotes

    public var errorDescription: String? {
        switch self {
        case .unreadableFile(let name):
            "Could not read \(name)."
        case .invalidMIDI:
            "That file is not a valid MIDI file."
        case .unsupportedFormat(let format):
            "Unsupported MIDI file format (\(format)). SMF formats 0 and 1 are supported."
        case .noNotes:
            "No playable notes were found in the MIDI file."
        }
    }
}

public struct MIDINote: Equatable, Sendable {
    public let pitch: Int
    public let velocity: Int
    /// Absolute tick of note-on.
    public let startTick: Int
    /// Absolute tick of note-off.
    public let endTick: Int
    /// 0-based MIDI channel.
    public let channel: Int
    public let trackIndex: Int
}

public struct MIDIFileInfo: Equatable, Sendable {
    public let format: Int
    public let ticksPerQuarterNote: Int
    public let tracks: [[MIDINote]]
    public let trackNames: [String]
    /// First Set Tempo meta event, if present.
    public let tempoBPM: Double?
    /// First time signature meta event, if present.
    public let timeSignature: TimeSignature?
    /// First key signature meta event (number of sharps > 0, flats < 0), if present.
    public let keySignatureFifths: Int?

    public var notes: [MIDINote] { tracks.flatMap { $0 } }
}

/// Minimal Standard MIDI File parser (format 0 and 1): extracts note
/// on/off pairs, track names, tempo and time signature. Handles running
/// status, variable-length quantities, multi-byte deltas and sysex/meta events.
public enum MIDIFileParser {
    public static func parseFile(at url: URL) throws -> MIDIFileInfo {
        guard let data = try? Data(contentsOf: url) else {
            throw MIDIImportError.unreadableFile(url.lastPathComponent)
        }
        return try parse(data: data)
    }

    public static func parse(data: Data) throws -> MIDIFileInfo {
        var reader = Reader(bytes: [UInt8](data))

        guard try reader.readASCII(4) == "MThd" else {
            throw MIDIImportError.invalidMIDI
        }
        let headerLength = try reader.readUInt32()
        guard headerLength >= 6 else { throw MIDIImportError.invalidMIDI }
        let format = try reader.readUInt16()
        let trackCount = try reader.readUInt16()
        let division = try reader.readUInt16()
        if headerLength > 6 {
            try reader.skip(headerLength - 6)
        }

        guard format == 0 || format == 1 else {
            throw MIDIImportError.unsupportedFormat(format)
        }
        // SMPTE time division (top bit set) is not supported.
        guard division > 0, (division & 0x8000) == 0 else {
            throw MIDIImportError.unsupportedFormat(format)
        }
        let ppq = division

        var tracks: [[MIDINote]] = []
        var trackNames = [String](repeating: "", count: trackCount)
        var tempoBPM: Double?
        var timeSignature: TimeSignature?
        var keySignatureFifths: Int?

        while reader.remaining > 0 {
            guard let chunkType = try? reader.readASCII(4) else { break }
            let chunkLength = try reader.readUInt32()
            guard chunkLength >= 0, reader.remaining >= chunkLength else {
                throw MIDIImportError.invalidMIDI
            }
            let chunkEnd = reader.position + chunkLength

            guard chunkType == "MTrk" else {
                reader.position = chunkEnd
                continue
            }

            let trackIndex = tracks.count
            var notes: [MIDINote] = []
            var tick = 0
            var runningStatus: UInt8 = 0
            var active: [Int: (startTick: Int, velocity: Int)] = [:]
            var localName: String?

            while reader.position < chunkEnd {
                tick += try reader.readVarLen()
                guard reader.position < chunkEnd else { break }
                let first = try reader.readByte()

                var status: UInt8
                var firstData: UInt8?

                if first & 0x80 != 0 {
                    status = first
                    if status < 0xF0 {
                        runningStatus = status
                    }
                } else {
                    guard runningStatus != 0 else { throw MIDIImportError.invalidMIDI }
                    status = runningStatus
                    firstData = first
                }

                // Meta event
                if status == 0xFF {
                    let metaType = try reader.readByte()
                    let length = try reader.readVarLen()
                    let metaData = try reader.readBytes(length)
                    switch metaType {
                    case 0x51:
                        if metaData.count >= 3, tempoBPM == nil {
                            let microseconds = (Int(metaData[0]) << 16) | (Int(metaData[1]) << 8) | Int(metaData[2])
                            if microseconds > 0 {
                                tempoBPM = 60_000_000.0 / Double(microseconds)
                            }
                        }
                    case 0x58:
                        if metaData.count >= 2, timeSignature == nil {
                            let numerator = Int(metaData[0])
                            let denominator = 1 << Int(metaData[1])
                            if numerator > 0 {
                                timeSignature = TimeSignature(beats: numerator, beatUnit: denominator)
                            }
                        }
                    case 0x59:
                        if metaData.count >= 2, keySignatureFifths == nil {
                            let signedFifths = Int(Int8(bitPattern: metaData[0]))
                            if (-7...7).contains(signedFifths) {
                                keySignatureFifths = signedFifths
                            }
                        }
                    case 0x03:
                        if localName == nil {
                            localName = String(data: Data(metaData), encoding: .utf8)
                                ?? String(data: Data(metaData), encoding: .isoLatin1)
                        }
                    case 0x2F:
                        reader.position = chunkEnd
                    default:
                        break
                    }
                    continue
                }

                // SysEx
                if status == 0xF0 || status == 0xF7 {
                    let length = try reader.readVarLen()
                    _ = try reader.readBytes(length)
                    continue
                }

                // Other system messages (not expected in SMF)
                if status >= 0xF0 {
                    switch status {
                    case 0xF1, 0xF3: _ = try reader.readByte()
                    case 0xF2: _ = try reader.readBytes(2)
                    default: break
                    }
                    continue
                }

                // Channel voice message
                let statusType = status & 0xF0
                let channel = Int(status & 0x0F)
                let dataCount = (statusType == 0xC0 || statusType == 0xD0) ? 1 : 2
                var dataBytes: [UInt8] = []
                if let firstData {
                    dataBytes.append(firstData)
                }
                while dataBytes.count < dataCount {
                    dataBytes.append(try reader.readByte())
                }
                let data1 = dataBytes[0]
                let data2 = dataCount > 1 ? dataBytes[1] : 0
                let key = (channel << 8) | Int(data1)

                switch statusType {
                case 0x90 where data2 > 0:
                    // Channel 9 (0-based) is GM percussion — ignore it.
                    if channel == 9 { continue }
                    if let previous = active[key] {
                        notes.append(
                            MIDINote(
                                pitch: Int(data1),
                                velocity: previous.velocity,
                                startTick: previous.startTick,
                                endTick: tick,
                                channel: channel,
                                trackIndex: trackIndex
                            )
                        )
                    }
                    active[key] = (tick, Int(data2))

                case 0x80, 0x90:
                    guard let previous = active.removeValue(forKey: key) else { continue }
                    guard tick > previous.startTick else { continue }
                    notes.append(
                        MIDINote(
                            pitch: Int(data1),
                            velocity: previous.velocity,
                            startTick: previous.startTick,
                            endTick: tick,
                            channel: channel,
                            trackIndex: trackIndex
                        )
                    )

                default:
                    break
                }
            }

            // Close any notes still held at the end of the track.
            for (key, previous) in active {
                let pitch = key & 0xFF
                let channel = key >> 8
                let endTick = max(tick, previous.startTick + 1)
                notes.append(
                    MIDINote(
                        pitch: pitch,
                        velocity: previous.velocity,
                        startTick: previous.startTick,
                        endTick: endTick,
                        channel: channel,
                        trackIndex: trackIndex
                    )
                )
            }

            tracks.append(notes)
            if trackIndex < trackNames.count {
                trackNames[trackIndex] = localName ?? ""
            }
        }

        return MIDIFileInfo(
            format: format,
            ticksPerQuarterNote: ppq,
            tracks: tracks,
            trackNames: Array(trackNames.prefix(tracks.count)),
            tempoBPM: tempoBPM,
            timeSignature: timeSignature,
            keySignatureFifths: keySignatureFifths
        )
    }

    private struct Reader {
        let bytes: [UInt8]
        var position = 0
        var remaining: Int { bytes.count - position }

        mutating func readByte() throws -> UInt8 {
            guard position < bytes.count else { throw MIDIImportError.invalidMIDI }
            let byte = bytes[position]
            position += 1
            return byte
        }

        mutating func readBytes(_ count: Int) throws -> [UInt8] {
            guard count >= 0, position + count <= bytes.count else {
                throw MIDIImportError.invalidMIDI
            }
            let slice = Array(bytes[position..<(position + count)])
            position += count
            return slice
        }

        mutating func readUInt16() throws -> Int {
            let data = try readBytes(2)
            return (Int(data[0]) << 8) | Int(data[1])
        }

        mutating func readUInt32() throws -> Int {
            let data = try readBytes(4)
            return (Int(data[0]) << 24) | (Int(data[1]) << 16) | (Int(data[2]) << 8) | Int(data[3])
        }

        mutating func readASCII(_ count: Int) throws -> String {
            let data = try readBytes(count)
            return String(bytes: data, encoding: .ascii) ?? String(bytes: data, encoding: .isoLatin1) ?? ""
        }

        mutating func readVarLen() throws -> Int {
            var value = 0
            for _ in 0..<4 {
                let byte = try readByte()
                value = (value << 7) | Int(byte & 0x7F)
                if byte & 0x80 == 0 {
                    return value
                }
            }
            throw MIDIImportError.invalidMIDI
        }

        mutating func skip(_ count: Int) throws {
            guard count >= 0, position + count <= bytes.count else {
                throw MIDIImportError.invalidMIDI
            }
            position += count
        }
    }
}
