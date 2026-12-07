import AppKit
import SwiftUI

@main
struct EmLoadMacApp: App {
    @StateObject private var state = AppState()

    /// Lets EmLoad iOS show that a Mac with EmLoad Desktop open is nearby.
    private let desktopService: NetService = NetService(
        domain: "local.",
        type: "_emloaddesktop._tcp.",
        name: "EmLoad Desktop",
        port: 49_152
    )

    init() {
        desktopService.publish()
    }

    var body: some Scene {
        Window("EmLoad", id: "main") {
            RootView()
                .environmentObject(state)
                .frame(minWidth: 1_040, minHeight: 700)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1_200, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                Button("Settings…") {
                    NotificationCenter.default.post(name: .emloadShowSettings, object: nil)
                }
                .keyboardShortcut(",", modifiers: .command)
                Button("Check for Updates…") {
                    NotificationCenter.default.post(name: .emloadCheckForUpdates, object: nil)
                }
                Button("Check Diagnostics") {
                    NotificationCenter.default.post(name: .emloadShowDiagnostics, object: nil)
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            }
        }

        Window("Software Update", id: AppWindow.update) {
            UpdatePopup()
                .environmentObject(state)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 520, height: 520)
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        Window("Settings", id: AppWindow.settings) {
            SettingsWindow()
                .environmentObject(state)
                .background(SettingsWindowConfigurator())
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 940, height: 680)
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}

enum AppWindow {
    static let update = "emload-update"
    static let settings = "emload-settings"
}

extension Notification.Name {
    static let emloadShowSettings = Notification.Name("EmLoadShowSettings")
    static let emloadShowDiagnostics = Notification.Name("EmLoadShowDiagnostics")
    static let emloadCheckForUpdates = Notification.Name("EmLoadCheckForUpdates")
    static let emloadPresentUpdate = Notification.Name("EmLoadPresentUpdate")
    static let emloadLibraryRefreshAll = Notification.Name("EmLoadLibraryRefreshAll")
    static let emloadLibraryReload = Notification.Name("EmLoadLibraryReload")
}

enum SidebarPane: String {
    case library
    case devices
}

enum AppSection: String, CaseIterable, Identifiable {
    case sideload
    case sources
    case store
    case jit
    case devices
    case library

    var id: String { rawValue }

    /// Sections offered in the topbar navigation, in display order.
    /// Sideload comes first so it opens by default. Account and Diagnostics
    /// live in the Settings window.
    @MainActor
    static func visible(deviceConnected _: Bool) -> [AppSection] {
        [.sideload, .sources, .jit]
    }

    var title: String {
        switch self {
        case .sideload: return "Sideload"
        case .sources: return "Sources"
        case .store: return "Store"
        case .jit: return "JIT"
        case .devices: return "Devices"
        case .library: return "Library"
        }
    }

    var subtitle: String {
        switch self {
        case .sideload:
            return "Sign and install an .ipa with your own Apple ID. Signatures last seven days."
        case .sources:
            return "AltStore and SideStore sources that provide apps for Store."
        case .store:
            return "Download an IPA and send it to Sideload."
        case .jit:
            return "Turn on just-in-time compilation for a sideloaded app until it quits."
        case .devices:
            return "Phones and iPads visible to EmLoad over USB or Wi-Fi."
        case .library:
            return "Apps EmLoad has installed, with their remaining signature lifetime."
        }
    }

    var icon: String {
        switch self {
        case .sideload: return "square.and.arrow.down"
        case .sources: return "list.bullet"
        case .store: return "bag"
        case .jit: return "bolt"
        case .devices: return "iphone"
        case .library: return "square.grid.2x2"
        }
    }
}

struct RootView: View {
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var state: AppState
    @StateObject private var libraryToolbar = LibraryToolbarModel()
    @State private var section: AppSection = AppSection(
        rawValue: ProcessInfo.processInfo.environment["EMLOAD_SECTION"] ?? ""
    ) ?? .sideload
    @State private var sidebarPane: SidebarPane = .library
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showLog = false
    @State private var showWhatsNew = false
    @State private var whatsNewVersion: String?

