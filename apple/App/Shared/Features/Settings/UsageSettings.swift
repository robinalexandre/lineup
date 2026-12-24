import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// Réglages › Bilan d'usage (hub-api.md §35): which screens and actions are used, which loads are
/// slow and whether a notification led to its screen. Names, counts and durations only, kept on the
/// person's own hub: the screen says so first. It shows after a few days of use; "Effacer" and the
/// switch that turns the whole record off are confirmed, and the retention is an optimistic write.
struct UsageAnalyticsSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var days = 30
    @State private var summary: Loadable<UsageSummary> = .empty
    @State private var held: UsageSettings?
    @State private var confirmsClear = false
    @State private var confirmsOff = false
    @State private var isWorking = false
    @State private var turningOff = false
    private var clearing: Bool { isWorking && !turningOff }

    var body: some View {
        Form {
            Section {
                SettingsNotice(symbol: "lock.shield", tone: .secondary, text: UsageStatsCopy.string("usage.intro"))
            }
            Section {
                Picker(UsageStatsCopy.string("usage.window"), selection: $days) {
                    ForEach(UsageSummary.windows, id: \.self) { value in
                        Text(UsageStatsCopy.window(value)).tag(value)
                    }
                }
                .pickerStyle(.segmented)
            }
            Section {
                SettingsLoadState(state: summary, rows: 3) { Task { await load() } }
                if case .failed(let error, let last) = summary, last != nil {
                    SettingsErrorRow(error: error) { Task { await load() } }
                }
                if let value = summary.value, value.events == 0 {
                    SettingsNotice(symbol: "chart.bar", tone: .secondary, text: UsageStatsCopy.string("usage.empty"))
                }
            }
            if let value = summary.value, value.events > 0 {
                content(value)
            }
            retentionSection
            Section {
                Button(role: .destructive) {
                    confirmsClear = true
                } label: {
                    Label(UsageStatsCopy.string("usage.clear"), systemImage: "trash")
                }
                .disabled(!clearing && (isWorking || (held?.events ?? summary.value?.events ?? 0) == 0))
                .showsProgress(clearing, expecting: .quick)
                if !model.mode.isMock {
                    Button(role: .destructive) {
                        confirmsOff = true
                    } label: {
                        Label(UsageStatsCopy.string("usage.off"), systemImage: "eye.slash")
                    }
                    .disabled(clearing)
                    .showsProgress(turningOff)
                }
            } footer: {
                SettingsFooter(UsageStatsCopy.string("usage.off.footer"))
            }
        }
        .task(id: days) { await load() }
        .task { await loadSettings() }
        .confirmationDialog(UsageStatsCopy.string("usage.clear.confirm.title"), isPresented: $confirmsClear, titleVisibility: .visible) {
            Button(UsageStatsCopy.string("usage.clear.confirm.action"), role: .destructive) { Task { await clear() } }
        } message: {
            Text(UsageStatsCopy.string("usage.clear.confirm.message"))
        }
        .confirmationDialog(UsageStatsCopy.string("usage.off.confirm.title"), isPresented: $confirmsOff, titleVisibility: .visible) {
            Button(UsageStatsCopy.string("usage.off.confirm.action"), role: .destructive) { Task { await turnOff() } }
        } message: {
            Text(UsageStatsCopy.string("usage.off.confirm.message"))
        }
    }

    @ViewBuilder private func content(_ value: UsageSummary) -> some View {
        ranking(value.screens.most, header: "usage.screens.most")
        ranking(value.screens.least, header: "usage.screens.least")
        ranking(value.actions.most, header: "usage.actions.most")
        ranking(value.actions.least, header: "usage.actions.least")
        if !value.slow.isEmpty {
            Section {
                ForEach(value.slow) { row in
                    LabeledContent(UsageStatsCopy.title(of: row.name)) {
                        Text(UsageStatsCopy.string("usage.slow.row \(UsageStatsCopy.seconds(row.medianMs)) \(UsageStatsCopy.seconds(row.p90Ms))"))
                            .foregroundStyle(Color.hub.rowSecondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text(UsageStatsCopy.string("usage.slow.header"))
            } footer: {
                SettingsFooter(UsageStatsCopy.string("usage.slow.footer"))
            }
        }
        if !value.notifications.isEmpty {
            Section {
                ForEach(value.notifications) { row in
                    LabeledContent(UsageStatsCopy.title(of: row.name)) {
                        Text(UsageStatsCopy.string("usage.notifications.row \(row.followed) \(row.opened)"))
                            .foregroundStyle(Color.hub.rowSecondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text(UsageStatsCopy.string("usage.notifications.header"))
            } footer: {
                SettingsFooter(UsageStatsCopy.string("usage.notifications.footer"))
            }
        }
    }

    @ViewBuilder private func ranking(_ rows: [UsageCount], header: String.LocalizationValue) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    LabeledContent(UsageStatsCopy.title(of: row.name)) {
                        Text(row.count, format: .number.locale(.hub)).foregroundStyle(Color.hub.rowSecondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text(UsageStatsCopy.string(header))
            }
        }
    }

    @ViewBuilder private var retentionSection: some View {
        if let held {
            Section {
                Picker(UsageStatsCopy.string("usage.retention"), selection: retention(held)) {
                    ForEach(held.retentionOptions, id: \.self) { value in
                        Text(UsageStatsCopy.retention(value)).tag(value)
                    }
                }
            } footer: {
                SettingsFooter(UsageStatsCopy.string("usage.retention.footer"))
            }
        }
    }

    private func retention(_ current: UsageSettings) -> Binding<Int> {
        Binding(
            get: { held?.retentionDays ?? current.retentionDays },
            set: { days in Task { await setRetention(days, from: current) } })
    }

    // MARK: Loading and writes

    private func load() async {
        let client = model.repository.client
        do {
            summary = .fresh(try await client.send(Routes.Usage.summary(days: days)), at: Date())
        } catch {
            summary = .failed(error, lastValue: summary.value)
        }
    }

    private func loadSettings() async {
        held = try? await model.repository.client.send(Routes.Usage.settings())
    }

    /// The picker shows the new value at once; a refusal puts the old one back with its toast (DESIGN §4.5).
    private func setRetention(_ days: Int, from current: UsageSettings) async {
        guard days != held?.retentionDays else { return }
        let before = held ?? current
        var wanted = before
        wanted.retentionDays = days
        _ = await model.repository.mutate(
            UsageStatsCopy.string("usage.retention"), Routes.Usage.setRetention(days: days), queues: false,
            apply: { held = wanted }, rollback: { held = before }, settle: { held = $0 })
        await load()
    }

    /// Confirmed: nothing changes before the hub answers.
    private func clear() async {
        isWorking = true
        defer { isWorking = false }
        do {
            _ = try await model.repository.client.send(Routes.Usage.forget())
            summary = .fresh(UsageSummary(days: days), at: Date())
            held?.events = 0
            model.toasts.show(ToastItem(UsageStatsCopy.string("usage.clear.done"), symbol: "checkmark.circle.fill"))
        } catch {
            model.toasts.show(ToastItem(FeatureSwitching.message(for: error), symbol: "exclamationmark.triangle.fill"))
        }
    }

    /// Turns the feature off for every device: the apps stop sending and the hub drops what it kept.
    private func turnOff() async {
        isWorking = true
        turningOff = true
        defer {
            isWorking = false
            turningOff = false
        }
        do {
            _ = try await FeatureSwitching.turn(HubFeature.usageAnalytics.rawValue, on: false, model: model)
            model.toasts.show(ToastItem(UsageStatsCopy.string("usage.off.done"), symbol: "eye.slash"))
            dismiss()
        } catch {
            model.toasts.show(ToastItem(FeatureSwitching.message(for: error), symbol: "exclamationmark.triangle.fill"))
        }
    }
}

#Preview {
    NavigationStack { SettingsRootView(route: .section(.usage)) }
        .previewEnvironment()
}
