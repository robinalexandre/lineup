import HubCore
import HubDesign
import SwiftUI

/// "Éléments liés" on a PR, a run and an issue (hub-api.md §7.1, `related`): one tap opens an item
/// the hub lists on its page here, the other opens it on its host. Hidden when nothing is related,
/// and with an older hub, which sends no `related`.
struct DevRelatedSection: View {
    enum Page { case pullRequest, run, issue }

    let items: [RelatedItem]?
    let page: Page

    @Environment(\.openURL) private var openURL

    var body: some View {
        if let items, !items.isEmpty {
            DetailSection(DevCopy.string("dev.related.section"), count: items.count) {
                CardRows(items: items) { item in
                    row(item)
                }
            }
        }
    }

    private func row(_ item: RelatedItem) -> some View {
        let name = Self.name(item)
        let onHost = DevCopy.string("dev.related.open_on \(name) \(DevCopy.host(item.host))")
        return HStack(spacing: Spacing.m) {
            if let route = Self.route(item) {
                NavigationLink(value: route) {
                    label(item, name: name, external: false)
                }
                .buttonStyle(.plain)
                if let url = item.hostURL {
                    Button {
                        openURL(url)
                    } label: {
                        Image(systemName: "arrow.up.forward.square")
                    }
                    .buttonStyle(.borderless)
                    .tint(Color.hub.tint)
                    .hubTouchTarget(width: false)
                    .accessibilityLabel(onHost)
                }
            } else if let url = item.hostURL {
                Button {
                    openURL(url)
                } label: {
                    label(item, name: name, external: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(onHost)
            } else {
                label(item, name: name, external: false)
            }
        }
    }

    private func label(_ item: RelatedItem, name: String, external: Bool) -> some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: Self.symbol(item.kind))
                .foregroundStyle(Color.hub.rowSecondary)
                .frame(width: HubSize.statusGlyph)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                let detail = Self.detail(item, page: page)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: external ? "arrow.up.forward" : "chevron.forward")
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(.rect)
    }

    static func route(_ item: RelatedItem) -> Route? {
        guard let id = item.itemId else { return nil }
        switch item.kind {
        case .pr: return .dev(.pullRequest(id: id))
        case .review: return .dev(.review(id: id))
        case .issue: return .dev(.issue(id: id))
        case .run: return .dev(.run(id: id))
        case .deployment: return .dev(.deployment(id: id))
        case .branch, .unknown: return nil
        }
    }

    static func symbol(_ kind: RelatedKind) -> String {
        switch kind {
        case .pr, .review: "arrow.triangle.pull"
        case .issue: "smallcircle.filled.circle"
        case .run: "play.circle"
        case .deployment: "shippingbox"
        case .branch: "arrow.triangle.branch"
        case .unknown: "link"
        }
    }

    static func name(_ item: RelatedItem) -> String {
        let number = item.number ?? 0
        switch item.kind {
        case .pr, .review:
            return DevCopy.string("dev.related.pr \(number)")
        case .issue:
            return item.host == .ado
                ? DevCopy.string("dev.related.work_item \(number)")
                : DevCopy.string("dev.related.issue \(number)")
        case .run:
            let title = item.title ?? ""
            return item.number.map { "\(title) #\($0)" } ?? title
        case .deployment:
            return DevCopy.string("dev.related.deployment")
        case .branch:
            return DevCopy.string("dev.related.branch \(item.title ?? "")")
        case .unknown:
            return item.title ?? item.url ?? ""
        }
    }

    /// The line under the name: its title, state and how it relates, as far as known.
    static func detail(_ item: RelatedItem, page: Page) -> String {
        var parts: [String] = []
        if let title = item.title, item.kind != .run, item.kind != .branch { parts.append(title) }
        if item.kind == .run, let state = item.state {
            parts.append(DevCopy.run(BuildStatus(rawValue: state) ?? .unknown))
        } else if item.kind != .deployment, let state = item.state,
                  ["open", "merged", "closed", "waiting"].contains(state) {
            parts.append(DevCopy.named("dev.related.state.\(state)"))
        }
        switch item.relation {
        case "closes": parts.append(DevCopy.string(page == .issue ? "dev.related.closes_it" : "dev.related.closed_by_this"))
        case "mentions": parts.append(DevCopy.string(page == .issue ? "dev.related.mentions_it" : "dev.related.mentioned"))
        default: break
        }
        return parts.joined(separator: " · ")
    }
}
