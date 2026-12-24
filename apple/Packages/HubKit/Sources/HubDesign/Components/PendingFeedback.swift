import HubCore
import SwiftUI

extension EnvironmentValues {
    /// The phase of the confirmed action around this view, read by `PendingLabel`.
    @Entry public var pendingPhase: FeedbackTiming.Phase = .idle
    @Entry var pendingStage: String?
}

extension View {
    /// The feedback timing rule of DESIGN §4.6 on a confirmed action's control (a merge, an
    /// approval, a send): while `pending`, taps are ignored at once, the control dims after
    /// ~100 ms, and a `PendingLabel` inside it turns into a spinner, then into `stage`.
    public func pendingFeedback(
        _ pending: Bool, expecting expectation: FeedbackTiming.Expectation = .quick, stage: String? = nil
    ) -> some View {
        modifier(PendingFeedbackModifier(pending: pending, expectation: expectation, stage: stage))
    }

    /// The same rule on any button, whatever its label: a spinner takes the button's place, which
    /// keeps its size. On the button that was pressed only, never on the others of the form.
    public func showsProgress(_ pending: Bool, expecting expectation: FeedbackTiming.Expectation = .seconds) -> some View {
        // Disabled at once: ignoring taps leaves Return and VoiceOver able to send twice.
        modifier(ProgressInPlace()).disabled(pending).pendingFeedback(pending, expecting: expectation)
    }
}

private struct ProgressInPlace: ViewModifier {
    @Environment(\.pendingPhase) private var phase

    func body(content: Content) -> some View {
        content
            .opacity(phase >= .spinner ? 0 : 1)
            .overlay {
                if phase >= .spinner { ProgressView().controlSize(.small).accessibilityHidden(true) }
            }
            .accessibilityValue(phase >= .disabled ? CommonCopy.string("pending.in_progress") : "")
    }
}

struct PendingFeedbackModifier: ViewModifier {
    let pending: Bool
    let expectation: FeedbackTiming.Expectation
    let stage: String?
    @State private var phase: FeedbackTiming.Phase = .idle

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(!pending)
            .disabled(pending && phase >= .disabled)
            .environment(\.pendingPhase, pending ? phase : .idle)
            .environment(\.pendingStage, stage)
            .task(id: pending) {
                phase = .idle
                guard pending else { return }
                let clock = ContinuousClock()
                let start = clock.now
                while !Task.isCancelled {
                    let elapsed = clock.now - start
                    phase = FeedbackTiming.phase(after: elapsed, expecting: expectation)
                    guard let next = FeedbackTiming.nextChange(after: elapsed, expecting: expectation) else { return }
                    try? await Task.sleep(for: next - elapsed)
                }
            }
    }
}

/// A confirmed action's label that keeps its width: the title stays in the layout (hidden) when
/// the spinner or a stage takes its place, so nothing around it moves. `stages` are every stage
/// the action can name, laid out hidden too, so the longest one fits when it shows.
public struct PendingLabel: View {
    let title: String
    let systemImage: String?
    let stages: [String]
    @Environment(\.pendingPhase) private var phase
    @Environment(\.pendingStage) private var stage

    public init(_ title: String, systemImage: String? = nil, stages: [String] = []) {
        self.title = title
        self.systemImage = systemImage
        self.stages = stages
    }

    public var body: some View {
        ZStack {
            titleView.opacity(phase >= .spinner ? 0 : 1)
            ForEach(stages, id: \.self) { stageRow($0).hidden() }
            if phase >= .spinner {
                if phase == .stages, let stage {
                    stageRow(stage)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(phase >= .spinner ? (stage ?? title) : title)
        .accessibilityValue(phase >= .disabled ? CommonCopy.string("pending.in_progress") : "")
    }

    @ViewBuilder private var titleView: some View {
        if let systemImage {
            Label(title, systemImage: systemImage)
        } else {
            Text(title)
        }
    }

    private func stageRow(_ text: String) -> some View {
        HStack(spacing: Spacing.s) {
            ProgressView().controlSize(.small)
            Text(text).lineLimit(1)
        }
    }
}
