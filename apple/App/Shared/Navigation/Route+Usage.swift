import Foundation
import HubCore

extension Route {
    /// The screen's name for the local usage summary (hub-api.md §35): the names of the route's
    /// cases, never what they carry: `.dev(.pullRequestFiles(…))` is `dev.pull_request_files`,
    /// `.settings(.section(.health))` is `settings.section.health`, `.guide(id:)` is `guide`.
    /// An id, a title or a query is a payload and never reaches the name.
    var usageName: String? {
        var names: [String] = []
        var current: Any = self
        // Route, its sub-route, and a sub-route's section: three levels at most.
        for _ in 0..<3 {
            let mirror = Mirror(reflecting: current)
            guard mirror.displayStyle == .enum else { break }
            if let child = mirror.children.first {
                guard let label = child.label else { break }
                names.append(label)
                current = child.value
            } else {
                names.append(String(describing: current))
                break
            }
        }
        guard !names.isEmpty else { return nil }
        return UsageName.slug(names.joined(separator: "."))
    }
}
