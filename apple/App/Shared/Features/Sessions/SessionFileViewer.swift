import HubAPI
import HubCore
import HubDesign
import HubStore
import PDFKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// One file of a session's folder, read-only (hub-api.md §8.21): Markdown drawn (with its
/// source one tap away), an image, a PDF in PDFKit, any other text as monospaced text with the
/// secrets already masked by the computer and the hub. "Mentionner dans le message" leaves its
/// path for the session's message box; nothing is sent.
struct SessionFileViewer: View {
    let sessionID: String
    let path: String

    @Environment(SessionFilesStore.self) private var store
    @Environment(SessionMentionsStore.self) private var mentions
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var showsSource = false

    private var loaded: Loadable<SessionFileContent> { store.content(sessionID, path: path) }
    private var name: String { path.split(separator: "/").last.map(String.init) ?? path }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.hubGroupedBackground)
            .navigationTitle(name)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CommonCopy.done, systemImage: "checkmark") { dismiss() }
                        .devSheetButton()
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if loaded.value?.isMarkdown == true {
                        Picker(SessionsCopy.string("sessions.files.view.mode"), selection: $showsSource) {
                            Text(SessionsCopy.string("sessions.files.view.rendered")).tag(false)
                            Text(SessionsCopy.string("sessions.files.view.source")).tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                    Button(SessionsCopy.string("sessions.files.mention"), systemImage: "at") { mention() }
                    Menu {
                        Button(SessionsCopy.string("sessions.files.copy_path"), systemImage: "doc.on.doc") {
                            SessionsClipboard.copy(path)
                            toasts.show(ToastItem(SessionsCopy.string("sessions.files.path_copied"), symbol: "doc.on.doc", duration: 2))
                        }
                    } label: {
                        Label(CommonCopy.more, systemImage: "ellipsis")
                    }
                }
            }
            .task(id: path) { await store.open(session: sessionID, path: path) }
            .onDisappear { store.forgetContent(session: sessionID, path: path) }
            #if os(macOS)
            .frame(minWidth: 560, minHeight: 520)
            #endif
    }

    private func mention() {
        mentions.mention(path, in: sessionID)
        toasts.show(ToastItem(SessionsCopy.string("sessions.files.mentioned \(path)"), symbol: "at", duration: 3))
        dismiss()
    }

    // MARK: States

    @ViewBuilder
    private var content: some View {
        switch loaded {
        case .empty:
            VStack(spacing: Spacing.s) {
                ProgressView()
                Text(SessionsCopy.string("sessions.files.view.opening")).font(.footnote).foregroundStyle(Color.hub.rowSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let error, nil):
            ScrollView {
                EmptyState(
                    SessionFilesCopy.message(error), symbol: "exclamationmark.triangle",
                    actionTitle: CommonCopy.retry, actionSymbol: "arrow.clockwise"
                ) { Task { await store.open(session: sessionID, path: path) } }
                .padding(Spacing.l)
            }
        case .cached(let read, _), .fresh(let read, _), .failed(_, let read?):
            draw(read)
        }
    }

    @ViewBuilder
    private func draw(_ file: SessionFileContent) -> some View {
        switch file.kind {
        case .text:
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    notes(file)
                    if file.isMarkdown && !showsSource {
                        MarkdownText(file.text ?? "", links: .disabled)
                    } else {
                        SessionFileCode(file.text ?? "")
                    }
                }
                .padding(Spacing.l)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .image:
            ScrollView([.horizontal, .vertical]) {
                if let bytes = file.bytes, let (image, size) = DiffImageSides.image(bytes) {
                    image
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: max(size.width, 1))
                        .padding(Spacing.l)
                        .accessibilityLabel(path)
                } else {
                    EmptyState(SessionsCopy.string("sessions.files.view.unreadable"), symbol: "photo.badge.exclamationmark")
                        .padding(Spacing.l)
                }
            }
        case .pdf:
            if let bytes = file.bytes {
                SessionPDFPreview(data: bytes)
                    .accessibilityLabel(SessionsCopy.string("sessions.files.view.pdf \(path)"))
            } else {
                EmptyState(SessionsCopy.string("sessions.files.view.unreadable"), symbol: "doc.badge.ellipsis").padding(Spacing.l)
            }
        case .binary:
            EmptyState(
                SessionsCopy.string("sessions.files.view.binary \(SessionFilesScreen.size(file.size))"), symbol: "doc.zipper"
            ).padding(Spacing.l)
        case .tooLarge:
            EmptyState(
                SessionsCopy.string("sessions.files.view.too_large \(SessionFilesScreen.size(file.size))"), symbol: "doc.badge.ellipsis"
            ).padding(Spacing.l)
        case .unknown:
            EmptyState(SessionsCopy.string("sessions.files.view.unreadable"), symbol: "questionmark.circle").padding(Spacing.l)
        }
    }

    @ViewBuilder
    private func notes(_ file: SessionFileContent) -> some View {
        Label(SessionsCopy.string("sessions.files.view.read_only"), systemImage: "lock")
            .font(.footnote)
            .foregroundStyle(Color.hub.rowSecondary)
        if file.truncated {
            Label(SessionsCopy.string("sessions.files.view.text_cut"), systemImage: "scissors")
                .font(.footnote)
                .foregroundStyle(Color.hub.rowSecondary)
        }
        if file.redacted {
            Label(SessionsCopy.string("sessions.files.view.redacted"), systemImage: "eye.slash")
                .font(.footnote)
                .foregroundStyle(Color.hub.rowSecondary)
        }
    }
}

