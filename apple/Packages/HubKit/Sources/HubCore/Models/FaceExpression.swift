import Foundation

/// What the assistant is doing, as its face shows it in the chat.
public enum FaceActivity: Hashable, Sendable {
    case idle
    case listening
    case thinking
    case acting

    /// Read from what the chat already knows: the recorder, the thread's `working` and `progress`.
    public init(recording: Bool, working: Bool, progress: String?) {
        if recording {
            self = .listening
        } else if working {
            self = (progress ?? "").isEmpty ? .thinking : .acting
        } else {
            self = .idle
        }
    }
}

/// The expression of the assistant's face (hub-api.md §44.1): what it does comes first, then
/// what it gave its last reply, for a moment, then its plain face again.
public enum FaceExpression {
    public static let neutral = "neutral"
    /// How long a reply's expression stays before the face rests.
    public static let replyHold: Duration = .seconds(8)

    public static func shown(activity: FaceActivity, said: String?) -> String {
        switch activity {
        case .listening: "caring"
        case .thinking, .acting: "focused"
        case .idle: said ?? neutral
        }
    }

    /// The picture to draw for an expression: `nil` for the face itself, which is what one the
    /// face has no portrait for (or a name this app does not know) shows.
    public static func picture(for expression: String?, in looks: [String: String]) -> String? {
        expression.flatMap { looks[$0] }
    }
}

/// Where the floating portrait sits, as shares of the room it may move in (0, 0: top leading).
public struct FacePlace: Hashable, Sendable {
    public var x: Double
    public var y: Double

    /// The top trailing corner, out of the first lines of the thread.
    public static let corner = FacePlace(x: 1, y: 0)

    public init(x: Double, y: Double) {
        self.x = Self.share(x)
        self.y = Self.share(y)
    }

    /// Moved by a drag of `width` by `height` points in a room of that size: never out of it.
    public func moved(byWidth width: Double, height: Double, roomWidth: Double, roomHeight: Double) -> FacePlace {
        FacePlace(x: x + width / max(roomWidth, 1), y: y + height / max(roomHeight, 1))
    }

    static func share(_ value: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : 0
    }
}
