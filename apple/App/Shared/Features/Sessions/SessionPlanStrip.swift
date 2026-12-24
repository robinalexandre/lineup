import HubCore
import HubDesign
import SwiftUI

/// Claude's plan above a transcript (docs/sessions.md, "Claude's plan"): one line with the
/// progress and the step Claude is on, opening the steps with the shared status glyphs.
struct SessionPlanStrip: View {
    let plan: ClaudePlan

    @State private var expanded: Bool

    init(plan: ClaudePlan, expanded: Bool = false) {
        self.plan = plan
        _expanded = State(initialValue: expanded)
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(HubMotion.adapted(.easeOut(duration: 0.2), reduceMotion: reduceMotion)) {
                    expanded.toggle()
                }
            } label: {
                head
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(Self.spoken(plan)))
            .accessibilityHint(Text(SessionsCopy.string("sessions.plan.show")))
            if expanded {
                steps
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: HubSize.readingWidth + 2 * Spacing.l)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(SessionsCopy.string("sessions.plan.label")))
    }

    private var head: some View {
        HStack(spacing: Spacing.s) {
            StatusGlyph(plan.workStatus)
                .accessibilityHidden(true)
            Text(SessionsCopy.string("sessions.plan.title"))
                .font(.hub.rowTitle)
            Text(Self.line(plan))
                .font(.hub.meta)
                .foregroundStyle(Color.hub.rowSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if plan.live {
                Text(SessionsCopy.string("sessions.plan.live"))
                    .font(.hub.meta)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            Image(systemName: "chevron.down")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.hub.rowSecondary)
                .rotationEffect(.degrees(expanded ? 180 : 0))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.s)
        .frame(minHeight: 44)
        .contentShape(.rect)
    }

    private var steps: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                ForEach(plan.steps) { step in
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                        StatusGlyph(WorkStatus(planStep: step.status))
                            .accessibilityHidden(true)
                        Text(SessionsCopy.redacted(step.shownText))
                            .font(.hub.body)
                            .fontWeight(step.status == .inProgress ? .semibold : .regular)
                            .foregroundStyle(step.status == .completed ? .secondary : .primary)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text(SessionsCopy.redacted(step.shownText)))
                    .accessibilityValue(Text(Self.statusWord(step.status)))
                }
            }
            .padding(.horizontal, Spacing.l)
            .padding(.bottom, Spacing.m)
        }
        .frame(maxHeight: 260)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel(Text(SessionsCopy.string("sessions.plan.steps")))
    }

    /// "Terminé : 1 sur 3 · Running the tests".
    static func line(_ plan: ClaudePlan) -> String {
        let progress = SessionsCopy.string("sessions.plan.progress \(plan.done) \(plan.total)")
        guard let step = plan.current else { return progress }
        return "\(progress) · \(SessionsCopy.redactedPlain(step.shownText))"
    }

    static func spoken(_ plan: ClaudePlan) -> String {
        "\(SessionsCopy.string("sessions.plan.title")), \(line(plan))"
    }

    static func statusWord(_ status: PlanStepStatus) -> String {
        switch status {
        case .completed: SessionsCopy.string("sessions.plan.status.completed")
        case .inProgress: SessionsCopy.string("sessions.plan.status.in_progress")
        case .pending, .unknown: SessionsCopy.string("sessions.plan.status.pending")
        }
    }
}