/// A text as monospaced lines, scrolling sideways, cut into blocks of lines so no one `Text`
/// holds a whole file.
struct SessionFileCode: View {
    private let chunks: [String]

    init(_ text: String) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let size = 120
        chunks = stride(from: 0, to: lines.count, by: size).map { start in
            lines[start..<min(start + size, lines.count)].joined(separator: "\n")
        }
    }

    var body: some View {
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(chunks.enumerated()), id: \.offset) { _, chunk in
                    Text(verbatim: chunk)
                        .font(.hub.footnote.monospaced())
                        .textSelection(.enabled)
                        .fixedSize(horizontal: true, vertical: true)
                }
            }
            .padding(Spacing.s)
        }
        .background(.fill.quaternary, in: .rect(cornerRadius: Radius.thumbnail, style: .continuous))
    }
}

/// A PDF in PDFKit, fitted to the width.
#if os(iOS)
struct SessionPDFPreview: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(data: data)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
}
#else
struct SessionPDFPreview: NSViewRepresentable {
    let data: Data

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(data: data)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {}
}
#endif

// MARK: Adding a file

/// "Ajouter un fichier…": a photo or a file picked on this device, a folder of the worktree and a
/// name; the exact path and size are said in a confirmation before anything leaves, and the hub
/// never replaces a file. Needs a trusted device and the computer's own `--upload allow`.
struct SessionFileAddSheet: View {
    let sessionID: String
    /// The files listed, for the folders to choose from.
    let files: [SessionFileEntry]

