import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What a mark is: a numbered pin, a box or an arrow.
public enum MarkupKind: String, CaseIterable, Sendable {
    case pin
    case box
    case arrow
}

/// One mark drawn on an image before it goes to a session, its points each from 0 to 1.
public struct MarkupMark: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var kind: MarkupKind
    public var from: CGPoint
    /// The far corner of a box, the head of an arrow; the pin's own point for a pin.
    public var to: CGPoint
    public var note: String

    public init(id: UUID = UUID(), kind: MarkupKind, from: CGPoint, to: CGPoint, note: String = "") {
        self.id = id
        self.kind = kind
        self.from = from
        self.to = to
        self.note = note
    }
}

/// Marking up a screenshot before it goes to a session (docs/sessions.md): the notes as the
/// numbered list the message carries, the sizes the flattened image is drawn and re-encoded at,
/// and the drawing itself. The same rules as the web app's `markup.ts`.
public enum ScreenshotMarkup {
    public static let maxMarks = 12
    public static let maxNoteCharacters = 200
    /// What the hub takes of a message's text.
    public static let maxMessageCharacters = 20_000
    /// A drag shorter than this (a fraction of the image) is a tap, not a box or an arrow.
    public static let minDrag: CGFloat = 0.02
    public static let longSides: [CGFloat] = [2048, 1600, 1200]

