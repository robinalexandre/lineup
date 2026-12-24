import SwiftUI

/// The system segmented control "Tout | Pro | Perso" (DESIGN §2.2). When the scope hides
/// something urgent in the other space, that segment carries a 6 pt dot.
public struct ScopePicker: View {
    @Binding var selection: ScopeKind
    let hiddenAttention: [SpaceKind: Int]
    private let dotSize = HubSize.dot

    public init(selection: Binding<ScopeKind>, hiddenAttention: [SpaceKind: Int] = [:]) {
        _selection = selection
        self.hiddenAttention = hiddenAttention
    }

    public var body: some View {
        Picker(CommonCopy.string("scope.label"), selection: $selection) {
            ForEach(ScopeKind.allCases, id: \.self) { scope in
                Text(scope.name)
                    .accessibilityLabel(accessibilityName(scope))
                    .tag(scope)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        // The system segments keep their 13 pt labels at every text size; the placement text
        // that positions the dots must not grow past them, or the dots drift to the corners.
        .overlay { dots.dynamicTypeSize(.large).allowsHitTesting(false).accessibilityHidden(true) }
        .sensoryFeedback(.selection, trigger: selection)
    }

    /// Segments of a system segmented control share the width equally, so each dot sits at the
    /// trailing top of its third, just after the centred word.
    private var dots: some View {
        HStack(spacing: 0) {
            ForEach(ScopeKind.allCases, id: \.self) { scope in
                Text(scope.name)
                    .font(.footnote.weight(.medium))
                    .hidden()
                    .overlay(alignment: .topTrailing) {
                        if hidesAttention(scope) {
                            Circle()
                                .fill(Color.hub.statusAttention)
                                .frame(width: dotSize, height: dotSize)
                                .offset(x: dotSize + 3, y: -1)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .frame(maxWidth: .infinity)
            }
        }
        .animation(HubMotion.spring, value: selection)
    }

    private func hidesAttention(_ scope: ScopeKind) -> Bool {
        guard let space = scope.space, let shown = selection.space, shown != space else { return false }
        return (hiddenAttention[space] ?? 0) > 0
    }

    private func accessibilityName(_ scope: ScopeKind) -> String {
        guard hidesAttention(scope), let space = scope.space, let count = hiddenAttention[space] else { return scope.name }
        return CommonCopy.string("scope.hidden_attention \(count) \(scope.name)")
    }
}

extension View {
    /// Places the `ScopePicker` in the navigation bar, or, on an iPhone's width and when the
    /// system stands the bars up (iPhone Duo folded, DESIGN §19.2 rule 4), as a full-width bar
    /// under the title.
    public func scopePicker(_ selection: Binding<ScopeKind>, hiddenAttention: [SpaceKind: Int] = [:]) -> some View {
        modifier(ScopePickerPlacement(selection: selection, hiddenAttention: hiddenAttention))
    }
}

struct ScopePickerPlacement: ViewModifier {
    @Binding var selection: ScopeKind
    let hiddenAttention: [SpaceKind: Int]
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.paneContext) private var pane

    /// "Work | Personal" and "Trabajo | Personal" run into the buttons of an iPhone's bar.
    /// So does any of them in the narrow bar of a list beside its detail.
    private var fitsInBar: Bool { width != .compact && !pane.isSplit }

    func body(content: Content) -> some View {
        if #available(iOS 27.1, macOS 27.1, *) {
            ToolbarEdgeReader { edge in
                place(content, inBar: edge == nil && fitsInBar)
            }
        } else {
            place(content, inBar: fitsInBar)
        }
    }

    /// Both placements are always applied with conditional contents, so folding never changes
    /// the identity of the screen under them (DESIGN §19.5).
    private func place(_ content: Content, inBar: Bool) -> some View {
        content
            .toolbar {
                if inBar {
                    ToolbarItem(placement: .principal) {
                        ScopePicker(selection: $selection, hiddenAttention: hiddenAttention).fixedSize()
                    }
                }
            }
            .safeAreaBar(edge: .top) {
                if !inBar {
                    ScopePicker(selection: $selection, hiddenAttention: hiddenAttention)
                        .padding(.horizontal, Spacing.screenMargin)
                        .padding(.bottom, Spacing.s)
                }
            }
    }
}

/// Reads `toolbarVerticalEdge`, which only exists from iOS 27.1 and macOS 27.1.
@available(iOS 27.1, macOS 27.1, *)
public struct ToolbarEdgeReader<Content: View>: View {
    @Environment(\.toolbarVerticalEdge) private var edge
    let content: (HorizontalEdge?) -> Content

    public init(@ViewBuilder content: @escaping (HorizontalEdge?) -> Content) {
        self.content = content
    }

    public var body: some View { content(edge) }
}
