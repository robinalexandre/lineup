import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// "En attente d'envoi" (ARCHITECTURE §5): the writes that could not reach the hub, in the
/// order they will be sent. The ones the hub refused wait for "Réessayer" or "Abandonner".
struct OutboxView: View {
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        Form {
            OutboxSections()
        }
        .settingsForm()
        .navigationTitle(SettingsCopy.string("settings.data.outbox"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await settings.refreshLocal() }
        .refreshable { await settings.flushOutbox() }
    }
}

/// The outbox's groups, for the iPhone screen and inline in the Mac's Données tab.
struct OutboxSections: View {
    @Environment(SettingsStore.self) private var settings
    @State private var abandoning: Outbox.Entry?
    @State private var lastFlush: Outbox.FlushResult?

    var body: some View {
        let failed = settings.outbox.filter(\.isFailed)
        let pending = settings.outbox.filter { !$0.isFailed }
        Group {
            if settings.outbox.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Label(SettingsCopy.string("settings.outbox.empty"), systemImage: "checkmark.icloud.fill")
                            .font(.hub.rowTitle)
                            .foregroundStyle(Color.hub.statusOkText)
                        Text(SettingsCopy.string("settings.outbox.empty.detail"))
                            .font(.hub.rowContext)
                            .foregroundStyle(Color.hub.rowSecondary)
                    }
                    .padding(.vertical, Spacing.xs)
                } header: {
                    #if os(macOS)
                    Text(SettingsCopy.string("settings.data.outbox"))
                    #endif
                }
            }

            if !failed.isEmpty {
                Section {
                    ForEach(failed) { entry in
                        SettingsOutboxRow(entry: entry, abandon: { abandoning = entry }) {
                            Task { lastFlush = nil; await settings.retry(entry) }
                        }
                    }
                } header: {
                    Text(SettingsCopy.string("settings.outbox.failed"))
                } footer: {
                    SettingsFooter(SettingsCopy.string("settings.outbox.failed.footer"))
                }
            }

            if !pending.isEmpty {
                Section {
                    ForEach(pending) { entry in
                        SettingsOutboxRow(entry: entry, abandon: { abandoning = entry }, retry: nil)
                    }
                    Button {
                        Task { lastFlush = await settings.flushOutbox() }
                    } label: {
                        HStack(spacing: Spacing.s) {
                            Label(SettingsCopy.string("settings.outbox.send"), systemImage: "paperplane.fill")
                            if settings.isFlushing {
                                Spacer()
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(settings.isFlushing)
                    if let stopped = lastFlush?.stoppedBy {
                        SettingsNotice(
                            symbol: ErrorCopy.symbol(for: stopped.settingsErrorCase()), tone: .hub.statusPending,
                            text: SettingsCopy.string("settings.outbox.stopped \(ErrorCopy.message(for: stopped.settingsErrorCase()))"))
                    }
                } header: {
                    Text(SettingsCopy.string("settings.outbox.pending"))
                } footer: {
                    SettingsFooter(SettingsCopy.string("settings.outbox.pending.footer"))
                }
            }
        }
        .confirmationDialog(
            SettingsCopy.string("settings.outbox.abandon.title \(abandoning?.label ?? "")"),
            isPresented: Binding { abandoning != nil } set: { if !$0 { abandoning = nil } },
            titleVisibility: .visible, presenting: abandoning
        ) { entry in
            Button(SettingsCopy.string("settings.outbox.abandon"), role: .destructive) {
                Task { await settings.abandon(entry) }
            }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: { _ in
            Text(SettingsCopy.string("settings.outbox.abandon.message"))
        }
    }
}

/// One write: what it is ("Repas de 12:40"), when it was made, how often it was tried, and,
/// when the hub refused it, why, with "Réessayer" and "Abandonner".
struct SettingsOutboxRow: View {
    let entry: Outbox.Entry
    let abandon: @MainActor () -> Void
    let retry: (@MainActor () -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                SettingsGlyphColumn {
                    Image(systemName: entry.isFailed ? "exclamationmark.triangle.fill" : "arrow.triangle.2.circlepath")
                        .foregroundStyle(entry.isFailed ? Color.hub.statusPending : .secondary)
                }
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(entry.label)
                        .font(.hub.rowTitle)
                    Text(context)
                        .font(.hub.rowContext)
                        .foregroundStyle(Color.hub.rowSecondary)
                    if let failure = entry.failure {
                        Text(failure.settingsMessage)
                            .font(.hub.rowContext)
                            .foregroundStyle(Color.hub.statusPendingText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack(alignment: .top, spacing: Spacing.m) {
                SettingsGlyphColumn { Color.clear.frame(height: 1) }
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.s)) : AnyLayout(HStackLayout(spacing: Spacing.l))
                layout {
                    if let retry {
                        Button(CommonCopy.retry, systemImage: "arrow.clockwise", action: retry)
                            .buttonStyle(.bordered)
                    }
                    Button(SettingsCopy.string("settings.outbox.abandon"), role: .destructive, action: abandon)
                        .buttonStyle(.borderless)
                        .foregroundStyle(Color.hub.statusAttentionText)
                }
                .font(.hub.rowContext.weight(.semibold))
                .controlSize(.small)
            }
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
        .accessibilityActions {
            if let retry { Button(CommonCopy.retry, action: retry) }
            Button(SettingsCopy.string("settings.outbox.abandon"), action: abandon)
        }
        .contextMenu {
            if let retry { Button(CommonCopy.retry, systemImage: "arrow.clockwise", action: retry) }
            abandonButton
        }
        .swipeActions(edge: .trailing) {
            abandonButton
        }
    }

    private var abandonButton: some View {
        Button(SettingsCopy.string("settings.outbox.abandon"), systemImage: "xmark", role: .destructive, action: abandon)
    }

    private var context: String {
        let made = SettingsCopy.string("settings.outbox.made \(RelativeAge().ago(entry.createdAt, now: HubClock.now))")
        guard entry.attempts > 0 else { return made }
        return made + " · " + SettingsCopy.string("settings.outbox.attempts \(entry.attempts)")
    }
}

#Preview {
    NavigationStack { SettingsRootView(route: .outbox) }
        .previewEnvironment()
}
