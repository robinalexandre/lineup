import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// Données: the outbox, the cache and its size, the sources and how fresh they are.
struct DataSettings: View {
    @Environment(SettingsStore.self) private var settings
    @State private var confirmClear = false
    @State private var refreshError: APIError?

    var body: some View {
        Form {
            #if os(macOS)
            OutboxSections()
            #else
            Section {
                NavigationLink(value: SettingsRoute.outbox) {
                    LabeledContent {
                        Text(outboxValue)
                            .foregroundStyle(settings.outbox.isEmpty ? Color.secondary : Color.hub.statusPendingText)
                            .monospacedDigit()
                    } label: {
                        Label(SettingsCopy.string("settings.data.outbox"), systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                if settings.failedCount > 0 {
                    SettingsNotice(
                        symbol: "exclamationmark.triangle.fill", tone: .hub.statusPending,
                        text: SettingsCopy.string("settings.data.outbox.failed \(settings.failedCount)"))
                }
            } footer: {
                SettingsFooter(SettingsCopy.string("settings.data.outbox.footer"))
            }
            #endif

            Section {
                LabeledContent {
                    if let bytes = settings.cacheBytes {
                        Text(SettingsCopy.bytes(bytes)).monospacedDigit()
                    } else {
                        ProgressView().controlSize(.small)
                    }
                } label: {
                    Label(SettingsCopy.string("settings.data.cache"), systemImage: "internaldrive")
                }
                Button(role: .destructive) {
                    confirmClear = true
                } label: {
                    Label(SettingsCopy.string("settings.data.clear"), systemImage: "trash")
                        .foregroundStyle(Color.hub.statusAttentionText)
                }
            } header: {
                Text(SettingsCopy.string("settings.data.storage"))
            } footer: {
                SettingsFooter(SettingsCopy.string("settings.data.retention"))
            }

            Section {
                SettingsLoadState(state: settings.overview, rows: 3) { Task { await settings.refreshOverview() } }
                if let sources = settings.sources {
                    ForEach(SettingsFreshness.rows(sources), id: \.source) { row in
                        SettingsSourceRow(source: row.source, freshness: row.freshness, skip: skip(for: row.source))
                    }
                }
                if let error = settings.overview.error, settings.overview.value != nil {
                    SettingsErrorRow(error: error, lastSync: settings.overview.fetchedAt) { Task { await settings.refreshOverview() } }
                }
                if let refreshError {
                    SettingsErrorRow(error: refreshError) { refresh() }
                }
                Button(action: refresh) {
                    HStack(spacing: Spacing.s) {
                        Label(SettingsCopy.string("settings.data.refresh"), systemImage: "arrow.clockwise")
                        if settings.isRefreshingSources {
                            Spacer()
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(settings.isRefreshingSources)
            } header: {
                Text(SettingsCopy.string("settings.data.sources"))
            } footer: {
                SettingsFooter(SettingsCopy.string("settings.data.sources.footer"))
            }
        }
        .task {
            await settings.refreshLocal()
            await settings.refreshOverview()
        }
        .confirmationDialog(SettingsCopy.string("settings.data.clear.title"), isPresented: $confirmClear, titleVisibility: .visible) {
            Button(SettingsCopy.string("settings.data.clear"), role: .destructive) {
                Task { await settings.clearCache() }
            }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: {
            Text(SettingsCopy.string("settings.data.clear.message"))
        }
    }

    private var outboxValue: String {
        settings.outbox.isEmpty ? SettingsCopy.string("settings.data.outbox.none") : "\(settings.outbox.count)"
    }

    private func skip(for source: FreshnessSource) -> RefreshSkip? {
        let key: Source =
            switch source {
            case .github: .github
            case .work: .ado
            case .notes: .notes
            case .kb: .kb
            case .sessions: .unknown
            }
        return settings.lastRefresh?.skip(for: key)
    }

    private func refresh() {
        refreshError = nil
        Task {
            do throws(APIError) { try await settings.refreshSources() } catch { withAnimation { refreshError = error } }
        }
    }
}

/// A source: its name, who read it last and when, its chip, and why a refresh skipped it.
struct SettingsSourceRow: View {
    let source: FreshnessSource
    let freshness: SourceFreshness
    var skip: RefreshSkip?

    var body: some View {
        let value = SettingsFreshness.freshness(source, freshness)
        let now = HubClock.now
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            SettingsGlyphColumn {
                Image(systemName: SettingsFreshness.symbol(source))
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(source.name)
                    .font(.hub.rowTitle)
                Text(value.detailText(now: now))
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
                if let skip {
                    Text(SettingsCopy.skip(skip))
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                if !freshness.errors.isEmpty {
                    Text(freshness.errors.joined(separator: " · "))
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.statusPendingText)
                        .lineLimit(3)
                }
            }
            Spacer(minLength: Spacing.s)
            HStack(spacing: Spacing.xs) {
                Circle()
                    .fill(Self.tone(value.level(now: now)))
                    .frame(width: HubSize.dot, height: HubSize.dot)
                Text(freshness.refreshedAt.map { RelativeAge().compact($0, now: now) } ?? CommonCopy.string("freshness.never"))
                    .font(.hub.rowContext.monospacedDigit())
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            .fixedSize()
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(value.spokenText(now: now))
    }

    /// Plain while fresh, amber once aging, red past the banner threshold (DESIGN §4.4).
    static func tone(_ level: HubDesign.FreshnessLevel) -> Color {
        switch level {
        case .fresh: .hub.statusOk
        case .aging: .hub.statusPending
        case .stale: .hub.statusAttention
        }
    }
}

#Preview {
    NavigationStack { SettingsRootView(route: .section(.data)) }
        .previewEnvironment()
}
