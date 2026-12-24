import Foundation
import Testing
import enum HubCore.HubLanguage
@testable import HubDesign

/// The shared words in English, as the web app's English tables say them (ARCHITECTURE §11).
@Suite("Shared words in English")
struct EnglishCopyTests {
    /// 2026-11-26 14:32:00 in Paris.
    let now = Date(timeIntervalSince1970: 1_795_699_920)

    var paris: RelativeAge {
        var calendar = Calendar.hub
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return RelativeAge(calendar: calendar)
    }

    @Test("Buttons and statuses")
    func words() {
        HubLanguage.$pinned.withValue("en") {
            #expect(CommonCopy.save == "Save")
            #expect(CommonCopy.retry == "Retry")
            #expect(CommonCopy.seeAll(8).contains("8"))
            #expect(ScopeKind.allCases.map(\.name) == ["All", "Work", "Personal"])
            #expect(ItemStatus.shownInGallery.map(\.word) == ["Working", "Needs you", "Done", "Failed", "Idle", "Hidden for now", "Set aside"])
        }
    }

    @Test("Ages and clock times")
    func ages() {
        HubLanguage.$pinned.withValue("en") {
            #expect(paris.ago(now.addingTimeInterval(-240), now: now).hasSuffix("ago"))
            #expect(paris.clock(now) == "2:32\u{202F}PM")
            #expect(paris.shortDate(now.addingTimeInterval(-10 * 86400), now: now) == "Nov 16")
        }
    }

    @Test("Errors")
    func errors() {
        HubLanguage.$pinned.withValue("en") {
            #expect(ErrorCopy.message(for: .offline) == "Offline.")
            #expect(!ErrorCopy.message(for: .unauthorized).contains("appair"))
        }
    }
}
