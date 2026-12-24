import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// What a session waits on, answered from the app (DESIGN §6.7): a permission prompt (Allow /
/// Deny, and "Always for this session" with the exact rules it adds when the hub offers it), a
/// plan to approve, or questions with choices to tap, one or several. A prompt the runner flags
/// as risky says why and preselects Deny. Nothing runs without the user's allow; no answer
/// within the hub's delay is a deny on the computer.
struct RemotePromptCard: View {
    let prompt: RemotePrompt

    @Environment(SessionsRemoteStore.self) private var remote
    @State private var choices: [String: Set<String>] = [:]
    @State private var ownWords: [String: String] = [:]
    @State private var asksReason = false
    @State private var reason = ""
    @State private var isSending = false
    @State private var confirmsAllow = false

    /// The key never allows: it opens the confirmation, which shows what would be allowed.
    private func approveByKey() {
        guard !isSending else { return }
        confirmsAllow = true
    }

    private func denyByKey() {
        guard !isSending else { return }
        reason = ""
        asksReason = true
    }

    private let ages = RelativeAge()

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            header
            if prompt.isRisky {
                Label {
                    Text(SessionsRemoteCopy.riskLine(prompt))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(.hub.footnote.weight(.semibold))
                .foregroundStyle(Color.hub.statusAttentionText)
                .padding(Spacing.s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.hub.statusAttention.opacity(0.12), in: .rect(cornerRadius: Radius.thumbnail))
                .accessibilityIdentifier("RemotePromptRisk")
            }
            if let summary = prompt.summary, !summary.isEmpty {
                Text(SessionsCopy.redacted(summary))
                    .font(.hub.rowTitle)
                    .textSelection(.enabled)
            }
            if let detail = prompt.detail, !detail.isEmpty {
                detailView(detail)
            }
            if prompt.isQuestion {
                ForEach(prompt.questions ?? []) { question in
                    questionView(question)
                }
            }
            if let problem = remote.answerProblem(prompt.id) {
                Text(SessionsRemoteCopy.markdown(problem))
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.statusAttentionText)
            }
            if prompt.offersSessionScope {
                alwaysRules
            }
            buttons
            if let expires = prompt.expiresAt {
                Text(SessionsRemoteCopy.string("sessions.remote.prompt.expires \(ages.clock(expires))"))
                    .font(.hub.meta)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
        }
        .hubCard()
        .overlay(
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .strokeBorder((prompt.isRisky ? Color.hub.statusAttention : Color.hub.statusPending).opacity(0.6), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .focusedSceneValue(\.sessionApprove, prompt.isQuestion ? nil : approveByKey)
        .focusedSceneValue(\.sessionDeny, prompt.isQuestion ? nil : denyByKey)
        .sheet(isPresented: $confirmsAllow) {
            AllowConfirmSheet(prompt: prompt) { send(.allow) }
        }
        .alert(SessionsRemoteCopy.string("sessions.remote.prompt.deny"), isPresented: $asksReason) {
            TextField(SessionsRemoteCopy.string("sessions.remote.prompt.deny.reason"), text: $reason)
            Button(SessionsRemoteCopy.string("sessions.remote.prompt.deny"), role: .destructive) {
                send(.deny, message: reason)
            }
            Button(CommonCopy.cancel, role: .cancel) {}
        }
    }

    private var header: some View {
        HStack(spacing: Spacing.s) {
            Image(systemName: symbol)
                .foregroundStyle(Color.hub.statusPending)
                .accessibilityHidden(true)
            Text(SessionsRemoteCopy.promptTitle(prompt))
                .font(.hub.kicker)
            if let tool = prompt.tool, !tool.isEmpty, prompt.kind == .permission {
                Text(tool)
                    .font(.hub.chip.monospaced())
                    .padding(.horizontal, Spacing.s)
                    .padding(.vertical, Spacing.xxs)
                    .background(Color.secondary.opacity(0.14), in: .capsule)
            }
            Spacer(minLength: 0)
        }
    }

    private var symbol: String {
        switch prompt.kind {
        case .question: "questionmark.bubble"
        case .plan: "list.bullet.clipboard"
        case .permission, .unknown: "hand.raised"
        }
    }

    /// A command or an edit scrolls sideways, a plan wraps; both stop at a few lines so the
    /// buttons stay in view. A shell command from the app (`tool: "Shell"`, the shared-folder
    /// guard's second confirmation) shows in full: it is allowed as a whole.
    @ViewBuilder
    private func detailView(_ detail: String) -> some View {
        let text = Text(SessionsCopy.redacted(detail))
            .font(.hub.footnote.monospaced())
            .textSelection(.enabled)
            .padding(Spacing.s)
        Group {
            if prompt.kind == .plan {
                text.lineLimit(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView(.horizontal) {
                    text.lineLimit(prompt.tool == "Shell" ? nil : 10).fixedSize(horizontal: true, vertical: false)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .background(Color.secondary.opacity(0.1), in: .rect(cornerRadius: Radius.thumbnail))
    }

    private func questionView(_ question: RemoteQuestion) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if let header = question.header, !header.isEmpty {
                Text(header.uppercased())
                    .font(.hub.sectionHeader)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            Text(SessionsCopy.redacted(question.question))
                .font(.hub.rowTitle.weight(.semibold))
            if question.multiSelect {
                Text(SessionsRemoteCopy.string("sessions.remote.prompt.multi"))
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            ForEach(question.options) { option in
                optionButton(option, of: question)
            }
            TextField(
                SessionsRemoteCopy.string("sessions.remote.prompt.other"),
                text: Binding(get: { ownWords[question.question] ?? "" }, set: { ownWords[question.question] = $0 }),
                axis: .vertical
            )
            .textFieldStyle(.roundedBorder)
            .lineLimit(1...4)
        }
    }

    private func optionButton(_ option: RemoteQuestionOption, of question: RemoteQuestion) -> some View {
        let isOn = choices[question.question, default: []].contains(option.label)
        return Button {
            toggle(option.label, in: question)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Image(systemName: question.multiSelect ? (isOn ? "checkmark.square.fill" : "square") : (isOn ? "largecircle.fill.circle" : "circle"))
                    .foregroundStyle(isOn ? Color.hub.tint : .secondary)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(option.label)
                        .font(.hub.rowTitle)
                        .foregroundStyle(.primary)
                    if let description = option.description, !description.isEmpty {
                        Text(description)
                            .font(.hub.footnote)
                            .foregroundStyle(Color.hub.rowSecondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, Spacing.xs)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// Allow, "Always for this session" and Deny on one line where they fit, else "Always" under
    /// the other two.
    private var buttons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.m) {
                answerButtons
                if prompt.offersSessionScope { alwaysButton(expands: false) }
            }
            VStack(spacing: Spacing.s) {
                HStack(spacing: Spacing.m) { answerButtons }
                if prompt.offersSessionScope { alwaysButton(expands: true) }
            }
        }
        .controlSize(.large)
    }

    @ViewBuilder
    private var answerButtons: some View {
        Group {
            if prompt.isQuestion {
                Button {
                    send(.allow, answers: answers)
                } label: {
                    Text(SessionsRemoteCopy.string("sessions.remote.prompt.answer"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(answers == nil || isSending)
            } else {
                Button {
                    send(.allow)
                } label: {
                    Text(SessionsRemoteCopy.string(prompt.kind == .plan ? "sessions.remote.prompt.approve_plan" : "sessions.remote.prompt.allow"))
                        .frame(maxWidth: .infinity)
                }
                .preselected(!deniesFirst)
                .disabled(isSending)
                .accessibilityIdentifier("RemotePromptAllow")
            }
            Button(role: .destructive) {
                reason = ""
                asksReason = true
            } label: {
                Text(SessionsRemoteCopy.string("sessions.remote.prompt.deny"))
                    .frame(maxWidth: .infinity)
            }
            .preselected(deniesFirst, takesReturn: true)
            .disabled(isSending)
            .accessibilityIdentifier("RemotePromptDeny")
        }
    }

    /// Deny is the preselected answer: the hub says so, or the prompt is risky.
    private var deniesFirst: Bool { !prompt.isQuestion && prompt.preselected == .deny }

    /// Beside Allow and Deny it keeps its own width, so its longer words are never cut.
    private func alwaysButton(expands: Bool) -> some View {
        Button {
            send(.allow, scope: .session)
        } label: {
            Label(SessionsRemoteCopy.string("sessions.remote.prompt.always"), systemImage: "checkmark.seal")
                .lineLimit(1)
                .fixedSize(horizontal: !expands, vertical: false)
                .frame(maxWidth: expands ? .infinity : nil)
        }
        .buttonStyle(.bordered)
        .disabled(isSending)
        .accessibilityIdentifier("RemotePromptAlways")
    }

    /// The exact rules "Always for this session" adds, shown before it can be tapped.
    private var alwaysRules: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(SessionsRemoteCopy.string("sessions.remote.prompt.always.rules"))
                .font(.hub.footnote)
                .foregroundStyle(Color.hub.rowSecondary)
            ForEach(prompt.sessionRules, id: \.self) { rule in
                Text(SessionsCopy.redacted(rule))
                    .font(.hub.footnote.monospaced())
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.1), in: .rect(cornerRadius: Radius.thumbnail))
        .accessibilityElement(children: .combine)
    }

    /// One answer per question once each has a choice or words; words win over a choice for a
    /// single-choice question, and join the choices of a multiple one.
    private var answers: [String: RemoteAnswerValue]? {
        var result: [String: RemoteAnswerValue] = [:]
        for question in prompt.questions ?? [] {
            let words = (ownWords[question.question] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let picked = question.options.map(\.label).filter { choices[question.question, default: []].contains($0) }
            if question.multiSelect {
                let all = picked + (words.isEmpty ? [] : [words])
                guard !all.isEmpty else { return nil }
                result[question.question] = .many(all)
            } else if !words.isEmpty {
                result[question.question] = .one(words)
            } else if let first = picked.first {
                result[question.question] = .one(first)
            } else {
                return nil
            }
        }
        return result
    }

    private func toggle(_ label: String, in question: RemoteQuestion) {
        var set = choices[question.question, default: []]
        if question.multiSelect {
            if set.contains(label) { set.remove(label) } else { set.insert(label) }
        } else {
            set = set.contains(label) ? [] : [label]
            ownWords[question.question] = ""
        }
        choices[question.question] = set
    }

    private enum Scope { case once, session }

    private func send(
        _ decision: RemoteDecision, message: String? = nil, answers: [String: RemoteAnswerValue]? = nil, scope: Scope = .once
    ) {
        let trimmed = message?.trimmingCharacters(in: .whitespacesAndNewlines)
        isSending = true
        let answer =
            scope == .session
            ? RemoteAnswer.alwaysForSession(prompt)
            : RemoteAnswer(decision: decision, message: trimmed?.isEmpty == false ? String(trimmed!.prefix(1000)) : nil, answers: answers)
        // The card leaves at once; refused, the prompt comes back with why (DESIGN §4.5).
        Task {
            defer { isSending = false }
            await remote.answer(prompt, answer, label: SessionsRemoteCopy.string("sessions.remote.label.prompt"))
        }
    }
}

/// What a key opens before a prompt is allowed: what would be allowed, the risk note, Cancel as the
/// default button, and no Allow until the sheet has settled, so Return twice never allows.
private struct AllowConfirmSheet: View {
    let prompt: RemotePrompt
    let allow: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var openedAt = Date()
    @State private var settled = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(SessionsRemoteCopy.promptTitle(prompt)).font(.hub.kicker)
            if prompt.isRisky {
                Label(SessionsRemoteCopy.riskLine(prompt), systemImage: "exclamationmark.triangle.fill")
                    .font(.hub.footnote.weight(.semibold))
                    .foregroundStyle(Color.hub.statusAttentionText)
            }
            if let summary = prompt.summary, !summary.isEmpty {
                Text(SessionsCopy.redacted(summary)).font(.hub.rowTitle)
            }
            if let detail = prompt.detail, !detail.isEmpty {
                ScrollView { Text(SessionsCopy.redacted(detail)).font(.hub.body.monospaced()).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 220)
            }
            HStack {
                Spacer()
                Button(SessionsRemoteCopy.string("sessions.remote.prompt.allow")) {
                    guard AllowConfirmation.accepts(openedAt: openedAt, now: Date()) else { return }
                    dismiss()
                    allow()
                }
                .disabled(!settled)
                Button(CommonCopy.cancel) { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Spacing.l)
        .frame(minWidth: 320)
        .task {
            try? await Task.sleep(for: .seconds(AllowConfirmation.settleDelay))
            settled = true
        }
    }
}

private extension View {
    /// The answer preselected is the prominent button; a preselected Deny also takes Return on a
    /// keyboard, an Allow never does.
    @ViewBuilder
    func preselected(_ isPreselected: Bool, takesReturn: Bool = false) -> some View {
        if isPreselected, takesReturn {
            buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        } else if isPreselected {
            buttonStyle(.borderedProminent)
        } else {
            buttonStyle(.bordered)
        }
    }
}
