import HubCore
import HubDesign
import SwiftUI

/// Which repository groups are folded, kept on the device: one `list|section|repo` key per
/// line in a single `@AppStorage` string. Every group is open until the user folds it.
enum GroupFolds {
    static let storageKey = "dev.groups.collapsed"

    static func key(_ list: String, section: String = "", repo: String) -> String {
        "\(list)|\(section)|\(repo)"
    }

    static func binding(_ storage: Binding<String>, key: String) -> Binding<Bool> {
        Binding {
            storage.wrappedValue.split(separator: "\n").contains(Substring(key))
        } set: { collapsed in
            var keys = Set(storage.wrappedValue.split(separator: "\n").map(String.init))
            if collapsed { keys.insert(key) } else { keys.remove(key) }
            storage.wrappedValue = keys.sorted().joined(separator: "\n")
        }
    }

    /// The state a folded group still has to show: failed beats needs-you, nothing otherwise.
    static func attention(_ statuses: some Sequence<ItemStatus>) -> ItemStatus? {
        var found: ItemStatus?
        for status in statuses {
            if status == .failed { return .failed }
            if status == .attention { found = .attention }
        }
        return found
    }
}

/// The repo header of a group: name, count pill, a dot when something inside needs the user,
/// and a chevron that folds the rows. Folded, it takes a light tint.
struct RepoGroupHeader<Trailing: View>: View {
    let repo: String
    let count: Int
    var attention: ItemStatus?
    @Binding var isCollapsed: Bool
    @ViewBuilder var trailing: Trailing
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Spacing.s) {
            Button {
                withAnimation(HubMotion.adapted(HubMotion.spring, reduceMotion: reduceMotion)) {
                    isCollapsed.toggle()
                }
            } label: {
                HStack(spacing: Spacing.s) {
                    Text(repo)
                        .font(.hub.ref(.caption, weight: .medium))
                        .foregroundStyle(DevHeaderColor.text)
                        .textCase(nil)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(count)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(DevHeaderColor.text)
                        .padding(.horizontal, Spacing.s)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.secondary.opacity(0.18)))
                    if let attention, isCollapsed {
                        Circle()
                            .fill(attention.color)
                            .frame(width: 8, height: 8)
                            .accessibilityLabel(attention.word)
                    }
                    Spacer(minLength: Spacing.s)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(DevHeaderColor.text)
                        .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                }
                .contentShape(.rect)
                .hubTouchTarget(width: false)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(DevCopy.string("dev.repo.label \(repo)"))
            .accessibilityValue(isCollapsed ? DevCopy.string("dev.section.collapsed") : DevCopy.string("dev.section.expanded"))
            .accessibilityAddTraits(.isHeader)
            trailing
        }
        .padding(.horizontal, isCollapsed ? Spacing.s : 0)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isCollapsed ? Color.hub.tint.opacity(0.10) : Color.clear)
        )
        .padding(.top, Spacing.xxs)
    }
}

extension RepoGroupHeader where Trailing == EmptyView {
    init(repo: String, count: Int, attention: ItemStatus? = nil, isCollapsed: Binding<Bool>) {
        self.init(repo: repo, count: count, attention: attention, isCollapsed: isCollapsed) { EmptyView() }
    }
}
