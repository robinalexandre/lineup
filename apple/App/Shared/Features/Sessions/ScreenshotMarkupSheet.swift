import HubCore
import HubDesign
import SwiftUI

/// The editor over an image picked for a session message (DESIGN §6.7): numbered pins, boxes
/// and arrows, each with a short note. Touch, Apple Pencil and the mouse all go through one
/// drag gesture. Cancel leaves the image as it was; Done hands back the flattened image and the
/// marks, or nothing when none is left.
struct ScreenshotMarkupSheet: View {
    let original: Data
    let initial: [MarkupMark]
    let onCancel: () -> Void
    /// The flattened image (nil when nothing is marked) and the marks.
    let onDone: (Data?, [MarkupMark]) -> Void

    @State private var base: CGImage?
    @State private var marks: [MarkupMark]
    @State private var tool: MarkupKind = .pin
    @State private var draft: MarkupMark?
    @State private var problem: String?
    @State private var working = false
    @FocusState private var focusedNote: UUID?

    init(
        original: Data, initial: [MarkupMark], onCancel: @escaping () -> Void,
        onDone: @escaping (Data?, [MarkupMark]) -> Void
    ) {
        self.original = original
        self.initial = initial
        self.onCancel = onCancel
        self.onDone = onDone
        _marks = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Spacing.s) {
                controls
                Text(SessionsRemoteCopy.string("sessions.remote.markup.hint"))
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                stage
                if !marks.isEmpty { notes }
                if let problem {
                    Text(problem)
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.statusAttentionText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Spacing.l)
            .navigationTitle(SessionsRemoteCopy.string("sessions.remote.markup.title"))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(SessionsRemoteCopy.string("sessions.remote.markup.cancel")) { onCancel() }
                        .disabled(working)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(SessionsRemoteCopy.named(working ? "sessions.remote.markup.working" : "sessions.remote.markup.done")) {
                        finish()
                    }
                    .disabled(base == nil || working)
                    .accessibilityIdentifier("SessionMarkupDone")
                }
            }
        }
        #if os(macOS)
            .frame(minWidth: 560, minHeight: 640)
        #endif
        .interactiveDismissDisabled(working)
        .task {
            let data = original
            base = await Task.detached(priority: .userInitiated) { PhotoProcessing.thumbnail(data, maxPixelSize: 2048) }.value
            if base == nil { problem = SessionsRemoteCopy.string("sessions.remote.markup.failed") }
        }
    }

    // MARK: Parts

    private var controls: some View {
        HStack(spacing: Spacing.s) {
            Picker(SessionsRemoteCopy.string("sessions.remote.markup.tool"), selection: $tool) {
                ForEach(MarkupKind.allCases, id: \.self) { kind in
                    Text(SessionsRemoteCopy.named("sessions.remote.markup.tool.\(kind.rawValue)")).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel(SessionsRemoteCopy.string("sessions.remote.markup.tool"))
            Button {
                if !marks.isEmpty { marks.removeLast() }
            } label: {
                Label(SessionsRemoteCopy.string("sessions.remote.markup.undo"), systemImage: "arrow.uturn.backward")
                    .labelStyle(.iconOnly)
                    .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
            }
            .buttonStyle(.borderless)
            .disabled(marks.isEmpty)
            .help(SessionsRemoteCopy.string("sessions.remote.markup.undo"))
            Button {
                marks = []
            } label: {
                Label(SessionsRemoteCopy.string("sessions.remote.markup.clear"), systemImage: "trash")
                    .labelStyle(.iconOnly)
                    .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
            }
            .buttonStyle(.borderless)
            .disabled(marks.isEmpty)
            .help(SessionsRemoteCopy.string("sessions.remote.markup.clear"))
        }
    }

    private var stage: some View {
        GeometryReader { proxy in
            if let base {
                let fitted = Self.fitted(CGSize(width: base.width, height: base.height), in: proxy.size)
                ZStack {
                    Image(decorative: base, scale: 1)
                        .resizable()
                        .frame(width: fitted.width, height: fitted.height)
                    Canvas { context, size in
                        let shown = draft.map { marks + [$0] } ?? marks
                        context.withCGContext { cg in ScreenshotMarkup.draw(shown, in: cg, size: size) }
                    }
                    .frame(width: fitted.width, height: fitted.height)
                    .contentShape(Rectangle())
                    .gesture(drawing(in: fitted))
                    .accessibilityLabel(SessionsRemoteCopy.string("sessions.remote.markup.title"))
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            } else {
                ProgressView().frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .frame(minHeight: 200, maxHeight: .infinity)
    }

    private var notes: some View {
        ScrollView {
            VStack(spacing: Spacing.xs) {
                ForEach(Array(marks.enumerated()), id: \.element.id) { index, mark in
                    HStack(spacing: Spacing.s) {
                        Text("\(index + 1)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Color(red: 1, green: 0.231, blue: 0.188)))
                            .accessibilityHidden(true)
                        TextField(
                            SessionsRemoteCopy.string("sessions.remote.markup.note.placeholder"),
                            text: noteBinding(mark.id)
                        )
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedNote, equals: mark.id)
                        .accessibilityLabel(SessionsRemoteCopy.string("sessions.remote.markup.note \(index + 1)"))
                        Button {
                            marks.removeAll { $0.id == mark.id }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Color.hub.rowSecondary)
                                .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(SessionsRemoteCopy.string("sessions.remote.markup.remove \(index + 1)"))
                    }
                }
            }
        }
        .frame(maxHeight: 180)
        .accessibilityLabel(SessionsRemoteCopy.string("sessions.remote.markup.notes"))
    }

    // MARK: Actions

    private func noteBinding(_ id: UUID) -> Binding<String> {
        Binding(
            get: { marks.first { $0.id == id }?.note ?? "" },
            set: { text in
                guard let index = marks.firstIndex(where: { $0.id == id }) else { return }
                marks[index].note = String(text.prefix(ScreenshotMarkup.maxNoteCharacters))
            })
    }

    private func drawing(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard size.width > 0, size.height > 0 else { return }
                let from = CGPoint(x: value.startLocation.x / size.width, y: value.startLocation.y / size.height)
                let to = CGPoint(x: value.location.x / size.width, y: value.location.y / size.height)
                draft = ScreenshotMarkup.mark(tool, from: from, to: to)
            }
            .onEnded { _ in
                guard let mark = draft else { return }
                draft = nil
                guard marks.count < ScreenshotMarkup.maxMarks else {
                    problem = SessionsRemoteCopy.string("sessions.remote.markup.too_many")
                    return
                }
                problem = nil
                marks.append(mark)
                focusedNote = mark.id
            }
    }

    private func finish() {
        guard !marks.isEmpty else {
            onDone(nil, [])
            return
        }
        guard let base else { return }
        working = true
        problem = nil
        let marked = marks
        Task {
            let data = await Task.detached(priority: .userInitiated) { ScreenshotMarkup.flattened(base, marks: marked) }.value
            working = false
            if let data {
                onDone(data, marked)
            } else {
                problem = SessionsRemoteCopy.string("sessions.remote.markup.failed")
            }
        }
    }

    /// The image's size scaled to sit inside `bounds`, never enlarged.
    static func fitted(_ image: CGSize, in bounds: CGSize) -> CGSize {
        guard image.width > 0, image.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let scale = min(bounds.width / image.width, bounds.height / image.height, 1)
        return CGSize(width: (image.width * scale).rounded(.down), height: (image.height * scale).rounded(.down))
    }
}
