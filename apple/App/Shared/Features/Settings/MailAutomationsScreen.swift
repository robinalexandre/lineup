import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// Mails (docs/hub-api.md §25): what the assistant does to the user's mail by itself. The sender
/// rules the code offers once a folder suggestion was accepted twice, the rules (each paused,
/// resumed or deleted after a confirmation), and what they did in the last 30 days, a filing or a
/// flag undone where the hub can. The hub writes the sentences; the folder, account, sender and
/// subject inside them are the user's: plain text only.
struct MailAutomationsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var page: MailRulesPage?
    @State private var activity: MailActivityPage?
    @State private var loaded = false
    @State private var error: APIError?
    @State private var deleting: MailRule?
    @State private var working: Set<String> = []
    /// The choice being sent for each offer.
    @State private var answering: [String: Bool] = [:]
    /// One key per offer answered, kept across a retry so the hub makes the rule once.
    @State private var keys: [String: String] = [:]

    var body: some View {
        Form {
            if let error {
                Section {
                    AssistantErrorRow(error: error, off: SettingsCopy.string("settings.mails.off")) {
                        self.error = nil
                        Task { await load() }
                    }
                }
            }
            if !loaded && error == nil {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
            if let page {
                if !page.applying {
                    Section {
                        SettingsNotice(
                            symbol: "pause.circle.fill", tone: .hub.statusPending, text: SettingsCopy.string("settings.mails.paused"))
                    }
                }
                if !page.offers.isEmpty { offersSection(page.offers) }
                rulesSection(page.rules)
            }
            if let activity { activitySection(activity) }
        }
        .settingsForm()
        .navigationTitle(Place.mails.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.automatic)
        #endif
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog(
            SettingsCopy.string("settings.mails.delete.title"), isPresented: isDeleting, titleVisibility: .visible,
            presenting: deleting
        ) { rule in
            Button(SettingsCopy.string("settings.mails.delete"), role: .destructive) { Task { await delete(rule) } }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: { rule in
            Text(SettingsCopy.string("settings.mails.delete.message \(rule.rule)"))
        }
    }

    // MARK: Sections

    private func offersSection(_ offers: [MailRuleOffer]) -> some View {
        Section {
            ForEach(offers) { offer in
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(offer.question)
                        .font(.hub.rowTitle)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: Spacing.m) {
                        Button(SettingsCopy.string("settings.mails.offer.always")) { Task { await answer(offer, accept: true) } }
                            .buttonStyle(.borderedProminent)
                            .tint(Color.hub.tint)
                            .showsProgress(answering[offer.id] == true)
                        Button(SettingsCopy.string("settings.mails.offer.no")) { Task { await answer(offer, accept: false) } }
                            .buttonStyle(.bordered)
                            .showsProgress(answering[offer.id] == false, expecting: .quick)
                    }
                    .font(.hub.rowContext.weight(.semibold))
                    .disabled(working.contains(offer.id))
                }
                .padding(.vertical, Spacing.xxs)
            }
        } header: {
            Text(SettingsCopy.string("settings.mails.offers"))
        } footer: {
            SettingsFooter(SettingsCopy.string("settings.mails.offers.footer"))
        }
    }

    private func rulesSection(_ rules: [MailRule]) -> some View {
        Section {
            if rules.isEmpty {
                Text(SettingsCopy.string("settings.mails.rules.empty"))
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            ForEach(rules) { rule in
                MailRuleRow(rule: rule, toggle: { on in Task { await setEnabled(rule, on) } })
                    .disabled(working.contains(rule.id))
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(SettingsCopy.string("settings.mails.delete"), systemImage: "trash", role: .destructive) { deleting = rule }
                    }
                    .contextMenu {
                        Button(SettingsCopy.string("settings.mails.delete"), systemImage: "trash", role: .destructive) { deleting = rule }
                    }
                    .accessibilityAction(named: SettingsCopy.string("settings.mails.delete")) { deleting = rule }
            }
        } header: {
            Text(SettingsCopy.string("settings.mails.rules"))
        } footer: {
            SettingsFooter(SettingsCopy.string("settings.mails.rules.footer"))
        }
    }

    private func activitySection(_ activity: MailActivityPage) -> some View {
        Section {
            if activity.activity.isEmpty {
                Text(SettingsCopy.string("settings.mails.activity.empty"))
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            ForEach(activity.activity) { action in
                MailActionRow(action: action, isWorking: working.contains(action.id)) { Task { await undo(action) } }
            }
        } header: {
            Text(SettingsCopy.string("settings.mails.activity \(activity.days)"))
        } footer: {
            SettingsFooter(SettingsCopy.string("settings.mails.activity.footer"))
        }
    }

    private var isDeleting: Binding<Bool> {
        Binding { deleting != nil } set: { if !$0 { deleting = nil } }
    }

    // MARK: Hub

    private var client: any HubClientProtocol { model.repository.client }

    private func load() async {
        do throws(APIError) {
            page = try await client.send(Routes.MailAutomations.rules())
            activity = try await client.send(Routes.MailAutomations.activity())
            error = nil
        } catch {
            self.error = error
        }
        loaded = true
    }

    /// The switch answers at once; a refusal puts it back.
    private func setEnabled(_ rule: MailRule, _ on: Bool) async {
        guard let index = page?.rules.firstIndex(where: { $0.id == rule.id }) else { return }
        page?.rules[index].enabled = on
        working.insert(rule.id)
        defer { working.remove(rule.id) }
        do throws(APIError) {
            let saved = try await client.send(Routes.MailAutomations.setEnabled(rule.id, on)).rule
            if let index = page?.rules.firstIndex(where: { $0.id == rule.id }) { page?.rules[index] = saved }
        } catch {
            if let index = page?.rules.firstIndex(where: { $0.id == rule.id }) { page?.rules[index].enabled = rule.enabled }
            withAnimation { self.error = error }
        }
    }

    private func delete(_ rule: MailRule) async {
        working.insert(rule.id)
        defer { working.remove(rule.id) }
        do throws(APIError) {
            _ = try await client.send(Routes.MailAutomations.delete(rule.id))
        } catch {
            withAnimation { self.error = error }
            return
        }
        withAnimation { page?.rules.removeAll { $0.id == rule.id } }
    }

    private func answer(_ offer: MailRuleOffer, accept: Bool) async {
        let key = keys[offer.id] ?? UUID().uuidString.lowercased()
        keys[offer.id] = key
        working.insert(offer.id)
        answering[offer.id] = accept
        defer {
            working.remove(offer.id)
            answering[offer.id] = nil
        }
        do throws(APIError) {
            let result = try await client.send(Routes.MailAutomations.answer(offer: offer.id, accept: accept, idempotencyKey: key))
            keys[offer.id] = nil
            withAnimation {
                page?.offers.removeAll { $0.id == offer.id }
                if let rule = result.rule, page?.rules.contains(where: { $0.id == rule.id }) == false { page?.rules.insert(rule, at: 0) }
            }
            if accept {
                model.toasts.show(
                    ToastItem(SettingsCopy.string("settings.mails.offer.made"), symbol: "checkmark.circle", symbolColor: .hub.statusOk))
            }
        } catch {
            withAnimation { self.error = error }
        }
    }

    private func undo(_ action: MailAction) async {
        working.insert(action.id)
        defer { working.remove(action.id) }
        do throws(APIError) {
            let undone = try await client.send(Routes.MailAutomations.undo(action.id)).action
            if let index = activity?.activity.firstIndex(where: { $0.id == action.id }) {
                withAnimation { activity?.activity[index] = undone }
            }
            model.toasts.show(
                ToastItem(SettingsCopy.string("settings.mails.undone.toast"), symbol: "arrow.uturn.backward", symbolColor: .hub.statusOk))
        } catch {
            withAnimation { self.error = error }
        }
    }
}

