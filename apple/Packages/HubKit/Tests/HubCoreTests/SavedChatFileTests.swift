import Foundation
import Testing
@testable import HubCore

@Suite("Files of the chat saved to open and share")
struct SavedChatFileTests {
    private static let sha = String(repeating: "b", count: 64)

    private func file(_ name: String, _ mimetype: String = "application/pdf") -> ChatFile {
        ChatFile(name: name, mimetype: mimetype, size: 12, sha256: Self.sha)
    }

    @Test("A file keeps its own name, accents and spaces included")
    func ownName() {
        #expect(SavedChatFile.name(for: file("Report 2026 v2.pdf")) == "Report 2026 v2.pdf")
        #expect(SavedChatFile.name(for: file("Bilan d’œuvre 東京.pdf")) == "Bilan d’œuvre 東京.pdf")
    }

    @Test("A name gets the extension its type calls for")
    func fileExtension() {
        #expect(SavedChatFile.name(for: file("Report")) == "Report.pdf")
        #expect(SavedChatFile.name(for: file("chart", "image/png")) == "chart.png")
        #expect(SavedChatFile.name(for: file("notes", "application/x-unknown")) == "notes")
    }

    @Test("A name cannot leave its folder or hide itself")
    func safeName() {
        #expect(SavedChatFile.name(for: file("../../etc/passwd")) == "_.._etc_passwd")
        #expect(SavedChatFile.name(for: file(".hidden.pdf")) == "hidden.pdf")
        #expect(SavedChatFile.name(for: file("  ")) == "document.pdf")
        #expect(SavedChatFile.name(for: file("a\nb.pdf")) == "a_b.pdf")
    }

    @Test("The copy is written under its name, one folder per file")
    func write() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = Data("%PDF-1.7".utf8)
        let url = try SavedChatFile.write(data, of: file("Report 2026 v2.pdf"), in: directory)
        #expect(url.lastPathComponent == "Report 2026 v2.pdf")
        #expect(url.deletingLastPathComponent().lastPathComponent == Self.sha)
        #expect(try Data(contentsOf: url) == data)
        let again = try SavedChatFile.write(data, of: file("Report 2026 v2.pdf"), in: directory)
        #expect(again == url)
    }
}
