import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The words and figures of the computers' status (`Sessions.xcstrings`, `sessions.computers.*`).
/// The hub sends numbers only: every sentence is the app's.
enum ComputersCopy {
    static func string(_ key: String.LocalizationValue) -> String { SessionsCopy.string(key) }

    /// "212 GB", "1,8 To": binary units, in the language of the app.
    static func size(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .binary).locale(.hub))
    }

    static func count(_ n: Int) -> String { string("sessions.computers.count \(n)") }

    static func warning(_ warning: ComputerStatus.Warning) -> String {
        switch warning {
        case .diskLow: string("sessions.computers.warning.disk_low")
        case .batteryLow: string("sessions.computers.warning.battery_low")
        }
    }

    /// "Disque presque plein sur tower", for the one chip the summary shows.
    static func warnings(of computer: ComputerStatus) -> String? {
        let names = computer.knownWarnings.map(warning).joined(separator: ", ")
        return names.isEmpty ? nil : string("sessions.computers.warning.on \(names) \(computer.machine)")
    }

    /// "3 jours", "5 minutes": the uptime in one unit.
    static func uptime(_ seconds: Int) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = seconds >= 86_400 ? [.day] : seconds >= 3_600 ? [.hour] : [.minute]
        formatter.maximumUnitCount = 1
        formatter.unitsStyle = .full
        var calendar = Calendar.current
        calendar.locale = .hub
        formatter.calendar = calendar
        return formatter.string(from: TimeInterval(max(seconds, 60))) ?? ""
    }

    /// "Uploader 1.6", "Runner 1.3": only the versions the computer reported, never a blank.
    static func versions(of computer: ComputerStatus) -> [String] {
        var lines: [String] = []
        if let version = computer.uploaderVersion { lines.append(string("sessions.computers.version.uploader \(version)")) }
        if let version = computer.runnerVersion { lines.append(string("sessions.computers.version.runner \(version)")) }
        return lines
    }

    /// One figure as the row shows it; an unknown one has no row, never 0.
    struct Figure: Identifiable, Hashable {
        enum Kind: String { case battery, cpu, memory, disk, uptime }
        var kind: Kind
        var label: String
        var value: String
        /// 0 to 100 when the figure is a gauge.
        var gauge: Double?
        var isHigh: Bool
        var id: String { kind.rawValue }
    }

    static func figures(_ computer: ComputerStatus) -> [Figure] {
        var shown: [Figure] = []
        if let battery = computer.battery {
            let percent = UsageCopy.percent(Double(battery.percent))
            let value = battery.charging
                ? string("sessions.computers.battery.charging \(percent)")
                : battery.plugged ? string("sessions.computers.battery.plugged \(percent)") : percent
            shown.append(Figure(
                kind: .battery, label: string("sessions.computers.battery"), value: value,
                gauge: Double(min(max(battery.percent, 0), 100)), isHigh: battery.percent <= 15 && !battery.plugged
            ))
        }
        if let cpu = computer.cpu {
            let cores = string("sessions.computers.cores \(cpu.cores)")
            let value = string("sessions.computers.cpu.value \(UsageCopy.percent(cpu.percent)) \(cores)")
            shown.append(Figure(
                kind: .cpu, label: string("sessions.computers.cpu"), value: value,
                gauge: min(max(cpu.percent, 0), 100), isHigh: cpu.percent >= 90
            ))
        }
        if let memory = computer.memory, let used = computer.memoryUsedPercent {
            let value = string("sessions.computers.memory.value \(UsageCopy.percent(used)) \(size(memory.free)) \(size(memory.total))")
            shown.append(Figure(kind: .memory, label: string("sessions.computers.memory"), value: value, gauge: used, isHigh: used >= 90))
        }
        if let disk = computer.disk, let used = computer.diskUsedPercent {
            let value = string("sessions.computers.disk.value \(size(disk.free)) \(size(disk.total))")
            shown.append(Figure(
                kind: .disk, label: string("sessions.computers.disk"), value: value, gauge: used,
                isHigh: computer.knownWarnings.contains(.diskLow)
            ))
        }
        if let seconds = computer.uptimeSeconds, seconds >= 0 {
            shown.append(Figure(kind: .uptime, label: string("sessions.computers.uptime"), value: uptime(seconds), gauge: nil, isHigh: false))
        }
        return shown
    }
}

/// The computers under the plan (API §8.9, DESIGN §6.7): how many reported and which warn, and
/// each one's battery, CPU, memory, free disk, uptime and last seen on demand. Nothing on a hub
/// without it or while no computer ever reported; an unreadable answer says so with Réessayer.
struct ComputersRow: View {
    @Environment(SessionsStore.self) private var store
    @State private var isOpen: Bool

