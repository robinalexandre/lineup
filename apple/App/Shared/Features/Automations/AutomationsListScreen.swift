import HubAPI
import HubCore
import HubDesign
import HubStore
import Observation
import SwiftUI

/// A change made on one screen that the other must read again: the detail turned one on, ran
/// it or deleted it, the form made one.
@MainActor @Observable
final class AutomationsChanges {
    static let shared = AutomationsChanges()
    private(set) var version = 0

    func changed() { version += 1 }
}

/// Automatisations (hub-api.md §34), behind Sessions: each automation with where it goes, when,
/// its next run, its last run and its switch. Every one is made off.
struct AutomationsListScreen: View {
    @Environment(AppModel.self) private var model
    @State private var page: AutomationsPage?
    @State private var loaded = false
    @State private var error: APIError?
    @State private var creating = false
    private let changes = AutomationsChanges.shared

    var body: some View {
        Form {
            if let error {
                Section {
                    if let words = AutomationsCopy.refusal(error) {
                        SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: words)
                    } else {
                        SettingsErrorRow(error: error) {
                            self.error = nil
                            Task { await load() }
                        }
                    }
                }
            }
            if !loaded && error == nil {
                Section {
                    ForEach(0..<3, id: \.self) { SkeletonRow(seed: $0, density: .compact).shimmering() }
                }
            }
            if let page {
                if page.automations.isEmpty {
                    emptySection
                } else {
                    Section {
                        ForEach(page.automations) { automation in
                            AutomationListRow(
                                automation: automation, isOn: binding(for: automation),
                                route: .sessions(.automation(id: automation.id)))
                        }
                    } footer: {
                        if let zone = page.timezone {
                            SettingsFooter(AutomationsCopy.string("automations.list.footer \(zone)"))
                        }
                    }
                }
            }
        }
        .settingsForm()
        .navigationTitle(AutomationsCopy.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.automatic)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { creating = true } label: {
                    Label(AutomationsCopy.string("automations.new"), systemImage: "plus")
                }
                .disabled(page?.isFull ?? true)
                .help(page?.isFull == true ? AutomationsCopy.string("automations.error.too_many") : "")
                .accessibilityIdentifier("NewAutomation")
            }
        }
        .task(id: changes.version) { await load() }
        .refreshable { await load() }
        .sheet(isPresented: $creating) {
            NavigationStack {
                AutomationFormView(automation: nil, page: page ?? AutomationsPage()) { made in
                    changes.changed()
                    model.router.open(.sessions(.automation(id: made.id)))
                }
            }
        }
    }

    private var emptySection: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(AutomationsCopy.string("automations.empty.title"))
                    .font(.hub.rowTitle.weight(.semibold))
                Text(AutomationsCopy.string("automations.empty.text"))
                    .font(.hub.rowContext)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, Spacing.xxs)
            Button(AutomationsCopy.string("automations.new"), systemImage: "plus") { creating = true }
        }
    }

    /// The switch shows the change at once; a refusal puts it back and the toast says why.
    private func binding(for automation: Automation) -> Binding<Bool> {
        Binding {
            page?.automations.first { $0.id == automation.id }?.enabled ?? automation.enabled
        } set: { on in
            Task { await setEnabled(automation.id, on) }
        }
    }

    private func setEnabled(_ id: String, _ on: Bool) async {
        guard let before = page?.automations.first(where: { $0.id == id }) else { return }
        func put(_ value: Automation) {
            if let index = page?.automations.firstIndex(where: { $0.id == id }) { page?.automations[index] = value }
        }
        var wanted = before
        wanted.enabled = on
        let outcome = await model.repository.mutate(
            before.name, Routes.Automations.setEnabled(id, on), queues: false,
            apply: { put(wanted) }, rollback: { put(before) }, settle: { put($0.automation) },
            reason: { AutomationsCopy.refusal($0) })
        if !outcome.isRolledBack { changes.changed() }
    }

    private func load() async {
        do throws(APIError) {
            page = try await model.repository.client.send(Routes.Automations.list())
            error = nil
        } catch {
            self.error = error
        }
        loaded = true
    }
}

/// An automation in the list: its name, where it goes, when, its next and its last run, and its
/// switch beside the link.
struct AutomationListRow: View {
    let automation: Automation
    @Binding var isOn: Bool
    let route: Route

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.s) {
            PaneLink(value: route) {
                AutomationSummary(automation: automation)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
            Toggle(isOn: $isOn) {
                Text(AutomationsCopy.string("automations.switch.a11y \(automation.name)"))
            }
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(Color.hub.tint)
            .accessibilityIdentifier("AutomationSwitch-\(automation.id)")
        }
    }
}

/// The lines of an automation: name, target, trigger, then its next or last run.
struct AutomationSummary: View {
    let automation: Automation

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(automation.name)
                .font(.hub.rowTitle)
                .foregroundStyle(automation.enabled ? .primary : .secondary)
                .lineLimit(2)
            Label(AutomationsCopy.target(automation.target), systemImage: AutomationsCopy.targetSymbol(automation.target))
                .font(.hub.rowContext)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Label(AutomationsCopy.trigger(automation.trigger), systemImage: AutomationsCopy.triggerSymbol(automation.trigger.kind))
                .font(.hub.rowContext)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            if let when = whenLine {
                Text(when)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let run = automation.lastRun {
                LastRunLine(run: run)
            }
        }
        .labelStyle(.titleAndIcon)
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }

    private var whenLine: String? {
        if !automation.enabled { return AutomationsCopy.string("automations.row.off") }
        guard let next = automation.trigger.nextAt else { return nil }
        return AutomationsCopy.string("automations.row.next \(AutomationsCopy.moment(next))")
    }
}

/// "Last run 9 h ago · Done", with the state's glyph.
struct LastRunLine: View {
    let run: AutomationRun

    var body: some View {
        HStack(spacing: Spacing.xs) {
            StatusGlyph(AutomationsCopy.status(run.state))
                .scaleEffect(0.7)
                .frame(width: Spacing.m, height: Spacing.m)
            Text(line)
                .font(.footnote)
                .foregroundStyle(AutomationsCopy.status(run.state).textColor)
                .lineLimit(1)
        }
    }

    private var line: String {
        let state = AutomationsCopy.state(run.state)
        guard let at = run.at else { return AutomationsCopy.string("automations.row.last.state \(state)") }
        return AutomationsCopy.string("automations.row.last \(RelativeAge().ago(at, now: HubClock.now)) \(state)")
    }
}