    public static func clamped(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(1, max(0, point.x)), y: min(1, max(0, point.y)))
    }

    /// A note on one line, short, and without the quotes that would end its quotation.
    public static func cleanNote(_ note: String) -> String {
        let oneLine = note.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let unquoted = oneLine.replacingOccurrences(of: "\"", with: "\u{201D}")
        return String(unquoted.prefix(maxNoteCharacters))
    }

    /// The mark a drag from `from` to `to` makes with a tool; nil when a box or an arrow is too short.
    public static func mark(_ kind: MarkupKind, from: CGPoint, to: CGPoint) -> MarkupMark? {
        let start = clamped(from)
        let end = clamped(to)
        if kind == .pin { return MarkupMark(kind: kind, from: start, to: start) }
        guard hypot(end.x - start.x, end.y - start.y) >= minDrag else { return nil }
        return MarkupMark(kind: kind, from: start, to: end)
    }

    /// The notes of the marked-up images as the numbered list the message carries, the numbers
    /// those of the pins drawn on the image. Empty when no image has a mark. With several images,
    /// each list says which image it is about.
    public static func notesText(_ images: [[MarkupMark]]) -> String {
        var blocks: [String] = []
        for (index, marks) in images.enumerated() where !marks.isEmpty {
            let title = images.count > 1 ? "Notes on marked-up image \(index + 1)" : "Notes on the marked-up image"
            let lines = marks.enumerated().map { offset, mark -> String in
                let note = cleanNote(mark.note)
                return "\(offset + 1). \(note.isEmpty ? "(no note)" : "\"\(note)\"")"
            }
            blocks.append("\(title) (in my own words):\n" + lines.joined(separator: "\n"))
        }
        return blocks.joined(separator: "\n\n")
    }

    /// The message with the notes under it.
    public static func withNotes(_ text: String, _ notes: String) -> String {
        notes.isEmpty ? text : "\(text)\n\n\(notes)"
    }

    /// The size an image is drawn at: its long side at most `longSide`, never enlarged.
    public static func flattenSize(width: CGFloat, height: CGFloat, longSide: CGFloat) -> CGSize {
        let scale = min(1, longSide / max(width, height, 1))
        return CGSize(width: max(1, (width * scale).rounded()), height: max(1, (height * scale).rounded()))
    }

    /// A line's width and a pin's size follow the image, so marks read the same at any size.
    public static func strokeWidth(for size: CGSize) -> CGFloat {
        max(3, (max(size.width, size.height) / 180).rounded())
    }

    public struct EncodeAttempt: Equatable, Sendable {
        public var size: CGSize
        public var isPNG: Bool
    }

    /// What to try, in order, to get the flattened image under the hub's limit: PNG then JPEG at
    /// each long side, the largest first, so a small screenshot stays a lossless PNG.
    public static func encodeAttempts(width: CGFloat, height: CGFloat) -> [EncodeAttempt] {
        var attempts: [EncodeAttempt] = []
        for side in longSides {
            let size = flattenSize(width: width, height: height, longSide: side)
            for isPNG in [true, false] {
                let attempt = EncodeAttempt(size: size, isPNG: isPNG)
                if !attempts.contains(attempt) { attempts.append(attempt) }
            }
        }
        return attempts
    }

    // MARK: Drawing

    private static var ink: CGColor { CGColor(srgbRed: 1, green: 0.231, blue: 0.188, alpha: 1) }
    private static var white: CGColor { CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1) }

    /// The image at `size` with the marks drawn on it, opaque.
    public static func render(_ base: CGImage, marks: [MarkupMark], size: CGSize, firstNumber: Int = 1) -> CGImage? {
        let width = Int(size.width)
        let height = Int(size.height)
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(white)
        context.fill(bounds)
        context.interpolationQuality = .high
        context.draw(base, in: bounds)
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        draw(marks, in: context, size: CGSize(width: width, height: height), firstNumber: firstNumber)
        return context.makeImage()
    }

    /// The marks over what is on a context whose origin is the image's top left.
    public static func draw(_ marks: [MarkupMark], in context: CGContext, size: CGSize, firstNumber: Int = 1) {
        let line = strokeWidth(for: size)
        let radius = line * 3.2
        func point(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * size.width, y: p.y * size.height) }
        context.saveGState()
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setStrokeColor(ink)
        context.setLineWidth(line)
        for (index, mark) in marks.enumerated() {
            let a = point(mark.from)
            let b = point(mark.to)
            let number = firstNumber + index
            switch mark.kind {
            case .box:
                let box = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
                context.stroke(box)
                badge(number, at: box.origin, radius: radius, in: context)
            case .arrow:
                let angle = atan2(b.y - a.y, b.x - a.x)
                let head = line * 5
                context.move(to: a)
                context.addLine(to: b)
                context.move(to: CGPoint(x: b.x - head * cos(angle - .pi / 6), y: b.y - head * sin(angle - .pi / 6)))
                context.addLine(to: b)
                context.addLine(to: CGPoint(x: b.x - head * cos(angle + .pi / 6), y: b.y - head * sin(angle + .pi / 6)))
                context.strokePath()
                badge(number, at: a, radius: radius, in: context)
            case .pin:
                badge(number, at: a, radius: radius, in: context)
            }
        }
        context.restoreGState()
    }

    private static func badge(_ number: Int, at center: CGPoint, radius: CGFloat, in context: CGContext) {
        let disc = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        context.setFillColor(ink)
        context.fillEllipse(in: disc)
        context.setStrokeColor(white)
        context.setLineWidth(max(2, radius / 6))
        context.strokeEllipse(in: disc)
        context.setStrokeColor(ink)

        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, radius * 1.25, nil)
        let attributes: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: white]
        guard let text = CFAttributedStringCreate(nil, String(number) as CFString, attributes as CFDictionary) else { return }
        let ctLine = CTLineCreateWithAttributedString(text)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(ctLine, &ascent, &descent, nil)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: center.x - CGFloat(width) / 2, y: center.y + (ascent - descent) / 2)
        CTLineDraw(ctLine, context)
    }

    // MARK: Flattening

    /// The marked-up image as the hub takes it: re-encoded smaller until it fits, nil if nothing does.
    public static func flattened(_ base: CGImage, marks: [MarkupMark]) -> Data? {
        for attempt in encodeAttempts(width: CGFloat(base.width), height: CGFloat(base.height)) {
            guard let image = render(base, marks: marks, size: attempt.size),
                let data = encoded(image, png: attempt.isPNG), data.count <= RemoteImage.maxBytes
            else { continue }
            return data
        }
        return nil
    }

    public static func encoded(_ image: CGImage, png: Bool) -> Data? {
        let output = NSMutableData()
        let type = png ? UTType.png : UTType.jpeg
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else { return nil }
        let options: [CFString: Any] = png ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.85]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