    var body: some View {
        ZStack(alignment: .top) {
            EmTheme.window
                .ignoresSafeArea()

            // While the Canary paywall is up, keep only the paywall on screen.
            // Rendering the shell would leave its navigation topbar visible
            // above the opaque paywall content, so unsubscribed users get a
            // clean gate with no app chrome behind it.
            if state.canaryPaywallActive {
                CanaryPaywallView()
                    .environmentObject(state)
            } else if let error = state.startupError {
                StartupFailureView(message: error)
                    .background(EmTheme.window)
            } else {
                shell
            }
        }
        .sheet(isPresented: $showWhatsNew) {
            WhatsNewView(versionLabel: whatsNewVersion) { showWhatsNew = false }
        }
        .sheet(
            isPresented: Binding(
                get: { state.otaPhase != .idle },
                set: { if !$0 { state.dismissOTAUpdate() } }
            )
        ) {
            OTASplashView()
                .environmentObject(state)
        }
        .background(WindowConfigurator())
        .preferredColorScheme(.dark)
        .tint(EmTheme.accent)
        .frame(minWidth: 1_040, minHeight: 700)
        .environmentObject(libraryToolbar)
        .task { await state.initialize() }
        .task { await state.checkForAppUpdate() }
        .task { await presentWhatsNewIfNeeded() }
        .sheet(isPresented: $showLog) {
            LogSheet()
                .environmentObject(state)
        }
        .onReceive(NotificationCenter.default.publisher(for: .emloadShowSettings)) { _ in
            openWindow(id: AppWindow.settings)
        }
        .onReceive(NotificationCenter.default.publisher(for: .emloadShowDiagnostics)) { _ in
            state.settingsTab = .diagnostics
            openWindow(id: AppWindow.settings)
        }
        .onReceive(NotificationCenter.default.publisher(for: .emloadCheckForUpdates)) { _ in
            Task { await state.checkForAppUpdate(interactive: true) }
        }
        .onChange(of: state.devices) { _, _ in
            reconcileSection()
        }
        .onChange(of: state.isReady) { _, _ in
            reconcileSection()
        }
        .onChange(of: state.isBusy) { _, _ in
            reconcileSection()
        }
        .onAppear { reconcileSection() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            state.shutdown()
        }
        .alert(
            "EmLoad",
            isPresented: Binding(
                get: { state.alertMessage != nil },
                set: { if !$0 { state.alertMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { state.alertMessage = nil }
        } message: {
            Text(state.alertMessage ?? "")
        }
    }

    private var shell: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    sidebarToggleButton
                    Spacer(minLength: 0)
                    paneButton("app.grid", pane: .library)
                    paneButton("iphone.gen2", pane: .devices)
                }
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 4)

                switch sidebarPane {
                case .library:
                    LibraryView(inspector: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .devices:
                    SidebarDevicesView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } detail: {
            VStack(spacing: 0) {
                page
                    .padding(.top, 8)
            }
            .background(EmTheme.window)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(EmTheme.hairline)
                        .frame(height: 1)
                    StatusBar(showLog: $showLog)
                }
                .background(EmTheme.window)
            }
        }
        .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 280)
        .toolbar(removing: .sidebarToggle)
        .toolbar(removing: .title)
        .toolbarTitleMenu { }
        .toolbar {
            if columnVisibility == .detailOnly {
                ToolbarItem(placement: .navigation) {
                    sidebarToggleButton
                }
            }
            ToolbarItem(placement: .principal) {
                Picker("Navigation", selection: $section) {
                    ForEach(AppSection.visible(deviceConnected: !state.devices.isEmpty)) { item in
                        Label(item.title, systemImage: item.icon)
                            .tag(item)
                            .help(item.subtitle)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 260)
                .glassEffect(.regular, in: Capsule())
            }
        }
    }

    @ViewBuilder
    private var page: some View {
        switch section {
        case .devices: DevicesView()
        case .sources: SourcesView { path in
            state.pendingIPAPath = path
            section = .sideload
        }
        case .store:
            IPAStoreView { path in
                state.pendingIPAPath = path
                section = .sideload
            }
        case .sideload: SideloadView()
        case .library: LibraryView()
        case .jit: JitView()
        }
    }

