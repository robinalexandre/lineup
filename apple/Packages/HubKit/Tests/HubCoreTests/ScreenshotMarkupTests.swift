import CoreGraphics
import Foundation
import Testing
@testable import HubCore

@Suite("Marking up a screenshot")
struct ScreenshotMarkupTests {
    private func pin(_ note: String) -> MarkupMark {
        MarkupMark(kind: .pin, from: CGPoint(x: 0.1, y: 0.1), to: CGPoint(x: 0.1, y: 0.1), note: note)
    }

    @Test("The notes are numbered like the pins and quoted as the user's own words")
    func numbersAndQuotes() {
        #expect(
            ScreenshotMarkup.notesText([[pin("Button is cut off"), pin("")]])
                == "Notes on the marked-up image (in my own words):\n1. \"Button is cut off\"\n2. (no note)")
    }

    @Test("Nothing is added when no image has a mark")
    func nothingWithoutMarks() {
        #expect(ScreenshotMarkup.notesText([[], []]).isEmpty)
        #expect(ScreenshotMarkup.notesText([]).isEmpty)
    }

    @Test("With several images the list names its image, unmarked ones skipped")
    func namesTheImage() {
        #expect(
            ScreenshotMarkup.notesText([[], [pin("here")]])
                == "Notes on marked-up image 2 (in my own words):\n1. \"here\"")
    }

    @Test("A note stays on one line, short, and its quotes do not end the quotation")
    func cleansNotes() {
        #expect(ScreenshotMarkup.cleanNote("say \"hi\"\n  now") == "say \u{201D}hi\u{201D} now")
        #expect(ScreenshotMarkup.cleanNote(String(repeating: "x", count: 500)).count == ScreenshotMarkup.maxNoteCharacters)
    }

    @Test("The notes go under the typed text")
    func underTheText() {
        #expect(ScreenshotMarkup.withNotes("Fix this", "Notes") == "Fix this\n\nNotes")
        #expect(ScreenshotMarkup.withNotes("Fix this", "") == "Fix this")
    }

    @Test("A pin comes from a tap, a box or an arrow needs a real drag, points stay inside the image")
    func marksFromDrags() throws {
        let tapped = try #require(ScreenshotMarkup.mark(.pin, from: CGPoint(x: 0.5, y: 0.5), to: CGPoint(x: 0.9, y: 0.9)))
        #expect(tapped.to == tapped.from)
        #expect(ScreenshotMarkup.mark(.box, from: CGPoint(x: 0.5, y: 0.5), to: CGPoint(x: 0.505, y: 0.505)) == nil)
        let box = try #require(ScreenshotMarkup.mark(.box, from: CGPoint(x: -1, y: 0.2), to: CGPoint(x: 2, y: 0.8)))
        #expect(box.from == CGPoint(x: 0, y: 0.2))
        #expect(box.to == CGPoint(x: 1, y: 0.8))
    }

    @Test("The long side goes down to the limit and never up")
    func flattenSizes() {
        #expect(ScreenshotMarkup.flattenSize(width: 4000, height: 2000, longSide: 2048) == CGSize(width: 2048, height: 1024))
        #expect(ScreenshotMarkup.flattenSize(width: 1000, height: 3000, longSide: 1500) == CGSize(width: 500, height: 1500))
        #expect(ScreenshotMarkup.flattenSize(width: 800, height: 600, longSide: 2048) == CGSize(width: 800, height: 600))
    }

    @Test("Marks keep their size relative to the image")
    func strokeWidths() {
        #expect(ScreenshotMarkup.strokeWidth(for: CGSize(width: 300, height: 200)) == 3)
        #expect(ScreenshotMarkup.strokeWidth(for: CGSize(width: 1800, height: 900)) == 10)
    }

    @Test("PNG then JPEG at each long side, the largest first, none repeated")
    func attempts() {
        let big = ScreenshotMarkup.encodeAttempts(width: 4000, height: 3000)
        #expect(big.map(\.isPNG) == [true, false, true, false, true, false])
        #expect(big.map(\.size.width) == [2048, 2048, 1600, 1600, 1200, 1200])
        #expect(ScreenshotMarkup.encodeAttempts(width: 900, height: 600).map(\.isPNG) == [true, false])
    }

    @Test("The flattened image is a PNG at the image's own size when it fits")
    func flattensASmallImage() throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: nil, width: 120, height: 80, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let base = try #require(context.makeImage())
        let marks = [
            pin("a"),
            try #require(ScreenshotMarkup.mark(.box, from: CGPoint(x: 0.3, y: 0.3), to: CGPoint(x: 0.8, y: 0.7))),
            try #require(ScreenshotMarkup.mark(.arrow, from: CGPoint(x: 0.2, y: 0.8), to: CGPoint(x: 0.6, y: 0.4))),
        ]
        let data = try #require(ScreenshotMarkup.flattened(base, marks: marks))
        #expect(RemoteImage.mediaType(of: data) == "image/png")
        #expect(data.count <= RemoteImage.maxBytes)
    }
}
