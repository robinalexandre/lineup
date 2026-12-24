import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// Mon profil (docs/hub-api.md §43): what the person says about themselves and the day's targets
/// their meals are measured against. Every field may stay empty; a suggestion fills the targets
/// only when they take it, and nothing is kept before Enregistrer.
struct HealthProfileScreen: View {
    @Environment(AppModel.self) private var model
    @State private var page: HealthProfilePage?
    @State private var draft = HealthProfileDraft(HealthProfilePage())
    @State private var error: APIError?
    @State private var saving = false

    private var changes: HealthProfilePatch? { page.flatMap { draft.changes(from: $0) } }

    var body: some View {
        Form {
            if let error {
                Section {
                    if case .invalid(let field, _) = error {
                        SettingsNotice(
                            symbol: "exclamationmark.circle.fill", tone: .hub.statusPending,
                            text: HealthProfileCopy.refused(field))
                    } else {
                        AssistantErrorRow(error: error, off: HealthProfileCopy.string("health.off")) {
                            self.error = nil
                            Task { page == nil ? await load() : await save() }
                        }
                    }
                }
            }
            if let page {
                aboutSection(page)
                goalSection
                targetsSection(page)
                weightSection
            } else if error == nil {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
        }
        .settingsForm()
        .navigationTitle(Place.healthProfile.title)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(CommonCopy.save) { Task { await save() } }
                    .disabled(!saving && (changes?.isEmpty ?? true))
                    .showsProgress(saving, expecting: .quick)
            }
        }
        .task { if page == nil { await load() } }
    }

    // MARK: Sections

    private func aboutSection(_ page: HealthProfilePage) -> some View {
        Section {
            if page.weight.isMeasured, let weight = page.weight.value {
                LabeledContent(HealthProfileCopy.string("health.weight")) { Text(HealthProfileCopy.kilos(weight)) }
            } else {
                figure(HealthProfileCopy.string("health.weight"), $draft.weight, unit: "kg", decimal: true)
            }
            figure(HealthProfileCopy.string("health.height"), $draft.height, unit: "cm")
            figure(HealthProfileCopy.string("health.birth_year"), $draft.birthYear)
            choice(HealthProfileCopy.string("health.sex"), $draft.sex, ProfileSex.offered, HealthProfileCopy.sex)
            choice(HealthProfileCopy.string("health.activity"), $draft.activity, ProfileActivity.offered, HealthProfileCopy.activity)
        } header: {
            Text(HealthProfileCopy.string("health.about"))
        } footer: {
            SettingsFooter(HealthProfileCopy.string(page.weight.isMeasured ? "health.about.footer.measured" : "health.about.footer"))
        }
    }

    private var goalSection: some View {
        Section(HealthProfileCopy.string("health.goal")) {
            choice(HealthProfileCopy.string("health.goal.pick"), $draft.goal, ProfileGoal.offered, HealthProfileCopy.goal)
            TextField(HealthProfileCopy.string("health.goal.words"), text: $draft.goalWords, axis: .vertical)
                .lineLimit(1...3)
                .onChange(of: draft.goalWords) { _, words in
                    if words.count > HealthProfileDraft.wordsLimit { draft.goalWords = String(words.prefix(HealthProfileDraft.wordsLimit)) }
                }
        }
    }

    private func targetsSection(_ page: HealthProfilePage) -> some View {
        Section {
            band(HealthProfileCopy.string("health.calories"), $draft.kcalLow, $draft.kcalHigh, unit: "kcal", target: page.targets.kcal)
            band(HealthProfileCopy.string("health.protein"), $draft.proteinLow, $draft.proteinHigh, unit: "g", target: page.targets.proteinG)
            suggestion(page.suggested)
        } header: {
            Text(HealthProfileCopy.string("health.targets"))
        } footer: {
            SettingsFooter(HealthProfileCopy.string(fromServer(page) ? "health.targets.footer.server" : "health.targets.footer"))
        }
    }

    private var weightSection: some View {
        Section {
            Toggle(HealthProfileCopy.string("health.unasked"), isOn: $draft.weightUnasked)
        } footer: {
            SettingsFooter(HealthProfileCopy.string("health.unasked.footer"))
        }
    }

    /// The server's own targets, in force until the person sets theirs.
    private func fromServer(_ page: HealthProfilePage) -> Bool {
        page.targets.kcal?.isFromServer == true || page.targets.proteinG?.isFromServer == true
    }

    @ViewBuilder private func suggestion(_ suggested: HealthProfilePage.Suggestion) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(HealthProfileCopy.string("health.suggested")).font(.hub.rowTitle.weight(.semibold))
            if suggested.held == "minor" {
                note(HealthProfileCopy.string("health.held.minor"))
            } else {
                let bands = [suggested.kcal.map(HealthProfileCopy.kcal), suggested.proteinG.map(HealthProfileCopy.grams)].compactMap { $0 }
                if !bands.isEmpty {
                    Text(bands.joined(separator: " · ")).font(.hub.body.monospacedDigit())
                }
                if suggested.held == "underweight" { note(HealthProfileCopy.string("health.held.underweight")) }
                if let missing = HealthProfileCopy.missing(suggested.missing) { note(missing) }
                if !bands.isEmpty {
                    Button(HealthProfileCopy.string("health.suggested.use")) { draft.use(suggested) }
                        .buttonStyle(.borderless)
                        .font(.hub.rowContext.weight(.semibold))
                }
            }
            note(HealthProfileCopy.string("health.suggested.estimate"))
        }
        .padding(.vertical, Spacing.xxs)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.hub.rowContext).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Rows

    private func field(_ title: String, _ text: Binding<String>, prompt: String = "–", decimal: Bool = false) -> some View {
        TextField(title, text: text, prompt: Text(prompt))
            .labelsHidden()
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            #if os(iOS)
            .keyboardType(decimal ? .decimalPad : .numberPad)
            #endif
    }

    private func figure(_ title: String, _ text: Binding<String>, unit: String = "", decimal: Bool = false) -> some View {
        LabeledContent(title) {
            HStack(spacing: Spacing.xs) {
                field(title, text, decimal: decimal)
                if !unit.isEmpty { Text(verbatim: unit).foregroundStyle(.secondary) }
            }
        }
    }

    private func band(
        _ title: String, _ low: Binding<String>, _ high: Binding<String>, unit: String, target: HealthProfilePage.Target?
    ) -> some View {
        let inForce = target.flatMap { $0.isFromServer ? $0.band : nil }
        return LabeledContent(title) {
            HStack(spacing: Spacing.xs) {
                field(HealthProfileCopy.string("health.target.low \(title)"), low, prompt: inForce.map { HealthProfileCopy.number($0.low) } ?? "–")
                    .frame(maxWidth: 64)
                Text(verbatim: "–").foregroundStyle(.secondary).accessibilityHidden(true)
                field(HealthProfileCopy.string("health.target.high \(title)"), high, prompt: inForce.map { HealthProfileCopy.number($0.high) } ?? "–")
                    .frame(maxWidth: 64)
                Text(verbatim: unit).foregroundStyle(.secondary)
            }
        }
    }

    private func choice<Value: Hashable>(
        _ title: String, _ selection: Binding<Value?>, _ values: [Value], _ name: @escaping (Value) -> String
    ) -> some View {
        Picker(title, selection: selection) {
            Text(HealthProfileCopy.string("health.unset")).tag(Value?.none)
            ForEach(values, id: \.self) { Text(name($0)).tag(Value?.some($0)) }
        }
    }

    // MARK: Loading

    private func load() async {
        do throws(APIError) {
            show(try await model.repository.client.send(Routes.HealthProfiles.page()))
        } catch {
            self.error = error
        }
    }

    private func save() async {
        guard let changes, !changes.isEmpty else { return }
        saving = true
        defer { saving = false }
        do throws(APIError) {
            show(try await model.repository.client.send(Routes.HealthProfiles.save(changes)))
            // The journal, its gauges and Aujourd'hui are measured against the new targets.
            await model.userRefresh(.perso)
        } catch {
            withAnimation { self.error = error }
        }
    }

    private func show(_ page: HealthProfilePage) {
        self.page = page
        draft = HealthProfileDraft(page)
        error = nil
    }
}

#Preview {
    NavigationStack { HealthProfileScreen() }
        .previewEnvironment()
}
