import AppKit
import EmLoadServerKit
import SwiftUI
import UniformTypeIdentifiers

enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case account
    case signing
    case certificates
    case diagnostics
    case storage
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .account: return "Account"
        case .signing: return "Signing"
        case .certificates: return "Certificates"
        case .diagnostics: return "Diagnostics"
        case .storage: return "Storage"
        case .about: return "About"
        }
    }

    var subtitle: String {
        switch self {
        case .general: return "How EmLoad connects to devices and handles signed IPAs."
        case .account: return "The Apple ID used for certificates, App IDs and provisioning profiles."
        case .signing: return "The tool EmLoad uses to re-sign an IPA."
        case .certificates: return "Share this Mac's certificate with EmContainer."
        case .diagnostics: return "Check that Python, usbmuxd, Anisette and zsign are ready."
        case .storage: return "Where EmLoad keeps its data and configuration."
        case .about: return "Version and build information for EmLoad."
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .account: return "person.crop.circle"
        case .signing: return "signature"
        case .certificates: return "key.fill"
        case .diagnostics: return "stethoscope"
        case .storage: return "folder"
        case .about: return "info.circle"
        }
    }
}

enum PairingExportKind: String, CaseIterable, Identifiable {
    case remote
    case lockdown

    var id: String { rawValue }

    var title: String {
        switch self {
        case .remote: return "Remote Pairing"
        case .lockdown: return "Lockdown"
        }
    }
}

