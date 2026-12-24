import Testing
@testable import PianomanCore

@Test func pitchFromMIDI() {
    #expect(Pitch.fromMIDI(60) == Pitch(.c, 4))
    #expect(Pitch.fromMIDI(61) == Pitch(.c, 4, alter: 1))
    #expect(Pitch.fromMIDI(69) == Pitch(.a, 4))
    #expect(Pitch.fromMIDI(59) == Pitch(.b, 3))
    #expect(Pitch.fromMIDI(61, preferSharps: false) == Pitch(.d, 4, alter: -1))
    #expect(Pitch.fromMIDI(70, preferSharps: false) == Pitch(.b, 4, alter: -1))
    #expect(Pitch.fromMIDI(60).midi == 60)
}

@Test func keyboardSimulatorMap() {
    #expect(KeyboardSimulator.midiNote(for: "a") == 60)
    #expect(KeyboardSimulator.midiNote(for: "A") == 60)
    #expect(KeyboardSimulator.midiNote(for: "w") == 61)
    #expect(KeyboardSimulator.midiNote(for: "k") == 72)
    #expect(KeyboardSimulator.midiNote(for: "z") == nil)
    #expect(KeyboardSimulator.midiNote(for: "") == nil)
    #expect(KeyboardSimulator.keyLabel(for: 60) == "A")
    #expect(KeyboardSimulator.keyLabel(for: 65) == "F")
    #expect(KeyboardSimulator.keyLabel(for: 72) == "K")
    #expect(KeyboardSimulator.keyLabel(for: 99) == nil)
}

@Test func midiParserNoteOnOff() {
    var parser = MIDIByteParser()
    #expect(
        parser.feed([0x90, 60, 100])
            == [MIDINoteMessage(kind: .noteOn, channel: 0, note: 60, velocity: 100)]
    )
    #expect(
        parser.feed([0x80, 60, 0])
            == [MIDINoteMessage(kind: .noteOff, channel: 0, note: 60, velocity: 0)]
    )
}

@Test func midiParserVelocityZeroIsNoteOff() {
    var parser = MIDIByteParser()
    let messages = parser.feed([0x93, 64, 90, 64, 0])
    #expect(messages == [
        MIDINoteMessage(kind: .noteOn, channel: 3, note: 64, velocity: 90),
        MIDINoteMessage(kind: .noteOff, channel: 3, note: 64, velocity: 0),
    ])
}

@Test func midiParserRunningStatusAndSplitPackets() {
    var parser = MIDIByteParser()
    #expect(parser.feed([0x90, 60, 100, 62, 80]).count == 2)
    #expect(parser.feed([63]).isEmpty)
    #expect(
        parser.feed([70])
            == [MIDINoteMessage(kind: .noteOn, channel: 0, note: 63, velocity: 70)]
    )
}

@Test func midiParserIgnoresOtherMessagesAndRealtime() {
    var parser = MIDIByteParser()
    let messages = parser.feed([0xB0, 64, 127, 0x90, 0xF8, 60, 0xFE, 90])
    #expect(messages == [MIDINoteMessage(kind: .noteOn, channel: 0, note: 60, velocity: 90)])
}