    /// Collapses or restores the sidebar. Lives in the sidebar's pane-button
    /// row (and in the toolbar while the sidebar is hidden) in place of the
    /// system toggle SwiftUI would otherwise add to the sidebar's title bar.
    private var sidebarToggleButton: some View {
        let visible = columnVisibility != .detailOnly
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                columnVisibility = visible ? .detailOnly : .all
            }
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(EmTheme.secondary)
                .frame(width: 30, height: 26)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular, in: Capsule())
        .help(visible ? "Hide Sidebar" : "Show Sidebar")
        .accessibilityLabel(visible ? "Hide Sidebar" : "Show Sidebar")
    }

    @ViewBuilder
    private func paneButton(_ icon: String, pane: SidebarPane) -> some View {
        let selected = sidebarPane == pane
        Button {
            withAnimation(.easeInOut(duration: 0.18)) { sidebarPane = pane }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(selected ? EmTheme.label : EmTheme.secondary)
                .frame(width: 30, height: 26)
                .contentShape(Capsule())
                .background {
                    if selected {
                        Capsule().fill(Color.white.opacity(0.10))
                    }
                }
        }
        .buttonStyle(.plain)
        .glassEffect(.regular, in: Capsule())
        .help(pane == .library ? "Library" : "Devices")
        .accessibilityLabel(pane == .library ? "Library" : "Devices")
    }

    private func presentWhatsNewIfNeeded() async {
        guard EmLoadWhatsNew.shouldShow else { return }
        // Consume the OTA handoff so the sheet names the version just installed
        // and does not reappear on the following launch.
        if let installed = EmLoadUpdateHandoff.consumePending() {
            whatsNewVersion = "EmLoad \(installed)"
        }
        // Let the main window settle before presenting the sheet.
        try? await Task.sleep(nanoseconds: 800_000_000)
        showWhatsNew = true
    }

    private func reconcileSection() {
        let visible = AppSection.visible(deviceConnected: !state.devices.isEmpty)
        guard !visible.contains(section) else { return }
        section = .sideload
    }

}

/// Compact devices pane for the left sidebar.
private struct SidebarDevicesView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Devices")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(EmTheme.label)
                Circle()
                    .fill(state.devices.isEmpty ? EmTheme.tertiary : Color.green)
                    .frame(width: 7, height: 7)
                Spacer(minLength: 0)
                Button {
                    Task { await state.refreshDevices() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12))
                        .foregroundStyle(EmTheme.secondary)
                        .frame(width: 26, height: 26)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Refresh devices")
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)

            ScrollView {
                if state.devices.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "iphone.gen2")
                            .font(.system(size: 28))
                            .foregroundStyle(EmTheme.tertiary)
                        Text("No device connected")
                            .font(.system(size: 12))
                            .foregroundStyle(EmTheme.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 40)
                } else {
                    VStack(spacing: 8) {
                        ForEach(state.devices) { device in
                            HStack(spacing: 8) {
                                Image(systemName: "iphone.gen2")
                                    .font(.system(size: 16))
                                    .foregroundStyle(EmTheme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(device.displayName)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(EmTheme.label)
                                        .lineLimit(1)
                                    Text(device.connectionLabel)
                                        .font(.system(size: 10))
                                        .foregroundStyle(EmTheme.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(10)
                            .background(EmTheme.elevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                }
            }
        }
    }
}

// MARK: - Status bar

struct StatusBar: View {
    @Binding var showLog: Bool
    @EnvironmentObject private var state: AppState

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(state.isReady ? Color.green : Color.orange)
                .frame(width: 7, height: 7)

            Text(state.statusMessage)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(EmTheme.secondary)

            if state.isBusy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(state.busyMessage)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(.quaternary, in: Capsule())
            }

            Spacer(minLength: 12)

            Button {
                showLog = true
            } label: {
                Image(systemName: "text.alignleft")
                    .foregroundStyle(EmTheme.secondary)
            }
            .buttonStyle(.plain)
            .help("Show the full engine log")
        }
        .font(.caption)
        .padding(.horizontal, 28)
        .padding(.vertical, 8)
    }
}

// MARK: - Startup failure

struct StartupFailureView: View {
    let message: String
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack {
            GlassPanel(cornerRadius: 22) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("The EmLoad engine could not start")
                                .font(.title3.weight(.semibold))
                            Text("The SwiftUI shell is running, but the Python engine is offline.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Text(message)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.black.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))

                    HStack {
                        Button("Retry") { state.retryStartup() }
                            .emPrimaryButton()
                        Button("Quit") { NSApplication.shared.terminate(nil) }
                            .emSecondaryButton()
                        Spacer()
                    }
                }
            }
            .frame(maxWidth: 720)
            .padding(40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
