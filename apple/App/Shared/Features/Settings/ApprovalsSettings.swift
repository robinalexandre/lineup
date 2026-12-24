import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// Autorisations: the writes the assistant makes without asking (standing approvals). Whether they
/// apply and after how many approvals she asks, the active grants (each taken back), the kinds
/// of writes being counted, and those the user said no to, which can be granted from here.
/// Folder, list and supplier names inside a rule are the user's: plain text only.
struct ApprovalsSettings: View {
    @Environment(AppModel.self) private var model
    @State private var overview: AutonomyOverview?
    @State private var loaded = false
    @State private var error: APIError?
    @State private var revoking: StandingGrant?
    @State private var granting: DeclinedPattern?
    @State private var revokingNow: StandingGrant.ID?
    @State private var grantingNow: DeclinedPattern.ID?

    var body: some View {
        Form {
            if let error {
                Section {
                    AssistantErrorRow(error: error, off: SettingsCopy.string("settings.approvals.off")) {
                        self.error = nil
                        Task { await load() }
                    }
                }
            }
            if !loaded && error == nil {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
            if let overview {
                settingsSection(overview.settings)
                grantsSection(overview.grants)
                if !overview.counting.isEmpty { countingSection(overview.counting, threshold: overview.settings.threshold) }
                if !overview.declined.isEmpty { declinedSection(overview.declined) }
            }
        }
        .settingsForm()
        .navigationTitle(SettingsCopy.string("settings.approvals.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog(
            SettingsCopy.string("settings.approvals.revoke.title"), isPresented: isRevoking, titleVisibility: .visible,
            presenting: revoking
        ) { grant in
            Button(SettingsCopy.string("settings.approvals.revoke"), role: .destructive) { Task { await revoke(grant) } }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: { grant in
            Text(SettingsCopy.string("settings.approvals.revoke.message \(grant.rule)"))
        }
        .confirmationDialog(
            SettingsCopy.string("settings.approvals.grant.title"), isPresented: isGranting, titleVisibility: .visible,
            presenting: granting
        ) { pattern in
            Button(SettingsCopy.string("settings.approvals.grant")) { Task { await grant(pattern) } }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: { pattern in
            Text(SettingsCopy.string("settings.approvals.grant.message \(pattern.rule)"))
        }
    }

    private func settingsSection(_ settings: AutonomySettings) -> some View {
        Section {
            Toggle(isOn: Binding(get: { settings.enabled }, set: { on in Task { await update(AutonomySettingsUpdate(enabled: on)) } })) {
                Label(SettingsCopy.string("settings.approvals.enabled"), systemImage: "checkmark.seal.fill")
            }
            .tint(Color.hub.tint)
            Stepper(
                value: Binding(
                    get: { settings.threshold }, set: { value in Task { await update(AutonomySettingsUpdate(threshold: value)) } }),
                in: AutonomySettings.thresholds
            ) {
                LabeledContent(
                    SettingsCopy.string("settings.approvals.threshold"),
                    value: SettingsCopy.string("settings.approvals.threshold.value \(settings.threshold)"))
            }
        } footer: {
            SettingsFooter(SettingsCopy.string("settings.approvals.explainer"))
        }
    }

    private func grantsSection(_ grants: [StandingGrant]) -> some View {
        Section {
            if grants.isEmpty {
                Text(SettingsCopy.string("settings.approvals.grants.empty"))
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            ForEach(grants) { grant in
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(grant.rule.sentenceCased)
                            .font(.hub.rowTitle)
                        Text(grant.label)
                            .font(.hub.rowContext)
                            .foregroundStyle(Color.hub.rowSecondary)
                        Text(Self.uses(grant))
                            .font(.footnote)
                            .foregroundStyle(Color.hub.rowSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button(SettingsCopy.string("settings.approvals.revoke"), role: .destructive) { revoking = grant }
                        .buttonStyle(.borderless)
                        .font(.hub.rowContext.weight(.semibold))
                        .showsProgress(revokingNow == grant.id, expecting: .quick)
                }
            }
        } header: {
            Text(SettingsCopy.string("settings.approvals.grants"))
        }
    }

    private func countingSection(_ counting: [CountedPattern], threshold: Int) -> some View {
        Section {
            ForEach(counting) { item in
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(item.rule.sentenceCased)
                        .font(.hub.rowTitle)
                    Text(
                        item.asked
                            ? SettingsCopy.string("settings.approvals.asked")
                            : SettingsCopy.string("settings.approvals.count \(min(item.count, threshold)) \(threshold)")
                    )
                    .font(.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                }
            }
        } header: {
            Text(SettingsCopy.string("settings.approvals.counting"))
        } footer: {
            SettingsFooter(SettingsCopy.string("settings.approvals.counting.footer"))
        }
    }

    private func declinedSection(_ declined: [DeclinedPattern]) -> some View {
        Section {
            ForEach(declined) { item in
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    Text(item.rule.sentenceCased)
                        .font(.hub.rowTitle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(SettingsCopy.string("settings.approvals.grant")) { granting = item }
                        .buttonStyle(.borderless)
                        .font(.hub.rowContext.weight(.semibold))
                        .showsProgress(grantingNow == item.id, expecting: .quick)
                }
            }
        } header: {
            Text(SettingsCopy.string("settings.approvals.declined"))
        } footer: {
            SettingsFooter(SettingsCopy.string("settings.approvals.declined.footer"))
        }
    }

    private static func uses(_ grant: StandingGrant) -> String {
        guard grant.uses > 0 else { return SettingsCopy.string("settings.approvals.uses.none") }
        let last = grant.lastUsedAt.map { RelativeAge().ago($0, now: HubClock.now) } ?? ""
        return SettingsCopy.string("settings.approvals.uses \(grant.uses) \(last)")
    }

    private var isRevoking: Binding<Bool> {
        Binding { revoking != nil } set: { if !$0 { revoking = nil } }
    }

    private var isGranting: Binding<Bool> {
        Binding { granting != nil } set: { if !$0 { granting = nil } }
    }

    // MARK: Hub

    private var client: any HubClientProtocol { model.repository.client }

    private func load() async {
        do throws(APIError) {
            overview = try await client.send(Routes.Autonomy.overview())
            error = nil
        } catch {
            self.error = error
        }
        loaded = true
    }

    /// The switch and the stepper answer at once; a refusal puts them back with its toast.
    private func update(_ update: AutonomySettingsUpdate) async {
        guard let before = overview?.settings else { return }
        var wanted = before
        wanted.enabled = update.enabled ?? before.enabled
        wanted.threshold = update.threshold ?? before.threshold
        await model.repository.mutate(
            SettingsCopy.string("settings.approvals.title"), Routes.Autonomy.updateSettings(update), queues: false,
            apply: { overview?.settings = wanted }, rollback: { overview?.settings = before }, settle: { overview?.settings = $0 })
    }

    private func revoke(_ grant: StandingGrant) async {
        revokingNow = grant.id
        defer { revokingNow = nil }
        do throws(APIError) {
            _ = try await client.send(Routes.Autonomy.revoke(grant.id))
        } catch {
            withAnimation { self.error = error }
            return
        }
        await load()
    }

    private func grant(_ pattern: DeclinedPattern) async {
        grantingNow = pattern.id
        defer { grantingNow = nil }
        do throws(APIError) {
            _ = try await client.send(Routes.Autonomy.grant(GrantForm(tool: pattern.tool, pattern: pattern.pattern)))
        } catch {
            withAnimation { self.error = error }
            return
        }
        await load()
    }
}

#Preview {
    NavigationStack { SettingsRootView(route: .approvals) }
        .previewEnvironment()
}
