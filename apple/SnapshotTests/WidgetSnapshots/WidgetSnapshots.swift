import CoreGraphics
import HubAPI
import HubCore
import HubDesign
@testable import HubIntents
import HubStore
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import WidgetKit
import XCTest

/// Draws every widget family on the fixtures (Thursday 26 November 2026, 15:30 in Paris) and
/// attaches the boards as `widgets-<board>-<platform>-<light|dark>.png` (ARCHITECTURE §9.5).
/// Widgets carry no glass, so `ImageRenderer` gives what the Home Screen shows, minus the
/// wallpaper and the system's own margins, which the boards draw.
@MainActor
final class WidgetSnapshots: XCTestCase {
    private var loader: WidgetLoader {
        WidgetLoader(runtime: .demo(.fixed), timeZone: TimeZone(identifier: "Europe/Paris") ?? .current)
    }

    /// Light and dark on every layout; on iOS also the largest text size, which a widget caps
    /// at xxxLarge (xxLarge on small tiles), and the tinted Home Screen. The Mac does not grow
    /// widget text, so it has no -ax board; its desktop draws widgets in the vibrant mode.
    func testHomeBoards() async throws {
        let models = await Models.load(loader)
        for layout in Board.Layout.home {
            for scheme in [ColorScheme.light, .dark] {
                try attach(Board(layout: layout, models: models), name: "widgets-home-\(layout.name)-\(scheme.name)", scheme: scheme)
            }
            #if os(iOS)
            try attach(
                Board(layout: layout, models: models), name: "widgets-home-\(layout.name)-light-ax", scheme: .light,
                typeSize: .accessibility2)
            try attach(
                Board(layout: layout, models: models, renderingMode: .accented), name: "widgets-home-\(layout.name)-tinted", scheme: .dark)
            #else
            try attach(
                Board(layout: layout, models: models, renderingMode: .vibrant), name: "widgets-home-\(layout.name)-vibrant", scheme: .dark)
            #endif
        }
    }

    func testStates() async throws {
        let unpaired = await Models.load(WidgetLoader(runtime: .demo(MockOptions(scenario: .unpaired, clock: .fixed(Self.now)))))
        let empty = await Models.load(WidgetLoader(runtime: .demo(MockOptions(scenario: .empty, clock: .fixed(Self.now)))))
        let failing = await Models.load(WidgetLoader(runtime: .demo(MockOptions(scenario: .failing, clock: .fixed(Self.now)))))
        for scheme in [ColorScheme.light, .dark] {
            try attach(StatesBoard(unpaired: unpaired, empty: empty, failing: failing), name: "widgets-states-\(Board.platform)-\(scheme.name)", scheme: scheme)
        }
    }

    /// The states the fixtures do not reach on their own: data older than an hour, a run to
    /// resume, Azure DevOps titles hidden, Pro titles redacted on a locked device, a Perso tile, and
    /// the snippet of "Qu'est-ce qui m'attend ?".
    func testMoreStates() async throws {
        let models = await Models.load(loader)
        let runtime = IntentRuntime.demo(.fixed, location: .temporary())
        try await Self.hideWorkTitles(runtime)
        let paris = TimeZone(identifier: "Europe/Paris") ?? .current
        let hiding = WidgetLoader(runtime: runtime, timeZone: paris)
        let work = await hiding.attention(scope: .pro)
        let perso = await loader.attention(scope: .perso)
        let persoReminders = await loader.reminders(scope: .perso)
        var resume = models.workout
        resume.next = .resume(guideID: "programme-haut-du-corps", session: 0, name: "Séance A")
        let later = Self.now.addingTimeInterval(2 * 3600 + 120)
        let stale = Models(
            attention: models.attention.at(later), attentionPro: models.attentionPro.at(later), reminders: models.reminders.at(later),
            meals: models.meals.at(later), workout: models.workout.at(later), assistant: models.assistant)
        for scheme in [ColorScheme.light, .dark] {
            try attach(
                MoreStatesBoard(stale: stale, resume: resume, work: work, locked: models, perso: perso, persoReminders: persoReminders),
                name: "widgets-more-states-\(Board.platform)-\(scheme.name)", scheme: scheme)
        }
    }

    #if os(iOS)
    func testLockScreen() async throws {
        let models = await Models.load(loader)
        try attach(LockBoard(models: models), name: "widgets-lock-ios-dark", scheme: .dark)
    }
    #endif

