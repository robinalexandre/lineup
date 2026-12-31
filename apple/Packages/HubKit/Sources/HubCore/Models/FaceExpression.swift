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
    /// A wink is a moment: the face is back sooner.
    public static let winkHold: Duration = .milliseconds(1800)

    /// How long the expression of a reply stays, by how it moves.
    public static func hold(for expression: String?, motions: [String: String]) -> Duration {
        FaceMotion.of(expression, in: motions) == .wink ? winkHold : replyHold
    }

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

/// How the face moves as it takes an expression (hub-api.md §44.1), played once.
public enum FaceMotion: String, CaseIterable, Sendable {
    case wink, nod, shake, bounce, tilt, pop

    /// The seconds the face takes to go from one pose to the next.
    public static let step = 0.18

    /// The move of `expression` in what the hub told (`HubAbout.assistantExpressionMotions`):
    /// `nil` for one that stays still, and for a move this app does not know.
    public static func of(_ expression: String?, in motions: [String: String]) -> FaceMotion? {
        expression.flatMap { motions[$0] }.flatMap(FaceMotion.init(rawValue:))
    }

    /// The face a little turned, larger or aside; the offsets are shares of its size.
    public struct Pose: Hashable, Sendable {
        public var angle: Double
        public var scale: Double
        public var x: Double
        public var y: Double

        public static let rest = Pose()

        public init(angle: Double = 0, scale: Double = 1, x: Double = 0, y: Double = 0) {
            self.angle = angle
            self.scale = scale
            self.x = x
            self.y = y
        }
    }

    /// The poses the face goes through, one after the other, before it rests again.
    public var poses: [Pose] {
        switch self {
        case .wink: [Pose(angle: -7, scale: 1.05), Pose(angle: -3, scale: 1.02)]
        case .nod: [Pose(y: 0.06), Pose(y: -0.02)]
        case .shake: [Pose(x: -0.05), Pose(x: 0.05), Pose(x: -0.05), Pose(x: 0.05)]
        case .bounce: [Pose(y: -0.1), Pose(), Pose(y: -0.04)]
        case .tilt: [Pose(angle: 6)]
        case .pop: [Pose(scale: 1.12)]
        }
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