/// Preferences live in their own window, reached from the application menu.
/// The page is split into a category rail and a single detail pane so each
/// group has room to breathe instead of stacking every card into one scroll.
struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismissWindow) private var dismissWindow

    private var tab: SettingsTab {
        get { state.settingsTab }
        set { state.settingsTab = newValue }
    }

    @State private var connection = "auto"
    @State private var signedDir = ""
    @State private var keepSigned = false
    @State private var emstoreServer = false
    @State private var autoRefresh = true
    @State private var dataDir = ""
    @State private var configFile = ""

    @State private var zsign: SigningStatus?
    @State private var zsignMessage = ""
    @State private var downloadingZsign = false

    @State private var certificateShare: CertificateShare?
    @State private var certificateMessage = ""
    @State private var sharingCertificate = false
    /// 0 = copy the URL next, 1 = token, 2 = fingerprint, 3 = all three copied.
    @State private var certificateCopyStep = 0

    @State private var pairingMessage = ""
    @State private var selectedPairingUDID: String?
    @State private var pairingKind: PairingExportKind = .remote

    @State private var emstore: EmStoreStatus?
    @State private var installingEmStore = false
    @State private var emstorePhase = ""

    @State private var loaded = false

    var body: some View {
        ZStack(alignment: .top) {
            EmTheme.window
                .ignoresSafeArea()

            HStack(spacing: 0) {
                categoryRail
                Rectangle().fill(EmTheme.hairline).frame(width: 1) // sidebar divider
                detailPane
            }
        }
        .background {
            if LiquidGlass.reducesTransparency {
                EmTheme.window
            } else {
                VisualEffectBackdrop(material: .underWindowBackground, blending: .behindWindow)
            }
        }
        .preferredColorScheme(.dark)
        .tint(EmTheme.accent)
        .overlay(alignment: .topTrailing) {
            Button("Done") { dismissWindow(id: AppWindow.settings) }
                .emPrimaryButton()
                .padding(.trailing, 20)
                .padding(.top, 16)
        }
        .task(id: state.isReady) {
            if state.isReady { await load() }
        }
        .sheet(isPresented: $state.showLogin) {
            LoginSheet()
                .environmentObject(state)
        }
    }

    // MARK: - Category rail

    private var categoryRail: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 4) {
                ForEach(SettingsTab.allCases) { item in
                    tabButton(item)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 20)

            Spacer(minLength: 16)
        }
        .frame(width: 212)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background {
            if LiquidGlass.reducesTransparency {
                EmTheme.window
            } else {
                SidebarGlassSurface()
            }
        }
    }

    private func tabButton(_ item: SettingsTab) -> some View {
        let selected = tab == item
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) { state.settingsTab = item }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: item.icon)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 18)
                    .foregroundStyle(selected ? EmTheme.accent : EmTheme.secondary)
                Text(item.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? EmTheme.label : EmTheme.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.12))
                        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 8))
                } else {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.04))
                }
            }
        }
        .buttonStyle(.plain)
        .help(item.subtitle)
    }

    // MARK: - Detail pane

    private var detailPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: tab.title, subtitle: tab.subtitle)
                contentForTab
            }
            .padding(.horizontal, 30)
            .padding(.top, 22)
            .padding(.bottom, 32)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var contentForTab: some View {
        switch tab {
        case .general:
            VStack(alignment: .leading, spacing: 18) {
                canaryCard
                connectionCard
            }
        case .account: AccountView(embedded: true)
        case .signing: signingCard
        case .certificates:
            VStack(alignment: .leading, spacing: 18) {
                emContainerCard
                pairToIOSCard
            }
        case .diagnostics: DiagnosticsView(embedded: true)
        case .storage: dataCard
        case .about: aboutCard
        }
    }

    // MARK: - Canary subscription

    private var canaryCard: some View {
        GlassPanel(padding: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: "flame")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(EmTheme.accent)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Canary")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(EmTheme.label)
                        Text("\(CanarySubscription.monthlyPrice) per month for the Canary release channel. Cancel anytime.")
                            .font(.system(size: 12))
                            .foregroundStyle(EmTheme.tertiary)
                    }
                    Spacer(minLength: 8)
                    if state.canaryEntitled {
                        Text("Active")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.green)
                    }
                }
                if !state.canarySubscriptionNote.isEmpty {
                    Text(state.canarySubscriptionNote)
                        .font(.system(size: 11))
                        .foregroundStyle(EmTheme.secondary)
                }
                HStack(spacing: 8) {
                    if !state.canaryEntitled {
                        Button("Subscribe") { Task { await state.subscribeToCanary() } }
                            .emCompactButton()
                            .disabled(state.canarySubscriptionBusy)
                    }
                    Button("Refresh") { Task { await state.refreshCanarySubscription() } }
                        .emCompactButton()
                        .disabled(state.canarySubscriptionBusy)
                    if CanarySubscription.storedCustomerId() != nil {
                        Button("Manage") { Task { await state.manageCanarySubscription() } }
                            .emCompactButton()
                    }
                }
            }
            .padding(14)
        }
    }

    // MARK: - Connection / signing

    private var connectionCard: some View {
        GlassPanel(padding: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "network")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(EmTheme.accent)
                        .frame(width: 22)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Connection")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(EmTheme.label)
                        Text("Automatic uses USB, then Wi-Fi.")
                            .font(.system(size: 12))
                            .foregroundStyle(EmTheme.tertiary)
                    }
                    Spacer(minLength: 12)
                    Picker("Connection", selection: connectionBinding) {
                        Text("Automatic").tag("auto")
                        Text("USB").tag("usb")
                        Text("Wi-Fi").tag("wifi")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                Divider().opacity(0.35)

                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Keep signed IPAs", isOn: keepSignedBinding)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(EmTheme.label)

                    Toggle("Refresh expiring apps on launch", isOn: autoRefreshBinding)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(EmTheme.label)
                    Text("Re-sign and reinstall apps with 0 days left when EmLoad opens, like Sideloadly. The Apple ID that signed them must be available and the device connected.")
                        .font(.system(size: 11))
                        .foregroundStyle(EmTheme.tertiary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        TextField("Data folder", text: $signedDir)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(EmTheme.label)
                            .onSubmit {
                                Task { await save(["signed_dir": signedDir]) }
                            }
                        Button("Choose…") { chooseSignedFolder() }
                            .emCompactButton()
                        Button("Open") { openFolder(signedDir.isEmpty ? dataDir : signedDir) }
                            .emCompactButton()
                            .disabled(signedDir.isEmpty && dataDir.isEmpty)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(EmTheme.hairline, lineWidth: 1)
                    )
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
        }
    }

    private var signingCard: some View {
        GlassPanel {
            HStack(spacing: 12) {
                Image(systemName: zsign?.available == true ? "checkmark.seal.fill" : "signature")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(zsign?.available == true ? Color.green : EmTheme.tertiary)
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: 2) {
                    Text(zsign?.available == true ? "zsign" : "zsign not found")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(EmTheme.label)
                    Text(zsignDetail)
                        .font(.system(size: 11, design: zsign?.available == true ? .monospaced : .default))
                        .foregroundStyle(EmTheme.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }

                Spacer(minLength: 8)

                if downloadingZsign { ProgressView().controlSize(.small) }
                Button(zsign?.available == true ? "Recheck" : "Download") {
                    Task { await zsignAction() }
                }
                .emSecondaryButton()
                .disabled(downloadingZsign)
                .help("Uses the zsign built for this Mac. Download takes the official release when one exists, and otherwise compiles zsign from source.")
            }
        }
    }

    private var zsignDetail: String {
        if let zsign, zsign.available {
            let path = zsign.path ?? ""
            if let version = zsign.version, !version.isEmpty {
                return path.isEmpty ? version : "\(version)  ·  \(path)"
            }
            return path
        }
        if let error = zsign?.error, !error.isEmpty { return error }
        if !zsignMessage.isEmpty { return zsignMessage }
        return "Download zsign, or set EMLOAD_ZSIGN to a compatible binary."
    }

    private var emContainerCard: some View {
        GlassPanel(padding: certificateShare?.running == true ? 14 : 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "key.fill")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(EmTheme.accent)
                        .frame(width: 22)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("EmContainer")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(EmTheme.label)
                        Text("Share this Mac's certificate on the same network.")
                            .font(.system(size: 12))
                            .foregroundStyle(EmTheme.tertiary)
                    }
                    Spacer(minLength: 12)
                    if certificateShare?.running != true {
                        if sharingCertificate { ProgressView().controlSize(.small) }
                        Button("Share certificate") {
                            Task { await startCertificateShare() }
                        }
                        .emPrimaryButton()
                        .disabled(sharingCertificate)
                    }
                }

                if let certificateShare, certificateShare.running {
                    certificateField("HTTPS URL", certificateShare.url, step: 0)
                    certificateField("Transfer token", certificateShare.token, step: 1)
                    certificateField("SHA-256 fingerprint", certificateShare.fingerprint, step: 2)

                    if !certificateMessage.isEmpty {
                        Text(certificateMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(EmTheme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    HStack(spacing: 8) {
                        Button(certificateCopyTitle) {
                            copyNextCertificateField()
                        }
                        .emPrimaryButton()
                        .disabled(certificateCopyStep >= 3)

                        Button("Stop") {
                            Task { await stopCertificateShare() }
                        }
                        .emSecondaryButton()
                        .disabled(sharingCertificate)
                        Spacer(minLength: 0)
                    }
                } else if !certificateMessage.isEmpty {
                    Text(certificateMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(EmTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Pair a USB device and export the pairing file for the user to import in
    /// EmLoad iOS from the Files app.
    private var pairToIOSCard: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "iphone.circle")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(EmTheme.accent)
                        .frame(width: 22)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pair to iOS")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(EmTheme.label)
                        Text("Pair over USB and save the pairing file for EmLoad iOS.")
                            .font(.system(size: 12))
                            .foregroundStyle(EmTheme.tertiary)
                    }
                    Spacer(minLength: 12)
                    Button("Export Pairing File") {
                        exportPairingFile()
                    }
                    .emPrimaryButton()
                    .disabled(pairingDevices.isEmpty)
                }

                if pairingDevices.isEmpty {
                    Text("Connect your iPhone or iPad by USB, unlock it, and tap Trust.")
                        .font(.system(size: 12))
                        .foregroundStyle(EmTheme.secondary)
                } else {
                    Picker("Type", selection: $pairingKind) {
                        ForEach(PairingExportKind.allCases) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)

                    Picker("Device", selection: pairingDeviceBinding) {
                        ForEach(pairingDevices) { device in
                            Text("\(device.displayName) · \(device.shortUDID)").tag(Optional(device.udid))
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)

                    Text(pairingKind == .remote
                        ? "Remote Pairing is required on current iOS versions and uses the bundled pairing helper. Save the file to a location available in Files on your iPhone, then import it in EmLoad iOS and restart the app. Keep the file private."
                        : "Lockdown pairing works on older iOS versions. Save the file to a location available in Files on your iPhone, then import it in EmLoad iOS and restart the app. Keep the file private.")
                        .font(.system(size: 12))
                        .foregroundStyle(EmTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !pairingMessage.isEmpty {
                    Text(pairingMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(EmTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var pairingDevices: [Device] {
        state.devices.filter { ($0.connection ?? "").localizedCaseInsensitiveContains("usb") }
    }

    private var pairingDeviceBinding: Binding<String?> {
        Binding(
            get: { selectedPairingUDID ?? pairingDevices.first?.udid },
            set: { selectedPairingUDID = $0 }
        )
    }

    /// Pairing/export needs proper testing on a real device.
    private func exportPairingFile() {
        guard let udid = selectedPairingUDID ?? pairingDevices.first?.udid else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "plist") ?? .data]
        panel.nameFieldStringValue = pairingKind == .remote ? "pairingFile.plist" : "\(udid).plist"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.prompt = "Pair & Save"
        panel.message = "EmLoad will pair this iPhone or iPad and save a private \(pairingKind.title) file. Choose an iCloud Drive location available in Files on that device. Existing files are not overwritten."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        pairingMessage = ""
        do {
            if pairingKind == .remote {
                guard let helperPath = PythonLocator.bundledPairHelper() else {
                    throw SetupError.pairingHelperFailed("emload-pair is missing from this build.")
                }
                try EmLoadiOSSetup.exportRemotePairing(
                    udid: udid,
                    to: url,
                    helper: URL(fileURLWithPath: helperPath)
                )
            } else {
                try EmLoadiOSSetup.exportPairing(udid: udid, to: url)
            }
            pairingMessage = "\(pairingKind.title) file saved to \(url.path). Import it in EmLoad iOS, then restart EmLoad iOS."
            state.statusMessage = "EmLoad iOS paired"
            state.appendLog("Paired \(udid) and exported a \(pairingKind.title) pairing record.")
        } catch {
            pairingMessage = "Could not export pairing file: \(error.localizedDescription)"
            state.report(error)
        }
    }

    private var certificateCopyTitle: String {
        switch certificateCopyStep {
        case 0: return "Copy HTTPS URL"
        case 1: return "Copy transfer token"
        case 2: return "Copy fingerprint"
        default: return "Pasted into EmContainer"
        }
    }

    private func certificateField(_ title: String, _ value: String, step: Int) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(certificateCopyStep == step ? EmTheme.accent : EmTheme.tertiary)
                Text(value)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(EmTheme.label)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Button("Copy") { copyCertificateValue(value, advanceTo: step + 1) }
                .emCompactButton()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - EmSideStore

    /// Disabled until further notice. Kept here so it can be re-enabled with a
    /// single line in `contentForTab`.
    private var emstoreCard: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel("EmSideStore")

                Toggle("Automatically install SideStore when a device connects", isOn: emstoreBinding)
                    .font(.callout)

                Text("EmLoad watches usbmuxd and sideloads SideStore to every new device, just like AltServer. This needs a signed-in Apple ID.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Divider().opacity(0.4)

                HStack(spacing: 24) {
                    stat("Apple ID", emstore?.account.authenticated == true
                         ? (emstore?.account.email ?? "signed in")
                         : "not signed in")
                    stat("Local IPAs", "\(emstore?.ipas.count ?? 0)")
                    stat("Devices", "\(emstore?.devices.count ?? 0)")
                    Spacer()
                    if installingEmStore {
                        ProgressView().controlSize(.small)
                        Text(emstorePhase.isEmpty ? "Installing…" : emstorePhase)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Button {
                        Task { await installEmStore() }
                    } label: {
                        Label("Install on all devices", systemImage: "arrow.down.app")
                    }
                    .emSecondaryButton()
                    .disabled(installingEmStore || state.devices.isEmpty)
                    Button {
                        Task { await refreshEmStore() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .emSecondaryButton()
                    .disabled(installingEmStore)
                }

                if let ipa = emstore?.ipas.first {
                    Text(ipa)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
    }

    // MARK: - Data folder

    private var dataCard: some View {
        GlassPanel {
            HStack(spacing: 12) {
                Image(systemName: "folder")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(EmTheme.accent)
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Data folder")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(EmTheme.label)
                    Text(dataDir.isEmpty ? "Not available yet" : dataDir)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(EmTheme.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    if !configFile.isEmpty {
                        Text(configFile)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(EmTheme.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                }
                Spacer(minLength: 8)
                Button("Open") { openFolder(dataDir) }
                    .emSecondaryButton()
                    .disabled(dataDir.isEmpty)
            }
        }
    }

    // MARK: - About

    private var aboutCard: some View {
        GlassPanel {
            HStack(alignment: .center, spacing: 16) {
                BrandMark(size: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text("EmLoad")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(EmTheme.label)
                    Text("emload \(state.engineVersion)")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(EmTheme.secondary)
                        .textSelection(.enabled)
                    Text("Python engine with a native macOS shell.")
                        .font(.system(size: 12))
                        .foregroundStyle(EmTheme.tertiary)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout.weight(.medium))
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    // MARK: - Bindings

    private var connectionBinding: Binding<String> {
        Binding(
            get: { connection },
            set: { value in
                connection = value
                Task { await save(["connection": value]) }
            }
        )
    }

    private var keepSignedBinding: Binding<Bool> {
        Binding(
            get: { keepSigned },
            set: { value in
                keepSigned = value
                Task { await save(["keep_signed": value]) }
            }
        )
    }

    private var emstoreBinding: Binding<Bool> {
        Binding(
            get: { emstoreServer },
            set: { value in
                emstoreServer = value
                Task { await save(["emstore_server": value]) }
            }
        )
    }

    private var autoRefreshBinding: Binding<Bool> {
        Binding(
            get: { autoRefresh },
            set: { value in
                autoRefresh = value
                Task { await save(["auto_refresh": value]) }
            }
        )
    }

    // MARK: - Actions

    private func load() async {
        await state.reloadSettings()
        apply(state.settings)
        loaded = true
        await refreshZsign()
        await refreshCertificateShare()
        // EmSideStore is disabled until further notice.
        // await refreshEmStore()
    }

    private func apply(_ settings: SettingsSnapshot) {
        connection = settings.connection
        signedDir = settings.signedDir
        keepSigned = settings.keepSigned
        emstoreServer = settings.emstoreServer
        autoRefresh = settings.autoRefresh
        dataDir = settings.dataDir
        configFile = settings.configFile
    }

    private func save(_ patch: [String: Any]) async {
        guard loaded else { return }
        await state.saveSettings(patch)
        apply(state.settings)
    }

    private func refreshZsign() async {
        do {
            let raw = try await state.call("signing.status")
            zsign = SigningStatus(dictionary: JSON.dict(raw) ?? [:])
            zsignMessage = ""
        } catch {
            zsignMessage = error.localizedDescription
        }
    }

    private func zsignAction() async {
        if zsign?.available == true {
            await refreshZsign()
            return
        }
        downloadingZsign = true
        state.setBusy(true, "Installing zsign…")
        defer {
            downloadingZsign = false
            state.setBusy(false)
        }
        do {
            _ = try await state.call("signing.download")
            await refreshZsign()
            state.statusMessage = "zsign installed"
        } catch {
            zsignMessage = error.localizedDescription
            state.report(error)
        }
    }

    private func refreshEmStore() async {
        do {
            let raw = try await state.call("emstore.status")
            let status = EmStoreStatus(dictionary: JSON.dict(raw) ?? [:])
            emstore = status
            state.emstore = status
        } catch {
            state.appendLog("EmSideStore status unavailable: \(error.localizedDescription)")
        }
    }

    private func installEmStore() async {
        installingEmStore = true
        emstorePhase = "Starting…"
        state.setBusy(true, "Installing SideStore…")
        defer {
            installingEmStore = false
            emstorePhase = ""
            state.setBusy(false)
        }
        do {
            let raw = try await state.call(
                "emstore.install",
                [:],
                onProgress: { update in
                    if let step = update.step, !step.isEmpty { emstorePhase = step }
                },
                onLog: { message in
                    state.appendLog(message)
                }
            )
            let result = JSON.dict(raw) ?? [:]
            let failed = JSON.int(result["failed"]) ?? 0
            state.statusMessage = failed > 0
                ? "SideStore install finished with \(failed) failure(s)"
                : "SideStore install finished"
        } catch {
            state.report(error)
        }
        await refreshEmStore()
    }

    private func refreshCertificateShare() async {
        do {
            let raw = try await state.call("certificate.transfer.status")
            let share = CertificateShare(dictionary: JSON.dict(raw) ?? [:])
            certificateShare = share.running ? share : nil
        } catch {
            certificateMessage = error.localizedDescription
        }
    }

    private func startCertificateShare() async {
        sharingCertificate = true
        state.setBusy(true, "Sharing certificate…")
        defer {
            sharingCertificate = false
            state.setBusy(false)
        }
        do {
            let raw = try await state.call("certificate.transfer.start")
            let share = CertificateShare(dictionary: JSON.dict(raw) ?? [:])
            certificateShare = share
            certificateCopyStep = 0
            copyCertificateValue(share.url, advanceTo: 1)
            certificateMessage = "HTTPS URL copied. Paste it into EmContainer, then copy the token and fingerprint."
            state.statusMessage = "Certificate ready for EmContainer"
        } catch {
            certificateMessage = error.localizedDescription
            state.report(error)
        }
    }

    private func stopCertificateShare() async {
        sharingCertificate = true
        defer { sharingCertificate = false }
        do {
            _ = try await state.call("certificate.transfer.stop")
            certificateShare = nil
            certificateCopyStep = 0
            certificateMessage = ""
            state.statusMessage = "Stopped sharing the certificate"
        } catch {
            certificateMessage = error.localizedDescription
            state.report(error)
        }
    }

    private func copyNextCertificateField() {
        guard let certificateShare else { return }
        switch certificateCopyStep {
        case 0:
            copyCertificateValue(certificateShare.url, advanceTo: 1)
            certificateMessage = "HTTPS URL copied. Paste it into EmContainer."
        case 1:
            copyCertificateValue(certificateShare.token, advanceTo: 2)
            certificateMessage = "Transfer token copied. Paste it into EmContainer."
        case 2:
            copyCertificateValue(certificateShare.fingerprint, advanceTo: 3)
            certificateMessage = "Fingerprint copied. Paste it, then tap Import certificate from EmLoad."
        default:
            break
        }
    }

    private func copyCertificateValue(_ value: String, advanceTo step: Int) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
        certificateCopyStep = step
    }

    private func chooseSignedFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose Folder"
        panel.message = "Where should EmLoad keep signed .ipa files?"
        if !signedDir.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: signedDir)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        signedDir = url.path
        Task { await save(["signed_dir": url.path]) }
    }

    private func openFolder(_ path: String) {
        guard !path.isEmpty else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }
}

private struct CertificateShare {
    let running: Bool
    let url: String
    let token: String
    let fingerprint: String

    init(dictionary: [String: Any]) {
        running = JSON.bool(dictionary["running"]) ?? false
        url = JSON.string(dictionary["url"]) ?? ""
        token = JSON.string(dictionary["token"]) ?? ""
        fingerprint = JSON.string(dictionary["fingerprint"]) ?? ""
    }
}
