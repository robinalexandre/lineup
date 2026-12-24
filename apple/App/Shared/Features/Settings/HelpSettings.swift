import HubDesign
import SwiftUI

/// Aide: what each place is for in one sentence, how to connect a computer, the keyboard
/// shortcuts and the full guide, for someone opening Lineup for the first time.
struct HelpSettings: View {
    @Environment(Router.self) private var router
    @Environment(HubCapabilities.self) private var capabilities
    @Environment(\.openURL) private var openURL
    @State private var showsShortcuts = false

    private static let guide = URL(string: "https://lineup-agent.tech/docs/")

    private var places: [Place] {
        [.today, .handoffs, .sessions, .pullRequests, .chat].filter { $0 == .today || capabilities.offers($0) }
    }

    var body: some View {
        Form {
            Section {
                Text(SettingsCopy.string("settings.help.intro"))
            }
            Section {
                ForEach(places, id: \.self) { place in
                    Label {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(place.title).font(.hub.rowTitle)
                            Text(SettingsCopy.string(.init("settings.help.\(place.rawValue)")))
                                .font(.hub.rowContext)
                                .foregroundStyle(Color.hub.rowSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } icon: {
                        Image(systemName: place.symbol).foregroundStyle(place.tint)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text(SettingsCopy.string("settings.help.places")).hubSectionHeaderStyle()
            }
            Section {
                NavigationLink(value: SettingsRoute.section(.devices)) {
                    Label(SettingsCopy.string("settings.help.computer"), systemImage: "desktopcomputer")
                }
                if !Self.isPhone {
                    Button { showsShortcuts = true } label: {
                        Label(SearchCopy.string("shortcuts.title"), systemImage: "keyboard")
                    }
                }
                if let guide = Self.guide {
                    Button { openURL(guide) } label: {
                        Label(SettingsCopy.string("settings.help.guide"), systemImage: "book")
                    }
                }
            }
        }
        .sheet(isPresented: $showsShortcuts) { ShortcutHelpSheet() }
    }

    private static var isPhone: Bool {
        #if os(iOS)
        Router.isPhone
        #else
        false
        #endif
    }
}
