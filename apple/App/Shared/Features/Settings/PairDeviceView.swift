import CoreImage
import CoreImage.CIFilterBuiltins
import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// "Appairer un appareil" (DESIGN §9.1): a QR code and a link, valid 10 minutes, for the new
/// device to scan or open. The code is asked for when the screen opens and again on demand.
struct PairDeviceView: View {
    private enum Phase {
        case loading
        case ready(PairingCode)
        case failed(APIError)
        /// The other device used the code.
        case paired(Device)
    }

    static let pollInterval: Duration = .seconds(4)

    @Environment(AppModel.self) private var model
    @Environment(DevicesStore.self) private var devices
    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase = .loading
    @State private var known: Set<String> = []
    @State private var copied = false
    @ScaledMetric(relativeTo: .body) private var qrSide: CGFloat = 220

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xxl) {
                VStack(spacing: Spacing.s) {
                    Text(SettingsCopy.string("settings.pair.title"))
                        .font(.hub.stateSentence)
                    Text(SettingsCopy.string("settings.pair.detail"))
                        .font(.hub.rowContext)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                .multilineTextAlignment(.center)

                switch phase {
                case .loading:
                    qrPlaceholder
                        .overlay { ProgressView() }
                        .accessibilityLabel(CommonCopy.string("common.loading"))
                case .ready(let code):
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        content(code, now: HubClock.now)
                    }
                case .failed(let error):
                    qrPlaceholder
                        .overlay {
                            Image(systemName: ErrorCopy.symbol(for: error.settingsErrorCase()))
                                .font(.largeTitle)
                                .foregroundStyle(Color.hub.rowSecondary)
                        }
                    VStack(spacing: Spacing.m) {
                        Text(ErrorCopy.message(for: error.settingsErrorCase()))
                            .font(.hub.rowContext)
                            .foregroundStyle(Color.hub.rowSecondary)
                            .multilineTextAlignment(.center)
                        Button(CommonCopy.retry, systemImage: "arrow.clockwise") { Task { await load() } }
                            .buttonStyle(.bordered)
                    }
                case .paired(let device):
                    paired(device)
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.vertical, Spacing.xxl)
            .frame(maxWidth: HubSize.readingWidth)
            .frame(maxWidth: .infinity)
        }
        .background(Color.hubGroupedBackground)
        .navigationTitle(SettingsCopy.string("settings.devices.pair"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #else
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(CommonCopy.close) { dismiss() }
            }
        }
        #endif
        .task { await load() }
        .task(id: pollingCode) { await watchForNewDevice() }
    }

    private func paired(_ device: Device) -> some View {
        VStack(spacing: Spacing.l) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(Color.hub.statusOk)
                .accessibilityHidden(true)
            VStack(spacing: Spacing.xs) {
                Text(SettingsCopy.string("settings.pair.paired \(device.name)"))
                    .font(.hub.cardTitle)
                Text(SettingsCopy.string("settings.pair.paired.detail"))
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            .multilineTextAlignment(.center)
            Button {
                dismiss()
            } label: {
                Text(CommonCopy.done).frame(maxWidth: 320)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(.top, Spacing.l)
    }

    /// The code being shown, while it can still be used.
    private var pollingCode: String? {
        if case .ready(let code) = phase { return code.code }
        return nil
    }

    /// Reads the devices while the code is valid, and says so as soon as a new app appears.
    private func watchForNewDevice() async {
        guard case .ready(let code) = phase else { return }
        while !Task.isCancelled, code.expiresAt > HubClock.now {
            try? await Task.sleep(for: Self.pollInterval)
            guard !Task.isCancelled else { return }
            await devices.refresh()
            if let device = devices.apps.first(where: { !known.contains($0.id) && !$0.isMe }) {
                withAnimation { phase = .paired(device) }
                return
            }
        }
    }

    @ViewBuilder
    private func content(_ code: PairingCode, now: Date) -> some View {
        let remaining = code.expiresAt.timeIntervalSince(now)
        let expired = remaining <= 0
        VStack(spacing: Spacing.xl) {
            SettingsQRCode(text: code.pairURL)
                .frame(width: qrSide, height: qrSide)
                .padding(Spacing.l)
                .background(.white, in: .rect(cornerRadius: Radius.card, style: .continuous))
                .hubFloatingShadow()
                .blur(radius: expired ? 8 : 0)
                .opacity(expired ? 0.4 : 1)
                .overlay {
                    if expired {
                        Label(SettingsCopy.string("settings.pair.expired"), systemImage: "clock.badge.xmark")
                            .font(.hub.cardTitle)
                            .padding(.horizontal, Spacing.l)
                            .padding(.vertical, Spacing.s)
                            .background(.regularMaterial, in: .capsule)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel(SettingsCopy.string("settings.pair.qr"))
                .animation(.default, value: expired)

            VStack(spacing: Spacing.xs) {
                Text(Self.spaced(code.code))
                    .font(.system(.title2, design: .monospaced, weight: .semibold))
                    .textSelection(.enabled)
                    .accessibilityLabel(SettingsCopy.string("settings.pair.code \(code.code.map(String.init).joined(separator: " "))"))
                Label(expiry(remaining), systemImage: expired ? "exclamationmark.circle.fill" : "timer")
                    .font(.hub.rowContext.monospacedDigit())
                    .foregroundStyle(expired || remaining < 60 ? Color.hub.statusPendingText : .secondary)
                    .contentTransition(.numericText(countsDown: true))
            }

            actions(code, expired: expired)
        }
    }

    @ViewBuilder
    private func actions(_ code: PairingCode, expired: Bool) -> some View {
        if expired {
            Button {
                Task { await load() }
            } label: {
                Label(SettingsCopy.string("settings.pair.new"), systemImage: "arrow.clockwise")
                    .frame(maxWidth: 320)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.m) { actionButtons(code) }
                VStack(spacing: Spacing.m) { actionButtons(code) }
            }
            Button(SettingsCopy.string("settings.pair.new"), systemImage: "arrow.clockwise") { Task { await load() } }
                .buttonStyle(.borderless)
                .font(.hub.rowContext)
        }
    }

    @ViewBuilder
    private func actionButtons(_ code: PairingCode) -> some View {
        if let url = URL(string: code.pairURL) {
            ShareLink(item: url) {
                Label(SettingsCopy.string("settings.pair.share"), systemImage: "square.and.arrow.up")
                    .frame(minWidth: 150)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        Button {
            SettingsAppInfo.copyToPasteboard(code.pairURL)
            withAnimation { copied = true }
            Task {
                try? await Task.sleep(for: .seconds(2))
                withAnimation { copied = false }
            }
        } label: {
            Label(copied ? CommonCopy.copied : SettingsCopy.string("settings.pair.copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                .frame(minWidth: 150)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }

    private var qrPlaceholder: some View {
        RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
            .fill(.quaternary)
            .frame(width: qrSide + 2 * Spacing.l, height: qrSide + 2 * Spacing.l)
    }

    private func expiry(_ remaining: TimeInterval) -> String {
        guard remaining > 0 else { return SettingsCopy.string("settings.pair.expired.detail") }
        let seconds = Int(remaining.rounded(.up))
        return SettingsCopy.string("settings.pair.expires \(String(format: "%d:%02d", seconds / 60, seconds % 60))")
    }

    private func load() async {
        phase = .loading
        await devices.refresh()
        known = Set(devices.state.value?.devices.map(\.id) ?? [])
        do throws(APIError) {
            let code = try await devices.newPairingCode()
            phase = .ready(SettingsDemo.pairingCode(code, model: model))
        } catch {
            phase = .failed(error)
        }
    }

    /// "HG3N Q4YB CP": groups of four, easier to read aloud and to type.
    static func spaced(_ code: String) -> String {
        stride(from: 0, to: code.count, by: 4).map { start in
            let from = code.index(code.startIndex, offsetBy: start)
            let to = code.index(from, offsetBy: min(4, code.count - start))
            return String(code[from..<to])
        }
        .joined(separator: " ")
    }
}

/// A QR code drawn from its text, sharp at every size, always dark on white so any camera
/// reads it in dark mode too.
struct SettingsQRCode: View {
    let text: String

    var body: some View {
        if let image = Self.image(for: text) {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
        } else {
            Image(systemName: "qrcode").resizable().scaledToFit().foregroundStyle(.black)
        }
    }

    static func image(for text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}

#Preview {
    NavigationStack { SettingsRootView(route: .pairDevice) }
        .previewEnvironment()
}
