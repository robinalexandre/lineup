import HubCore
import HubDesign
import SwiftUI

/// The date in lower case, then the sentence in large title bold, rounded in Perso scope; the
/// count rolls with a numeric transition (DESIGN §5, §13.1).
struct TodayHeader: View {
    let sentence: TodaySentence
    let rounded: Bool
    var now: Date = HubClock.now
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(Self.kicker(now))
                .hubKickerStyle()
            Text(sentence.headline)
                .font(.hub.todaySentence(rounded: rounded))
                .contentTransition(.numericText(value: Double(sentence.count)))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let detail = sentence.detail {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Spacing.xs)
        .padding(.bottom, Self.bottomPadding)
        .animation(HubMotion.adapted(HubMotion.spring, reduceMotion: reduceMotion), value: sentence)
        .accessibilityElement(children: .combine)
    }

    /// The first section header follows closely on the iPhone, where the first screen counts.
    static var bottomPadding: CGFloat {
        #if os(iOS)
        Spacing.xxs
        #else
        Spacing.m
        #endif
    }

    /// "jeudi 26 novembre".
    static func kicker(_ date: Date) -> String {
        var style = Date.FormatStyle.dateTime.weekday(.wide).day().month(.wide)
        style.locale = .hub
        let text = date.formatted(style)
        return HubLanguage.isFrench ? text.lowercased() : text
    }
}

/// The header while nothing is known yet: the date, and the sentence's place held.
struct TodayHeaderPlaceholder: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(TodayHeader.kicker(HubClock.now))
                .hubKickerStyle()
            Text(TodayCopy.string("today.placeholder.sentence"))
                .font(.hub.todaySentence(rounded: false))
                .lineLimit(1)
                .redacted(reason: .placeholder)
                .shimmering()
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Spacing.xs)
        .padding(.bottom, TodayHeader.bottomPadding)
    }
}
