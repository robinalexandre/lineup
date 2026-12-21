import Foundation
import UniformTypeIdentifiers

/// A file of the chat written to disk under its own name, for Quick Look and the share sheet
/// (Save to Files, AirDrop, another app), which take a file, not bytes.
public enum SavedChatFile {
    /// The name the copy is written under: the file's own, made safe for a file system, with
    /// the extension its type calls for when it lacks one.
    public static func name(for file: ChatFile) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
        let cleaned = file.name.components(separatedBy: forbidden).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = String(cleaned.drop { $0 == "." })
        let base = visible.isEmpty ? "document" : String(visible.prefix(200))
        guard (base as NSString).pathExtension.isEmpty,
            let ext = UTType(mimeType: file.mimetype.lowercased())?.preferredFilenameExtension
        else { return base }
        return "\(base).\(ext)"
    }

    /// Writes `data` to `<directory>/<sha256>/<name>` and returns its URL: one folder per file,
    /// so two files of the same name never overwrite each other.
    public static func write(_ data: Data, of file: ChatFile, in directory: URL) throws -> URL {
        let digest = String(file.sha256.filter(\.isHexDigit).prefix(64))
        let folder = directory.appending(path: digest.isEmpty ? "file" : digest, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name(for: file), directoryHint: .notDirectory)
        try data.write(to: url, options: .atomic)
        return url
    }
}