    private nonisolated static func hideWorkTitles(_ runtime: IntentRuntime) async throws {
        try await runtime.stores.preferences.update { $0.hideWorkTitles = true }
    }

    private static var now: Date {
        if case .fixed(let date) = MockOptions.fixed.clock { return date }
        return .now
    }

    private func attach(_ view: some View, name: String, scheme: ColorScheme, typeSize: DynamicTypeSize = .large) throws {
        let content = view
            .environment(\.colorScheme, scheme)
            .environment(\.dynamicTypeSize, typeSize)
            .environment(\.locale, Locale(identifier: "fr_FR"))
            .environment(\.widgetSnapshot, true)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 3
        guard let image = renderer.cgImage else { throw SnapshotError.noImage(name) }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw SnapshotError.noImage(name)
        }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        let attachment = XCTAttachment(data: data as Data, uniformTypeIdentifier: UTType.png.identifier)
        attachment.name = "\(name).png"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

enum SnapshotError: Error {
    case noImage(String)
}

extension ColorScheme {
    var name: String { self == .dark ? "dark" : "light" }
}

/// Every widget's model on one loader.
struct Models {
    var attention: AttentionModel
    var attentionPro: AttentionModel
    var reminders: RemindersModel
    var meals: MealsModel
    var workout: WorkoutModel
    var assistant: AssistantWidgetModel

    static func load(_ loader: WidgetLoader) async -> Models {
        await Models(
            attention: loader.attention(scope: .all),
            attentionPro: loader.attention(scope: .pro),
            reminders: loader.reminders(scope: .all),
            meals: loader.meals(),
            workout: loader.workout(),
            assistant: loader.assistant(name: "Alma"))
    }
}

/// A Home Screen tile: the system background, the widget's 16 pt margins and corner radius.
///
/// Outside full colour the system takes the background away and flattens the content to one
/// colour per group. `ImageRenderer` cannot tell the groups apart, so the tinted board draws
/// the content in the code path of that mode (`widgetRenderingMode`), desaturated and tinted
/// on a glass-like tile: an approximation that shows whether a glyph keeps its contrast.
struct Tile<Content: View>: View {
    let size: CGSize
    let content: Content
    @Environment(\.widgetRenderingMode) private var renderingMode

    init(_ size: CGSize, @ViewBuilder content: () -> Content) {
        self.size = size
        self.content = content()
    }

    var body: some View {
        if renderingMode == .fullColor {
            framed
                .background { WidgetTileBackground().clipShape(.rect(cornerRadius: Radius.hero, style: .continuous)) }
                .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        } else {
            framed
                .compositingGroup()
                .grayscale(1)
                .brightness(0.15)
                .colorMultiply(renderingMode == .accented ? Color(red: 1, green: 0.86, blue: 0.62) : .white)
                .background {
                    RoundedRectangle(cornerRadius: Radius.hero, style: .continuous)
                        .fill(.white.opacity(0.12))
                        .overlay(RoundedRectangle(cornerRadius: Radius.hero, style: .continuous).strokeBorder(.white.opacity(0.18)))
                }
        }
    }

    private var framed: some View {
        content
            .padding(Spacing.l)
            .frame(width: size.width, height: size.height)
            .clipped()
    }
}

struct Board: View {
    struct Layout {
        var name: String
        var small: CGSize
        var medium: CGSize
        var large: CGSize

        #if os(iOS)
        /// The iPhone Duo's cover display uses the 6.9" iPhone grid; the unfolded inner display
        /// is drawn on the narrower iPad mini tiles until the device shows its own grid.
        static let home = [
            Layout(name: "folded-ios", small: CGSize(width: 170, height: 170), medium: CGSize(width: 364, height: 170), large: CGSize(width: 364, height: 382)),
            Layout(name: "unfolded-ios", small: CGSize(width: 155, height: 155), medium: CGSize(width: 329, height: 155), large: CGSize(width: 329, height: 345)),
        ]
        #else
        static let home = [
            Layout(name: "mac", small: CGSize(width: 170, height: 170), medium: CGSize(width: 364, height: 170), large: CGSize(width: 364, height: 376)),
        ]
        #endif
    }

    #if os(iOS)
    static let platform = "ios"
    #else
    static let platform = "mac"
    #endif

    let layout: Layout
    let models: Models
    var renderingMode: WidgetRenderingMode = .fullColor

