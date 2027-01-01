import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// Paiements (`payments`, hub-api.md §45): the card the assistant may pay with on a shop's site,
/// each purchase approved on its own card of the chat. The saved card shows its name, its last
/// four digits and its expiry; the number typed here goes to the hub once and is kept nowhere on
/// this device. The security code is never asked here. The hub has payments only with its own key
/// (`PAYMENTS_KEY`) and the user's codes: without them the feature cannot be turned on, and
/// Réglages › Fonctionnalités says what is missing, in the hub's words.
struct PaymentsSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(HubCapabilities.self) private var capabilities
    @Environment(ToastCenter.self) private var toasts
    @State private var state: PaymentsState?
    @State private var loaded = false
    @State private var error: APIError?
    /// The card as typed: held here alone, emptied once saved and when the screen is left.
    @State private var label = ""
    @State private var number = ""
    @State private var expiry = ""
    @State private var holder = ""
    @State private var problem: String?
    @State private var isSaving = false
    @State private var isRemoving = false
    @State private var confirmsRemoval = false

    var body: some View {
        Form {
            Section {
                SettingsNotice(
                    symbol: "creditcard.fill", tone: .hub.tint, text: PaymentsCopy.string("payments.intro \(capabilities.assistantName)"))
                SettingsNotice(symbol: "exclamationmark.triangle.fill", tone: .hub.statusPending, text: PaymentsCopy.string("payments.limit"))
            }
            if let error {
                Section {
                    AssistantErrorRow(error: error, off: PaymentsCopy.string("payments.off")) {
                        self.error = nil
                        Task { await load() }
                    }
                }
            }
            if !loaded && error == nil {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
            if let state {
                cardSection(state.card, reenter: state.reenter)
                formSection(replaces: state.card != nil)
            }
        }
        .settingsForm()
        .navigationTitle(PaymentsCopy.string("payments.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await load() }
        .refreshable { await load() }
        .onDisappear { forget() }
        .confirmationDialog(PaymentsCopy.string("payments.remove.confirm"), isPresented: $confirmsRemoval, titleVisibility: .visible) {
            Button(PaymentsCopy.string("payments.remove"), role: .destructive) { Task { await remove() } }
        }
    }

    // MARK: Sections

    private func cardSection(_ card: SavedCard?, reenter: Bool) -> some View {
        Section {
            if card == nil, reenter {
                SettingsNotice(symbol: "key.fill", tone: .hub.statusPending, text: PaymentsCopy.string("payments.reenter"))
                    .accessibilityIdentifier("PaymentsReenter")
            } else if let card {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    if !card.label.isEmpty {
                        Text(verbatim: card.label)
                            .font(.hub.rowTitle)
                    }
                    Text(PaymentsCopy.string("payments.saved \(card.last4) \(card.expires)"))
                        .font(card.label.isEmpty ? .hub.rowTitle : .hub.rowContext)
                        .foregroundStyle(card.label.isEmpty ? Color.primary : Color.hub.rowSecondary)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("PaymentsSavedCard")
                Button(PaymentsCopy.string("payments.remove"), role: .destructive) { confirmsRemoval = true }
                    .disabled(isRemoving || isSaving)
                    .showsProgress(isRemoving)
                    .accessibilityIdentifier("PaymentsRemove")
            } else {
                Text(PaymentsCopy.string("payments.none"))
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .accessibilityIdentifier("PaymentsNone")
            }
        } header: {
            Text(PaymentsCopy.string("payments.card"))
        }
    }

    private func formSection(replaces: Bool) -> some View {
        Section {
            TextField(PaymentsCopy.string("payments.label"), text: $label)
                .accessibilityIdentifier("PaymentsLabel")
            TextField(PaymentsCopy.string("payments.number"), text: $number)
                .monospacedDigit()
                .autocorrectionDisabled()
                .privacySensitive()
                #if os(iOS)
                    .keyboardType(.numberPad)
                    .textContentType(.creditCardNumber)
                #endif
                .accessibilityIdentifier("PaymentsNumber")
            TextField(PaymentsCopy.string("payments.expiry"), text: $expiry)
                .monospacedDigit()
                .autocorrectionDisabled()
                #if os(iOS)
                    .keyboardType(.numbersAndPunctuation)
                #endif
                .accessibilityIdentifier("PaymentsExpiry")
            TextField(PaymentsCopy.string("payments.holder"), text: $holder)
                .autocorrectionDisabled()
                #if os(iOS)
                    .textContentType(.name)
                    .textInputAutocapitalization(.words)
                #endif
                .accessibilityIdentifier("PaymentsHolder")
            if let problem {
                Label(problem, systemImage: "exclamationmark.circle.fill")
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.statusAttentionText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("PaymentsProblem")
            }
            Button(PaymentsCopy.string("payments.save")) { Task { await save() } }
                .disabled(number.isEmpty || expiry.isEmpty || isSaving || isRemoving)
                .showsProgress(isSaving)
                .accessibilityIdentifier("PaymentsSave")
        } header: {
            Text(PaymentsCopy.string(replaces ? "payments.replace" : "payments.add"))
        } footer: {
            SettingsFooter(PaymentsCopy.string("payments.card.footer"))
        }
        .onChange(of: number) { problem = nil }
        .onChange(of: expiry) { problem = nil }
    }

    // MARK: Hub

    private var client: any HubClientProtocol { model.repository.client }

    private func load() async {
        do throws(APIError) {
            state = try await client.send(Routes.Payments.state())
            error = nil
        } catch {
            state = nil
            self.error = error
        }
        loaded = true
    }

    /// Sent once, straight to the hub: never queued, never retried by itself. The hub names the
    /// field it refuses.
    private func save() async {
        guard !isSaving else { return }
        guard let expires = CardExpiry(typed: expiry) else {
            problem = PaymentsCopy.string("payments.wrong.expiry")
            return
        }
        guard let card = NewCard(number: number, expiry: expires, holder: holder, label: label) else {
            problem = PaymentsCopy.string("payments.wrong.number")
            return
        }
        isSaving = true
        defer { isSaving = false }
        do throws(APIError) {
            state = try await client.send(Routes.Payments.save(card))
            forget()
            toasts.show(ToastItem(PaymentsCopy.string("payments.saved_now"), symbol: "checkmark.circle.fill", duration: 4))
        } catch {
            problem = Self.words(error)
        }
    }

    private func remove() async {
        guard !isRemoving else { return }
        isRemoving = true
        defer { isRemoving = false }
        do throws(APIError) {
            _ = try await client.send(Routes.Payments.deleteCard())
            state?.card = nil
            toasts.show(ToastItem(PaymentsCopy.string("payments.removed"), symbol: "trash", duration: 4))
        } catch {
            // No card any more, or payments turned off meanwhile: the screen says which.
            await load()
        }
    }

    private func forget() {
        label = ""
        number = ""
        expiry = ""
        holder = ""
        problem = nil
    }

    static func words(_ error: APIError) -> String {
        switch error {
        case .invalid(field: "number"?, _): PaymentsCopy.string("payments.wrong.number")
        case .invalid(field: "exp_month"?, _), .invalid(field: "exp_year"?, _): PaymentsCopy.string("payments.wrong.expiry")
        case .invalid: PaymentsCopy.string("payments.wrong.other")
        case .notFound, .disabled: PaymentsCopy.string("payments.off")
        default: ChatCopy.failure(error)
        }
    }
}

/// The words of Paiements: its settings screen and the card of one purchase.
enum PaymentsCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "Payments", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }
}

#Preview {
    NavigationStack { SettingsRootView(route: .payments) }
        .previewEnvironment()
}