    @Environment(SessionFilesStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var folder = ""
    @State private var name = ""
    @State private var data: Data?
    @State private var photo: PhotosPickerItem?
    @State private var importing = false
    @State private var confirming = false
    @State private var problem: String?
    @State private var isSending = false
    /// One key per attempt: a retry after a lost answer adds the file once.
    @State private var key = UUID().uuidString.lowercased()

    private var folders: [String] { SessionFileNode.folders(of: files) }
    private var check: SessionFileUpload.NameCheck { SessionFileUpload.check(name: name) }
    private var target: SessionFileUpload? { data.map { SessionFileUpload(dir: folder, name: name, data: $0) } }
    private var canAdd: Bool { data != nil && check == .ok && !isSending }

    var body: some View {
        Form {
            Section {
                Picker(SessionsCopy.string("sessions.files.add.folder"), selection: $folder) {
                    Text(SessionsCopy.string("sessions.files.add.folder.top")).tag("")
                    ForEach(folders, id: \.self) { Text(verbatim: $0).tag($0) }
                }
            }
            Section {
                PhotosPicker(selection: $photo, matching: .images, preferredItemEncoding: .compatible) {
                    Label(SessionsCopy.string("sessions.files.add.photo"), systemImage: "photo")
                }
                Button(SessionsCopy.string("sessions.files.add.file"), systemImage: "doc.badge.plus") { importing = true }
                if let data {
                    Label(SessionFilesScreen.size(data.count), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.hub.statusOk)
                }
            } header: {
                Text(SessionsCopy.string("sessions.files.add.source"))
            }
            Section {
                TextField(SessionsCopy.string("sessions.files.add.name"), text: $name)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                if !name.isEmpty, check != .ok {
                    Text(SessionsCopy.string(check == .secret ? "sessions.files.add.name.secret" : "sessions.files.add.name.bad"))
                        .font(.footnote)
                        .foregroundStyle(Color.hub.statusAttentionText)
                }
            } header: {
                Text(SessionsCopy.string("sessions.files.add.name"))
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if let problem {
                        Text(problem).foregroundStyle(Color.hub.statusAttentionText)
                    }
                    if isSending {
                        HStack(spacing: Spacing.s) {
                            ProgressView().controlSize(.small)
                            Text(SessionsCopy.string("sessions.files.add.sending"))
                        }
                    }
                    Text(SessionsCopy.string("sessions.files.add.help \(SessionFilesScreen.size(SessionFileUpload.maxBytes))"))
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(SessionsCopy.string("sessions.files.add.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(CommonCopy.cancel, systemImage: "xmark") { dismiss() }
                    .devSheetButton()
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(SessionsCopy.string("sessions.files.add.submit"), systemImage: "plus") { confirming = true }
                    .devProminent()
                    .devSheetButton()
                    .disabled(!canAdd && !isSending)
                    .showsProgress(isSending)
            }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task { await take(photo: item) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { take(file: url) }
        }
        .confirmationDialog(confirmTitle, isPresented: $confirming, titleVisibility: .visible) {
            Button(SessionsCopy.string("sessions.files.add.submit")) { Task { await send() } }
            Button(CommonCopy.cancel, role: .cancel) {}
        }
        .sensoryFeedback(.error, trigger: problem) { _, new in new != nil }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 440)
        #endif
    }

    /// "Ajouter docs/notes.txt (12 Ko) au dossier de la session ?": the exact path, said before it goes.
    private var confirmTitle: String {
        guard let target, let data else { return "" }
        return SessionsCopy.string("sessions.files.add.confirm \(target.path) \(SessionFilesScreen.size(data.count))")
    }

    // MARK: Picking

    private func take(photo item: PhotosPickerItem) async {
        guard let picked = try? await item.loadTransferable(type: Data.self) else {
            problem = SessionsCopy.string("sessions.files.add.unreadable")
            return
        }
        let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
        use(picked, suggested: "photo.\(ext)")
    }

    private func take(file url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        let picked = try? Data(contentsOf: url)
        if scoped { url.stopAccessingSecurityScopedResource() }
        guard let picked else {
            problem = SessionsCopy.string("sessions.files.add.unreadable")
            return
        }
        use(picked, suggested: url.lastPathComponent)
    }

    private func use(_ picked: Data, suggested: String) {
        guard picked.count <= SessionFileUpload.maxBytes else {
            data = nil
            problem = SessionsCopy.string("sessions.files.add.too_big \(SessionFilesScreen.size(SessionFileUpload.maxBytes))")
            return
        }
        problem = nil
        data = picked
        if name.isEmpty { name = suggested }
        key = UUID().uuidString.lowercased()
    }

    // MARK: Sending

    private func send() async {
        guard let file = target, check == .ok, !isSending else { return }
        isSending = true
        problem = nil
        defer { isSending = false }
        do {
            let added = try await store.upload(session: sessionID, file, key: key)
            toasts.show(ToastItem(SessionsCopy.string("sessions.files.add.done \(added.path)"), symbol: "checkmark.circle", duration: 3))
            dismiss()
        } catch {
            guard error != .cancelled else { return }
            problem = SessionFilesCopy.message(error)
            // A refusal is a new attempt's business: a retry after a lost answer keeps its key.
            if error.code == "exists" { key = UUID().uuidString.lowercased() }
        }
    }
}
