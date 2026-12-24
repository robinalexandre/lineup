import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// What the filter controls show and how they change it, built by the screen from the store.
struct SessionsFilterControl {
    let filter: SessionFilter
    let facets: SessionFacets?
    let apply: @MainActor (SessionFilter) -> Void

    /// SwiftUI calls a binding's setter on the main actor, from a closure typed nonisolated.
    func binding<Value>(_ keyPath: WritableKeyPath<SessionFilter, Value> & Sendable) -> Binding<Value> {
        let filter = filter
        let apply = apply
        return Binding {
            filter[keyPath: keyPath]
        } set: { value in
            var changed = filter
            changed[keyPath: keyPath] = value
            MainActor.assumeIsolated { apply(changed) }
        }
    }

    func kindBinding(_ kind: SessionKindFilter) -> Binding<Bool> {
        let filter = filter
        let apply = apply
        return Binding {
            filter.kind == kind
        } set: { isOn in
            var changed = filter
            changed.kind = isOn ? kind : (kind == .interactive ? .all : .interactive)
            MainActor.assumeIsolated { apply(changed) }
        }
    }
}

extension SessionsStore {
    var filterControl: SessionsFilterControl {
        SessionsFilterControl(filter: filter, facets: facets.value) { changed in
            Task { await self.apply(changed) }
        }
    }
}

/// The filters set in the toolbar's menu, as chips under the search field to change or remove
/// (DESIGN §6.7); none while the list is unfiltered. On iPhone they scroll sideways; in the Mac's narrow list column they
/// wrap, so all four stay in view. They never truncate.
struct SessionsFilterBar: View {
    let control: SessionsFilterControl

    var body: some View {
        #if os(macOS)
        FlowLayout(spacing: Spacing.s, lineSpacing: Spacing.xs) {
            chips
        }
        .padding(.horizontal, Spacing.screenMargin)
        #else
        ScrollView(.horizontal) {
            HStack(spacing: Spacing.s) {
                chips
            }
            .padding(.horizontal, Spacing.screenMargin)
        }
        .scrollIndicators(.hidden)
        #endif
    }

    private var filter: SessionFilter { control.filter }

    @ViewBuilder
    private var chips: some View {
        if filter.kind == .automation {
            FilterChip(SessionsCopy.string("sessions.filter.automation"), isOn: control.kindBinding(.automation))
        }
        if filter.kind == .all {
            FilterChip(SessionsCopy.string("sessions.filter.kind.all"), isOn: control.kindBinding(.all))
        }
        if filter.archivedOnly {
            FilterChip(SessionsCopy.string("sessions.manage.filter.archived"), isOn: control.binding(\.archivedOnly))
        }
        if filter.repo != nil { SessionsMenuChip(
            title: filter.repo ?? SessionsCopy.string("sessions.filter.repo"),
            symbol: "folder", isActive: filter.repo != nil, closesOnChangeOf: filter, monospaced: filter.repo != nil
        ) {
            SessionsRepoPicker(repos: control.facets?.repos ?? [], selection: control.binding(\.repo))
        } }
        if filter.machine != nil { SessionsMenuChip(
            title: filter.machine ?? SessionsCopy.string("sessions.filter.machine"),
            symbol: SessionsCopy.machineSymbol(filter.machine ?? ""), isActive: filter.machine != nil, closesOnChangeOf: filter
        ) {
            SessionsMachinePicker(machines: control.facets?.machines ?? [], selection: control.binding(\.machine))
        } }
        if filter.period != .all { SessionsMenuChip(
            title: filter.period == .all ? SessionsCopy.string("sessions.filter.period") : SessionsCopy.period(filter.period),
            symbol: "calendar", isActive: filter.period != .all, closesOnChangeOf: filter
        ) {
            SessionsPeriodPicker(selection: control.binding(\.period))
        } }
    }
}

/// A chip that opens its choices; tinted while its filter is set, like `FilterChip`. A menu on
/// iPhone. On the Mac a menu draws its own label and drops the capsule, so the chip is a button
/// that opens the same choices in a popover, closed once a choice changes the filter.
struct SessionsMenuChip<Content: View>: View {
    let title: String
    let symbol: String
    let isActive: Bool
    let closesOnChangeOf: SessionFilter
    var monospaced = false
    @ViewBuilder var content: Content

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var showsChoices = false