    init(startsOpen: Bool = false) { _isOpen = State(initialValue: startsOpen) }

    var body: some View {
        if store.showsComputers {
            TimelineView(.periodic(from: .now, by: 60)) { timeline in
                content(now: HubClock.now(after: timeline.date))
            }
            .listRowInsets(EdgeInsets(top: Spacing.xs, leading: Spacing.m, bottom: Spacing.xs, trailing: Spacing.m))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        if !store.computers.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Button {
                    withAnimation(.snappy) { isOpen.toggle() }
                } label: {
                    summary
                }
                .buttonStyle(.plain)
                .accessibilityHint(ComputersCopy.string("sessions.computers.show"))
                if isOpen {
                    ForEach(store.computers) { computer in
                        ComputerLine(computer: computer, now: now)
                    }
                }
            }
        } else if store.computersError != nil {
            HStack(spacing: Spacing.s) {
                Text(ComputersCopy.string("sessions.computers.failed"))
                    .foregroundStyle(Color.hub.rowSecondary)
                Button(CommonCopy.retry) { Task { await store.refreshComputers() } }
                    .buttonStyle(.borderless)
            }
            .font(.hub.footnote)
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.s) {
                Text(ComputersCopy.string("sessions.computers.title"))
                    .font(.hub.footnote.weight(.semibold))
                Text(ComputersCopy.count(store.computers.count))
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                Spacer(minLength: 0)
                Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                    .font(.hub.meta)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .accessibilityHidden(true)
            }
            ForEach(store.computers.compactMap { ComputersCopy.warnings(of: $0) }, id: \.self) { text in
                Chip(text, symbol: "exclamationmark.triangle.fill", tone: .status(.waiting), size: .small)
            }
        }
        .contentShape(.rect)
    }
}

/// A computer under the summary: its name, what warns, when it was seen and its figures.
private struct ComputerLine: View {
    let computer: ComputerStatus
    let now: Date
    @Environment(Router.self) private var router
    private let ages = RelativeAge()

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(spacing: Spacing.s) {
                Button {
                    router.open(.settings(.computer(computer.machine)))
                } label: {
                    Label(computer.machine, systemImage: SessionsCopy.machineSymbol(computer.machine))
                        .font(.hub.meta.weight(.medium))
                }
                .buttonStyle(.borderless)
                .accessibilityHint(ComputersCopy.string("sessions.computers.open"))
                .help(ComputersCopy.string("sessions.computers.open"))
                if computer.running {
                    Text(ComputersCopy.string("sessions.computers.running"))
                        .font(.hub.meta)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                Spacer(minLength: 0)
                if let seen = computer.observedAt {
                    Text(ComputersCopy.string("sessions.computers.seen \(ages.ago(seen, now: now))"))
                        .font(.hub.meta)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .lineLimit(1)
                }
            }
            if let text = ComputersCopy.warnings(of: computer) {
                Chip(text, symbol: "exclamationmark.triangle.fill", tone: .status(.waiting), size: .small)
                    .help(ComputersCopy.string("sessions.computers.warning.hint"))
            }
            ForEach(ComputersCopy.figures(computer)) { figure in
                ComputerFigureLine(figure: figure)
            }
            let versions = ComputersCopy.versions(of: computer)
            if !versions.isEmpty {
                Text(versions.joined(separator: " · "))
                    .font(.hub.meta)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            if computer.needsClientUpdate {
                Chip(
                    ComputersCopy.string("sessions.computers.needs_update"), symbol: "arrow.triangle.2.circlepath",
                    tone: .status(.waiting), size: .small)
                Text(ComputersCopy.string("sessions.computers.needs_update.hint"))
                    .font(.hub.meta)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
        }
        .padding(.leading, Spacing.s)
        .accessibilityElement(children: .contain)
    }
}

/// One figure: its name, a bar when it is a share, and its value.
struct ComputerFigureLine: View {
    let figure: ComputersCopy.Figure

    var body: some View {
        HStack(spacing: Spacing.s) {
            Text(figure.label)
                .frame(minWidth: 72, alignment: .leading)
            if let gauge = figure.gauge {
                ProgressView(value: gauge, total: 100)
                    .tint(figure.isHigh ? Color.hub.statusPending : Color.secondary)
                    .frame(maxWidth: 80)
                    .accessibilityHidden(true)
            }
            Text(figure.value)
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
        .font(.hub.meta)
        .foregroundStyle(Color.hub.rowSecondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(figure.label), \(figure.value)")
    }
}