    var body: some View {
        tiles
            .environment(\.widgetRenderingMode, renderingMode)
            .padding(Spacing.xxxl)
            .background {
                if renderingMode == .fullColor {
                    Wallpaper()
                } else {
                    LinearGradient(
                        colors: [Color(red: 0.32, green: 0.22, blue: 0.12), Color(red: 0.08, green: 0.06, blue: 0.05)],
                        startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
    }

    private var tiles: some View {
        HStack(alignment: .top, spacing: Spacing.xxl) {
            VStack(alignment: .leading, spacing: Spacing.xxl) {
                Tile(layout.large) { AttentionWidgetView(model: models.attention, family: .systemLarge) }
                Tile(layout.medium) { AttentionWidgetView(model: models.attentionPro, family: .systemMedium) }
                HStack(spacing: layout.medium.width - 2 * layout.small.width) {
                    Tile(layout.small) { AttentionWidgetView(model: models.attention, family: .systemSmall) }
                    Tile(layout.small) { WorkoutWidgetView(model: models.workout, family: .systemSmall) }
                }
            }
            VStack(alignment: .leading, spacing: Spacing.xxl) {
                Tile(layout.medium) { RemindersWidgetView(model: models.reminders, family: .systemMedium) }
                Tile(layout.medium) { MealsWidgetView(model: models.meals, family: .systemMedium) }
                Tile(layout.medium) { AssistantWidgetView(model: models.assistant, family: .systemMedium) }
                HStack(spacing: layout.medium.width - 2 * layout.small.width) {
                    Tile(layout.small) { RemindersWidgetView(model: models.reminders, family: .systemSmall) }
                    Tile(layout.small) { MealsWidgetView(model: models.meals, family: .systemSmall) }
                }
                Tile(layout.small) { AssistantWidgetView(model: models.assistant, family: .systemSmall) }
            }
        }
    }
}

struct MoreStatesBoard: View {
    let stale: Models
    let resume: WorkoutModel
    let work: AttentionModel
    let locked: Models
    let perso: AttentionModel
    let persoReminders: RemindersModel
    private let small = CGSize(width: 170, height: 170)
    private let medium = CGSize(width: 364, height: 170)

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxl) {
            caption("Données de plus d'une heure")
            HStack(alignment: .top, spacing: Spacing.xxl) {
                Tile(small) { AttentionWidgetView(model: stale.attention, family: .systemSmall) }
                Tile(medium) { AttentionWidgetView(model: stale.attentionPro, family: .systemMedium) }
                Tile(small) { WorkoutWidgetView(model: stale.workout, family: .systemSmall) }
            }
            HStack(alignment: .top, spacing: Spacing.xxl) {
                Tile(medium) { RemindersWidgetView(model: stale.reminders, family: .systemMedium) }
                Tile(medium) { MealsWidgetView(model: stale.meals, family: .systemMedium) }
            }
            caption("Reprendre, titres Azure DevOps masqués, appareil verrouillé")
            HStack(alignment: .top, spacing: Spacing.xxl) {
                Tile(CGSize(width: 364, height: 382)) { AttentionWidgetView(model: work, family: .systemLarge) }
                VStack(alignment: .leading, spacing: Spacing.xxl) {
                    Tile(small) { WorkoutWidgetView(model: resume, family: .systemSmall) }
                    Tile(small) { RemindersWidgetView(model: locked.reminders, family: .systemSmall) }
                        .redacted(reason: .privacy)
                }
            }
            HStack(alignment: .top, spacing: Spacing.xxl) {
                Tile(medium) { AttentionWidgetView(model: locked.attentionPro, family: .systemMedium) }
                    .redacted(reason: .privacy)
                Tile(medium) { RemindersWidgetView(model: locked.reminders, family: .systemMedium) }
                    .redacted(reason: .privacy)
            }
            caption("Perso, et l'extrait de « Qu'est-ce qui m'attend ? »")
            HStack(alignment: .top, spacing: Spacing.xxl) {
                Tile(small) { AttentionWidgetView(model: perso, family: .systemSmall) }
                Tile(medium) { RemindersWidgetView(model: persoReminders, family: .systemMedium) }
            }
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text(WhatsWaitingIntent.spoken(locked.attention))
                    .font(.callout)
                    .frame(width: 364 + 170 + Spacing.xxl, alignment: .leading)
                AttentionSnippet(model: locked.attention)
                    .frame(width: 364 + 2 * Spacing.l, height: 170 + 2 * Spacing.l)
                    .background(.regularMaterial, in: .rect(cornerRadius: Radius.hero))
            }
        }
        .padding(Spacing.xxxl)
        .background(Wallpaper())
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.headline)
            .foregroundStyle(.secondary)
    }
}

