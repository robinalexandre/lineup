import HubCore
import HubDesign
import SwiftUI

/// What stands in for a Pro screen while `AppLock.isLocked`: a lock, one sentence and the
/// unlock button. Asks once by itself when it appears, as the system's own locked apps do.
struct ProLockView: View {
    @Environment(AppLock.self) private var lock
    @State private var failed = false

    var body: some View {
        VStack(spacing: Spacing.l) {
            Image(systemName: "lock.fill")
                .font(.system(.largeTitle, weight: .semibold))
                .foregroundStyle(Color.hub.tint)
                .symbolEffect(.bounce, value: failed)
                .accessibilityHidden(true)
            VStack(spacing: Spacing.xs) {
                Text(SettingsCopy.string("settings.lock.title"))
                    .font(.hub.stateSentence)
                Text(SettingsCopy.string("settings.lock.detail"))
                    .font(.hub.rowContext)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: HubSize.readingWidth)
            Button {
                Task { failed = !(await lock.unlock()) }
            } label: {
                Label(SettingsCopy.unlockTitle(lock.biometry), systemImage: SettingsCopy.biometrySymbol(lock.biometry))
                    .padding(.horizontal, Spacing.s)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(lock.isAuthenticating)
            if failed {
                Text(SettingsCopy.string("settings.lock.failed"))
                    .font(.hub.rowContext)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(Spacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.hubBackground)
        .task {
            guard lock.asksOnAppear else { return }
            failed = !(await lock.unlock())
        }
    }
}

extension View {
    /// Replaces the view with `ProLockView` while the Pro space is locked. Perso screens pass
    /// their own space and stay open; "Tout" screens pass `nil` and redact their Pro rows with
    /// `proLockRedacted(space:)` instead.
    ///
    /// Apply it outside the screen's `NavigationStack` (on the tab's or the column's root), so
    /// the title, the toolbar and anything pushed go with the content. Applied inside a stack
    /// it still takes the screen's toolbar items away, and hides the navigation bar on iPhone.
    func proLock(space: Space?) -> some View {
        modifier(ProLockModifier(space: space, hidesNavigationBar: true))
    }

    /// A Pro route drawn inside a stack (`RouteView`): covered the same way, its navigation bar
    /// kept so Back still leads out of it.
    func proLockInStack(space: Space?) -> some View {
        modifier(ProLockModifier(space: space, hidesNavigationBar: false))
    }

    /// A Pro row of a "Tout" list while Pro is locked: its text redacted, not readable by
    /// VoiceOver, not tappable nor selectable, and without its actions. Perso rows pass through.
    func proLockRedacted(space: Space?) -> some View {
        modifier(ProLockRedaction(space: space))
    }
}

private struct ProLockModifier: ViewModifier {
    let space: Space?
    let hidesNavigationBar: Bool
    @Environment(AppLock.self) private var lock

    func body(content: Content) -> some View {
        let covered = space == .pro && lock.isLocked
        Group {
            if covered {
                ProLockView()
                    #if os(iOS)
                    .toolbar(hidesNavigationBar ? .hidden : .automatic, for: .navigationBar)
                    #endif
                    .transition(.opacity)
            } else {
                content
            }
        }
        .animation(.default, value: covered)
    }
}

private struct ProLockRedaction: ViewModifier {
    let space: Space?
    @Environment(AppLock.self) private var lock

    func body(content: Content) -> some View {
        let hidden = space == .pro && lock.isLocked
        // `.placeholder`: `.privacy` only hides views marked `privacySensitive()`.
        content
            .redacted(reason: hidden ? .placeholder : [])
            .environment(\.hidesItemActions, hidden)
            .allowsHitTesting(!hidden)
            .selectionDisabled(hidden)
            .accessibilityHidden(hidden)
    }
}

#Preview {
    ProLockView()
        .previewEnvironment()
}