/// A rule: its sentence, when it was made, how many emails it handled and the last one, and its
/// switch. A paused rule reads dimmed.
private struct MailRuleRow: View {
    let rule: MailRule
    let toggle: (Bool) -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { rule.enabled }, set: toggle)) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(rule.rule.sentenceCased)
                    .font(.hub.rowTitle)
                    .foregroundStyle(rule.enabled ? .primary : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if rule.proposes {
                    Text(SettingsCopy.string("settings.mails.rule.proposes"))
                        .font(.hub.rowContext.weight(.semibold))
                        .foregroundStyle(Color.hub.tint)
                    Text(SettingsCopy.string("settings.mails.rule.proposes.why"))
                        .font(.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(Self.created(rule))
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
                Text(Self.uses(rule))
                    .font(.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .lineLimit(2)
            }
        }
        .tint(Color.hub.tint)
        .accessibilityValue(
            rule.enabled ? SettingsCopy.string("settings.mails.rule.enabled") : SettingsCopy.string("settings.mails.rule.paused"))
    }

    private static func created(_ rule: MailRule) -> String {
        var parts: [String] = []
        if let at = rule.createdAt {
            parts.append(SettingsCopy.string("settings.mails.rule.created \(at.formatted(.dateTime.day().month(.abbreviated).locale(.hub)))"))
        }
        if !rule.enabled { parts.append(SettingsCopy.string("settings.mails.rule.paused")) }
        return parts.joined(separator: " · ")
    }

    private static func uses(_ rule: MailRule) -> String {
        guard rule.uses > 0 else { return SettingsCopy.string("settings.mails.rule.unused") }
        let count = rule.kind == .flag
            ? SettingsCopy.string("settings.mails.rule.flagged \(rule.uses)")
            : SettingsCopy.string("settings.mails.rule.filed \(rule.uses)")
        guard let last = rule.last, !last.subject.isEmpty else { return count }
        return "\(count) · \(SettingsCopy.string("settings.mails.rule.last \(last.subject)"))"
    }
}

/// One email handled under a rule: its subject and sender as the chat showed them, what was done
/// and when, and Annuler while the hub can undo it.
private struct MailActionRow: View {
    let action: MailAction
    let isWorking: Bool
    let undo: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(action.subject)
                    .font(.hub.rowTitle)
                    .foregroundStyle(action.isUndone ? .secondary : .primary)
                    .lineLimit(2)
                if !action.from.isEmpty {
                    Text(action.from)
                        .font(.hub.rowContext)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .lineLimit(1)
                }
                Text(line)
                    .font(.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if action.isUndone {
                Text(SettingsCopy.string("settings.mails.undone"))
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
            } else if action.undoable {
                Button(SettingsCopy.string("settings.mails.undo")) { undo() }
                    .buttonStyle(.borderless)
                    .font(.hub.rowContext.weight(.semibold))
                    .showsProgress(isWorking)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var line: String {
        guard let at = action.at else { return action.done }
        return "\(action.done) · \(RelativeAge().ago(at, now: HubClock.now))"
    }
}

#Preview {
    NavigationStack { SettingsRootView(route: .mailsHome) }
        .previewEnvironment()
}
