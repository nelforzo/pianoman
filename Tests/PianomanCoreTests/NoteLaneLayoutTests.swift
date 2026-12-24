import CoreGraphics
import Testing
@testable import PianomanCore

@Test func noteLaneLayoutPositionsBarsByPitchAndTime() {
    let drill = DrillLibrary.fiveFingerWalk
    let layout = NoteLaneLayout(drill: drill, pageWidth: 600)
    // Five-finger walk is four 4/4 measures = 16 beats.
    #expect(layout.measureCount == 4)
    #expect(layout.totalBeats == 16)
    #expect(layout.bars.count == 11)
    #expect(layout.x(forBeat: 0) == layout.leftMargin)
    #expect(abs(layout.x(forBeat: 16) - (600 - layout.rightMargin)) < 1e-9)

    let c4Bar = layout.bars.first { $0.noteIndex == 0 }!
    let g4Bar = layout.bars.first { $0.noteIndex == 4 }!
    #expect(abs(c4Bar.rect.minX - layout.leftMargin) < 1e-9)
    #expect(g4Bar.centerY < c4Bar.centerY)
    #expect(layout.centerY(forMidi: 67) < layout.centerY(forMidi: 60))

    // Final whole note: 4 beats long, starting at beat 12 (last measure).
    let wholeBar = layout.bars.first { $0.noteIndex == 10 }!
    let drawWidth = 600 - layout.leftMargin - layout.rightMargin
    #expect(abs(wholeBar.rect.width - drawWidth / 4) < 1e-6)
    #expect(abs(wholeBar.rect.minX - (layout.leftMargin + drawWidth * 0.75)) < 1e-6)
    #expect(layout.size.width == 600)
    #expect(layout.size.height > 96)
}

@Test func noteLaneLayoutHandlesMultipleMeasuresAndSkipsRests() {
    let slow = DrillLibrary.slowClimb
    let slowLayout = NoteLaneLayout(drill: slow, pageWidth: 600)
    #expect(slowLayout.measureCount == 5)
    #expect(slowLayout.totalBeats == 20)
    #expect(slowLayout.bars.count == slow.playableNoteIndices.count)

    let rests = DrillLibrary.restsAndBreathing
    let restsLayout = NoteLaneLayout(drill: rests, pageWidth: 600)
    #expect(restsLayout.bars.count == rests.playableNoteIndices.count)
    #expect(restsLayout.measureCount == 4)
    #expect(restsLayout.totalBeats == 16)
}

@Test func noteLaneLayoutKeepsBarsInsideDrawArea() {
    let drill = DrillLibrary.waltzInC
    let layout = NoteLaneLayout(drill: drill, pageWidth: 600)
    #expect(layout.measureCount == 4)
    #expect(layout.totalBeats == 12)
    for bar in layout.bars {
        #expect(bar.rect.minX >= layout.leftMargin - 1e-6)
        #expect(bar.rect.maxX <= 600 - layout.rightMargin + 1e-6)
        #expect(bar.rect.width >= 3 - 1e-6)
    }
}
