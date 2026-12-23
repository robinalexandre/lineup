import Foundation
import HubAPI
import HubCore
import HubDesign
import HubStore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// What À propos and the diagnostic say about this build and this device.
enum SettingsAppInfo {
    static var shortVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }

    /// "1.0 (12)", as the server stores `app_version`.
    static var version: String { "\(shortVersion) (\(build))" }

    /// The publisher's site (`LINEUP_SITE_HOST`, Info.plist `LineupSiteHost`).
    static let siteHost: String? = {
        guard let host = Bundle.main.object(forInfoDictionaryKey: "LineupSiteHost") as? String,
            !host.isEmpty, !host.contains("$(")
        else { return nil }
        return host
    }()

    /// A page of the site's docs ("privacy", "support"), in French when the app speaks French.
    static func sitePage(_ page: String, host: String? = siteHost, locale: Locale = .hub) -> URL? {
        guard let host else { return nil }
        let french = locale.language.languageCode == .french
        return URL(string: "https://\(host)\(french ? "/fr" : "")/docs/\(page)/")
    }

    /// "Before you start" on the site, in the app's language: what a server and an AI account are, and
    /// the steps. It explains and sells nothing (App Review 3.1.1(a)), unlike the landing page's "Get it".
    static func serverGuide(host: String? = siteHost, language: String = HubLanguage.languageCode) -> URL? {
        host.flatMap { URL(string: "https://\($0)/\(language)/start/") }
    }

    static var system: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #if os(iOS)
        let name = "iOS"
        #else
        let name = "macOS"
        #endif
        return "\(name) \(os.majorVersion).\(os.minorVersion)" + (os.patchVersion > 0 ? ".\(os.patchVersion)" : "")
    }

    @MainActor static var deviceModel: String {
        #if os(iOS)
        UIDevice.current.model
        #else
        Host.current().localizedName ?? "Mac"
        #endif
    }

    @MainActor static func copyToPasteboard(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }

    /// "Copier le diagnostic": what helps find a problem, never the token or any content.
    @MainActor static func diagnostic(
        model: AppModel, settings: SettingsStore, devices: DevicesStore, lock: AppLock, now: Date = HubClock.now
    ) -> String {
        let ages = RelativeAge()
        var lines = [
            "Lineup \(version)",
            "\(system) · \(deviceModel)",
            SettingsCopy.string("settings.diagnostic.server \(serverLine(model))"),
        ]
        if let me = devices.me {
            lines.append(SettingsCopy.string("settings.diagnostic.device \(me.id) \(me.name)"))
            lines.append(
                SettingsCopy.string(
                    "settings.diagnostic.push \(me.push.registered ? (me.push.environment?.rawValue ?? "?") : SettingsCopy.string("settings.diagnostic.none"))"
                ))
        }
        lines.append(SettingsCopy.string("settings.diagnostic.outbox \(settings.pendingCount) \(settings.failedCount)"))
        if let bytes = settings.cacheBytes {
            lines.append(SettingsCopy.string("settings.diagnostic.cache \(SettingsCopy.bytes(bytes))"))
        }
        lines.append(SettingsCopy.string("settings.diagnostic.lock \(lock.isEnabled ? SettingsCopy.biometryName(lock.biometry) : SettingsCopy.string("settings.home.off"))"))
        if let sources = settings.sources {
            for (source, freshness) in SettingsFreshness.rows(sources) {
                let when = freshness.refreshedAt.map { ages.ago($0, now: now) } ?? CommonCopy.string("freshness.never")
                let by = freshness.refreshedBy.map { " · \($0)" } ?? ""
                let errors = freshness.errors.isEmpty ? "" : " · \(freshness.errors.joined(separator: ", "))"
                lines.append("\(source.name) : \(when)\(by)\(errors)")
            }
            for upload in sources.sessions?.machines ?? [] {
                let when = upload.lastUploadAt.map { ages.ago($0, now: now) } ?? CommonCopy.string("freshness.never")
                lines.append(SettingsCopy.string("settings.diagnostic.upload \(upload.machine) \(when)"))
            }
        }
        lines.append(now.ISO8601Format())
        return lines.joined(separator: "\n")
    }

    @MainActor static func serverLine(_ model: AppModel) -> String {
        switch model.pairing {
        case .paired(let host): model.mode.isMock ? SettingsCopy.string("settings.about.demo") : host
        case .revoked: SettingsCopy.string("settings.about.revoked")
        case .unpaired: SettingsCopy.string("settings.home.unpaired")
        }
    }
}

/// The sources of Données, in the order DESIGN §4.4 lists them, with their design names.
enum SettingsFreshness {
    static func rows(_ sources: Sources) -> [(source: FreshnessSource, freshness: SourceFreshness)] {
        var rows: [(FreshnessSource, SourceFreshness)] = []
        if let github = sources.github { rows.append((.github, github)) }
        if let ado = sources.ado { rows.append((.work, ado)) }
        if let notes = sources.notes { rows.append((.notes, notes)) }
        if let kb = sources.kb { rows.append((.kb, kb)) }
        return rows
    }

    static func freshness(_ source: FreshnessSource, _ value: SourceFreshness) -> Freshness {
        Freshness(
            source: source, refreshedAt: value.refreshedAt, refreshedBy: value.refreshedBy, lowPower: value.isLowPower,
            errors: value.errors)
    }

    static func symbol(_ source: FreshnessSource) -> String {
        switch source {
        case .github: "chevron.left.forwardslash.chevron.right"
        case .work: "building.2.fill"
        case .notes: "note.text"
        case .kb: "point.3.connected.trianglepath.dotted"
        case .sessions: "text.bubble.fill"
        }
    }
}