struct StatesBoard: View {
    let unpaired: Models
    let empty: Models
    let failing: Models
    private let small = CGSize(width: 170, height: 170)
    private let medium = CGSize(width: 364, height: 170)

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxl) {
            HStack(spacing: Spacing.xxl) {
                Tile(small) { AttentionWidgetView(model: unpaired.attention, family: .systemSmall) }
                Tile(medium) { MealsWidgetView(model: unpaired.meals, family: .systemMedium) }
                Tile(small) { WorkoutWidgetView(model: failing.workout, family: .systemSmall) }
            }
            HStack(spacing: Spacing.xxl) {
                Tile(small) { AttentionWidgetView(model: empty.attention, family: .systemSmall) }
                Tile(medium) { AttentionWidgetView(model: empty.attention, family: .systemMedium) }
                Tile(small) { RemindersWidgetView(model: empty.reminders, family: .systemSmall) }
            }
            HStack(spacing: Spacing.xxl) {
                Tile(medium) { RemindersWidgetView(model: empty.reminders, family: .systemMedium) }
                Tile(small) { MealsWidgetView(model: empty.meals, family: .systemSmall) }
                Tile(small) { WorkoutWidgetView(model: empty.workout, family: .systemSmall) }
            }
            HStack(spacing: Spacing.xxl) {
                Tile(small) { AssistantWidgetView(model: unpaired.assistant, family: .systemSmall) }
                Tile(medium) { AssistantWidgetView(model: AssistantWidgetModel(), family: .systemMedium) }
                Tile(small) { AssistantWidgetView(model: AssistantWidgetModel(availability: .turnedOff), family: .systemSmall) }
            }
        }
        .padding(Spacing.xxxl)
        .background(Wallpaper())
    }
}

#if os(iOS)
/// The Lock Screen accessories, drawn white on a dark wallpaper as the vibrant mode does.
struct LockBoard: View {
    let models: Models

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            HStack(spacing: Spacing.xl) {
                accessory(CGSize(width: 76, height: 76)) { AttentionWidgetView(model: models.attention, family: .accessoryCircular) }
                accessory(CGSize(width: 76, height: 76)) { MealsWidgetView(model: models.meals, family: .accessoryCircular) }
                accessory(CGSize(width: 172, height: 76)) { AttentionWidgetView(model: models.attention, family: .accessoryRectangular) }
            }
            accessory(CGSize(width: 172, height: 76)) { RemindersWidgetView(model: models.reminders, family: .accessoryRectangular) }
            HStack(spacing: Spacing.xl) {
                accessory(CGSize(width: 76, height: 76)) { AssistantWidgetView(model: models.assistant, family: .accessoryCircular) }
                accessory(CGSize(width: 172, height: 76)) { AssistantWidgetView(model: models.assistant, family: .accessoryRectangular) }
            }
            accessory(CGSize(width: 300, height: 26)) { AttentionWidgetView(model: models.attention, family: .accessoryInline) }
            accessory(CGSize(width: 300, height: 26)) { MealsWidgetView(model: models.meals, family: .accessoryInline) }
        }
        .padding(Spacing.xxxl)
        .foregroundStyle(.white)
        .tint(.white)
        .background(
            LinearGradient(colors: [Color(red: 0.12, green: 0.13, blue: 0.32), Color(red: 0.05, green: 0.05, blue: 0.1)], startPoint: .top, endPoint: .bottom))
    }

    private func accessory(_ size: CGSize, @ViewBuilder content: () -> some View) -> some View {
        content()
            .saturation(0)
            .frame(width: size.width, height: size.height)
            .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(.white.opacity(0.15), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
    }
}
#endif

/// A calm stand-in for the Home Screen wallpaper.
struct Wallpaper: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        LinearGradient(
            colors: scheme == .dark
                ? [Color(red: 0.10, green: 0.10, blue: 0.20), Color(red: 0.02, green: 0.02, blue: 0.05)]
                : [Color(red: 0.86, green: 0.87, blue: 0.97), Color(red: 0.97, green: 0.93, blue: 0.90)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
