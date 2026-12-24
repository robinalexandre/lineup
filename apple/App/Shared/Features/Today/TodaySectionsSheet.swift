import HubCore
import HubDesign
import SwiftUI

/// "Réorganiser les sections" (DESIGN §5): the sections of the scope on screen, dragged into the
/// order this device shows them in, each but "À traiter" with a switch to hide it. Every change is
/// saved at once; "OK" only closes the sheet.
struct TodaySectionsSheet: View {
    let scope: Scope
    @Environment(SettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            list
                .navigationTitle(TodayCopy.string("today.sections.title"))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(TodayCopy.string("today.sections.done")) { dismiss() }
                    }
                }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #else
        .frame(minWidth: 380, idealWidth: 420, minHeight: 460, idealHeight: 520)
        #endif
    }

    private var list: some View {
        List {
            Section {
                ForEach(sections, id: \.self) { section in
                    row(section)
                }
                .onMove { source, destination in
                    change { $0.move(fromOffsets: source, toOffset: destination, in: scope) }
                }
            } header: {
                Text(TodayCopy.string("today.sections.header \(TodayMapping.scopeKind(scope).name)"))
            } footer: {
                #if os(iOS)
                hint
                #endif
            }

            Section {
                #if os(macOS)
                // A Mac list footer keeps one line; the hint wraps as a row.
                hint.foregroundStyle(Color.hub.rowSecondary)
                #endif
                Button(TodayCopy.string("today.sections.reset")) {
                    withAnimation(HubMotion.adapted(HubMotion.spring, reduceMotion: reduceMotion)) {
                        change { $0.reset(scope) }
                    }
                }
                .disabled(order.isDefault(in: scope))
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        .environment(\.editMode, .constant(.active))
        #else
        .listStyle(.inset)
        .safeAreaInset(edge: .top, spacing: 0) {
            Text(TodayCopy.string("today.sections.title"))
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Spacing.l)
                .padding(.top, Spacing.l)
                .padding(.bottom, Spacing.s)
        }
        #endif
    }

    private var hint: some View {
        Text(TodayCopy.string("today.sections.footer"))
            .font(.footnote)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func row(_ section: TodayLayout.Section) -> some View {
        let name = TodayCopy.sectionName(section)
        // One VoiceOver element per row: the switch, named after its section, or the row itself.
        if section.canHide {
            LabeledContent {
                Toggle(name, isOn: shown(section))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .accessibilityActions { moveActions(section) }
            } label: {
                rowLabel(name)
                    .foregroundStyle(order.isHidden(section, in: scope) ? .secondary : .primary)
                    .accessibilityHidden(true)
            }
            .moveMenu { moveActions(section) }
        } else {
            LabeledContent {
                Text(TodayCopy.string("today.sections.always"))
                    .foregroundStyle(Color.hub.rowSecondary)
            } label: {
                rowLabel(name)
            }
            .accessibilityElement(children: .combine)
            .accessibilityActions { moveActions(section) }
            .moveMenu { moveActions(section) }
        }
    }

    /// The Mac shows where to drag a row from; the iPhone's edit mode draws its own handle.
    @ViewBuilder
    private func rowLabel(_ name: String) -> some View {
        #if os(macOS)
        HStack(spacing: Spacing.s) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(Color.secondary.opacity(0.6))
            Text(name)
        }
        #else
        Text(name)
        #endif
    }

    /// VoiceOver's actions on a row, and its menu on the Mac: one place up or down.
    @ViewBuilder
    private func moveActions(_ section: TodayLayout.Section) -> some View {
        let index = sections.firstIndex(of: section) ?? 0
        if index > 0 {
            Button(TodayCopy.string("today.sections.move_up")) { move(section, by: -1) }
        }
        if index < sections.count - 1 {
            Button(TodayCopy.string("today.sections.move_down")) { move(section, by: 1) }
        }
    }

    private var order: TodaySectionOrder { settings.device.todaySections }

    private var sections: [TodayLayout.Section] { order.sections(in: scope) }

    private func shown(_ section: TodayLayout.Section) -> Binding<Bool> {
        Binding {
            !order.isHidden(section, in: scope)
        } set: { isShown in
            change { $0.setHidden(!isShown, section, in: scope) }
        }
    }

    private func move(_ section: TodayLayout.Section, by offset: Int) {
        withAnimation(HubMotion.adapted(HubMotion.spring, reduceMotion: reduceMotion)) {
            change { $0.move(section, by: offset, in: scope) }
        }
    }

    private func change(_ edit: (inout TodaySectionOrder) -> Void) {
        settings.updateDevice { edit(&$0.todaySections) }
    }
}

private extension View {
    /// The Mac's right-click menu on a row; the iPhone moves rows by their handle.
    @ViewBuilder
    func moveMenu(@ViewBuilder _ actions: () -> some View) -> some View {
        #if os(macOS)
        contextMenu { actions() }
        #else
        self
        #endif
    }
}

#Preview("Sections") {
    TodaySectionsSheet(scope: .all)
        .previewEnvironment()
}