    var body: some View {
        chooser
            .fixedSize()
            .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    @ViewBuilder
    private var chooser: some View {
        #if os(macOS)
        Button {
            showsChoices.toggle()
        } label: {
            label
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showsChoices, arrowEdge: .bottom) {
            SessionsChoices { content }
        }
        .onChange(of: closesOnChangeOf) { _, _ in showsChoices = false }
        #else
        Menu {
            content
        } label: {
            label
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .tint(isActive ? Color.hub.onTint : Color.primary)
        .menuIndicator(.hidden)
        #endif
    }

    private var label: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: symbol).imageScale(.small)
            Text(title)
                .monospaced(monospaced)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .imageScale(.small)
                .fontWeight(.bold)
                .opacity(0.7)
        }
        .font(Font.hub.chip.weight(isActive ? .semibold : .regular))
        .foregroundStyle(isActive ? AnyShapeStyle(Color.hub.onTint) : AnyShapeStyle(.primary))
        .padding(.vertical, SessionsMetrics.chipVerticalPadding)
        .padding(.horizontal, SessionsMetrics.chipHorizontalPadding)
        .background(isActive ? AnyShapeStyle(Color.hub.tint) : AnyShapeStyle(.fill.tertiary), in: .capsule)
        .overlay {
            if contrast == .increased && !isActive { Capsule().strokeBorder(.secondary, lineWidth: 1) }
        }
        .frame(minHeight: HubSize.touchTarget)
        .contentShape(.capsule)
    }
}

/// What a filter chip's popover shows on the Mac.
struct SessionsChoices<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .pickerStyle(.inline)
            .padding(Spacing.l)
            .frame(minWidth: SessionsMetrics.infoMinWidth, alignment: .leading)
    }
}

/// The toolbar's "Filtres" menu: every filter, and how the list is laid out.
struct SessionsFilterMenu: View {
    let control: SessionsFilterControl
    @Environment(HubCapabilities.self) private var capabilities
    @AppStorage(SessionOrder.groupedKey) private var grouped = false

    var body: some View {
        let filter = control.filter
        Menu {
            Picker(selection: control.binding(\.kind)) {
                Text(SessionsCopy.string("sessions.filter.interactive")).tag(SessionKindFilter.interactive)
                Text(SessionsCopy.string("sessions.filter.automation")).tag(SessionKindFilter.automation)
                Text(SessionsCopy.string("sessions.filter.kind.all")).tag(SessionKindFilter.all)
            } label: {
                Text(SessionsCopy.string("sessions.filter.kind"))
            }
            .pickerStyle(.inline)
            Menu {
                SessionsRepoPicker(repos: control.facets?.repos ?? [], selection: control.binding(\.repo))
            } label: {
                Label(filter.repo ?? SessionsCopy.string("sessions.filter.repo"), systemImage: "folder")
            }
            Menu {
                SessionsMachinePicker(machines: control.facets?.machines ?? [], selection: control.binding(\.machine))
            } label: {
                Label(filter.machine ?? SessionsCopy.string("sessions.filter.machine"), systemImage: "laptopcomputer")
            }
            Menu {
                SessionsPeriodPicker(selection: control.binding(\.period))
            } label: {
                Label(SessionsCopy.period(filter.period), systemImage: "calendar")
            }
            if capabilities.managesSessions {
                Toggle(SessionsCopy.string("sessions.manage.filter.archived"), systemImage: "archivebox", isOn: control.binding(\.archivedOnly))
            }
            Divider()
            Toggle(SessionsCopy.string("sessions.filter.grouped"), systemImage: "list.bullet.indent", isOn: $grouped)
            if !filter.isDefault {
                Divider()
                Button {
                    control.apply(SessionFilter())
                } label: {
                    Label(SessionsCopy.string("sessions.filter.clear"), systemImage: "xmark.circle")
                }
            }
        } label: {
            Label(
                SessionsCopy.string("sessions.filter.menu"),
                systemImage: filter.isDefault ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .accessibilityLabel(SessionsCopy.string("sessions.filter.menu"))
    }
}

struct SessionsRepoPicker: View {
    let repos: [SessionFacets.Repo]
    @Binding var selection: String?

    var body: some View {
        Picker(selection: $selection) {
            Text(SessionsCopy.string("sessions.filter.repo.all")).tag(String?.none)
            ForEach(repos) { repo in
                Text(SessionsCopy.string("sessions.filter.repo.item \(repo.repo) \(repo.sessions)")).tag(Optional(repo.repo))
            }
        } label: {
            Text(SessionsCopy.string("sessions.filter.repo"))
        }
        .pickerStyle(.inline)
    }
}

struct SessionsMachinePicker: View {
    let machines: [String]
    @Binding var selection: String?

    var body: some View {
        Picker(selection: $selection) {
            Text(SessionsCopy.string("sessions.filter.machine.all")).tag(String?.none)
            ForEach(machines, id: \.self) { machine in
                Label(machine, systemImage: SessionsCopy.machineSymbol(machine)).tag(Optional(machine))
            }
        } label: {
            Text(SessionsCopy.string("sessions.filter.machine"))
        }
        .pickerStyle(.inline)
    }
}

struct SessionsPeriodPicker: View {
    @Binding var selection: SessionFilter.Period

    var body: some View {
        Picker(selection: $selection) {
            ForEach(SessionFilter.Period.allCases, id: \.self) { period in
                Text(SessionsCopy.period(period)).tag(period)
            }
        } label: {
            Text(SessionsCopy.string("sessions.filter.period"))
        }
        .pickerStyle(.inline)
    }
}
