import SwiftUI

/// Shared state for the library toolbar. The Library owns the real work; the
/// toolbar only needs enough to reflect busy/app-count state.
@MainActor
final class LibraryToolbarModel: ObservableObject {
    @Published var isLoading = false
    @Published var isRefreshing = false
    @Published var appCount = 0
}

struct LibraryView: View {
    var inspector = false
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var toolbarModel: LibraryToolbarModel

    @State private var apps: [LibraryApp] = []
    @State private var isLoading = false
    @State private var isRefreshing = false
    @State private var activeRefreshBundleID: String?
    @State private var refreshProgress: Double?
    @State private var status = ""
    @State private var pendingAction: PendingAction?

    init(inspector: Bool = false) {
        self.inspector = inspector
    }

    var body: some View {
        PageScroll(horizontalPadding: inspector ? 16 : 32) {
            if inspector {
                HStack(spacing: 8) {
                    Text("Library")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(EmTheme.label)
                    Circle()
                        .fill(state.isReady ? Color.green : EmTheme.secondary)
                        .frame(width: 7, height: 7)
                    Spacer(minLength: 0)
                    sidebarRefreshButton
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 10) {
                        Text("Library")
                            .font(.system(size: 42, weight: .bold))
                            .foregroundStyle(EmTheme.label)
                        Circle()
                            .fill(state.isReady ? Color.green : EmTheme.secondary)
                            .frame(width: 9, height: 9)
                    }

                    HStack {
                        Spacer(minLength: 0)
                        Button {
                            Task { await refresh(bundleIds: apps.map(\.bundleId)) }
                        } label: {
                            Text("Refresh All")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(EmTheme.accent)
                        }
                        .buttonStyle(.plain)
                        .disabled(isRefreshing || apps.isEmpty)
                    }
                    .padding(.top, 72)
                }
            }

            if !status.isEmpty {
                HStack(spacing: 8) {
                    if isRefreshing { ProgressView().controlSize(.small) }
                    Text(status)
                        .font(.system(size: 13))
                        .foregroundStyle(EmTheme.secondary)
                }
            }

            if apps.isEmpty {
                EmptyState(
                    symbol: "square.grid.2x2",
                    title: "No tracked apps",
                    message: inspector
                        ? "Sideload an app and it will appear here."
                        : "Sideload an app and it will appear here. Refresh re-signs and reinstalls before the profile expires."
                )
            } else {
                VStack(spacing: inspector ? 10 : 14) {
                    ForEach(apps) { app in
                        libraryCard(app, compact: inspector)
                    }
                }
            }

            if !inspector {
                VStack(spacing: 4) {
                    Text("\(apps.count) apps tracked")
                        .font(.system(size: 16))
                        .foregroundStyle(EmTheme.secondary)
                    Button("Manage App IDs") {
                        NotificationCenter.default.post(name: .emloadShowSettings, object: nil)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 15))
                    .foregroundStyle(EmTheme.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
            }
        }
        .task(id: state.isReady) {
            if state.isReady { await reload() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .emloadLibraryReload)) { _ in
            Task { await reload() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .emloadLibraryRefreshAll)) { _ in
            if !isRefreshing && !apps.isEmpty {
                Task { await refresh(bundleIds: apps.map(\.bundleId)) }
            }
        }
        .alert(
            pendingAction?.title ?? "",
            isPresented: Binding(
                get: { pendingAction != nil },
                set: { if !$0 { pendingAction = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) { pendingAction = nil }
            Button(pendingAction?.buttonTitle ?? "Continue", role: .destructive) {
                if let action = pendingAction {
                    Task { await perform(action) }
                }
                pendingAction = nil
            }
        } message: {
            Text(pendingAction?.message ?? "")
        }
    }

    /// Glass refresh button in the Library sidebar. Re-signs and reinstalls
    /// every tracked app in one tap, without opening a menu first.
    private var sidebarRefreshButton: some View {
        Button {
            Task { await refresh(bundleIds: apps.map(\.bundleId)) }
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(EmTheme.label)
                .frame(width: 30, height: 26)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isRefreshing || apps.isEmpty)
        .background {
            Capsule().fill(Color.white.opacity(0.06))
        }
        .overlay {
            Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        }
        .glassEffect(.regular, in: Capsule())
        .help("Refresh All")
        .accessibilityLabel("Refresh All")
    }

    // MARK: - Cards

    @ViewBuilder
    private func appActions(_ app: LibraryApp) -> some View {
        Button("Refresh", systemImage: "arrow.triangle.2.circlepath") {
            Task { await refresh(bundleIds: [app.bundleId]) }
        }
        Button("Uninstall", systemImage: "trash", role: .destructive) {
            pendingAction = .uninstall(app)
        }
        Button("Stop tracking") { pendingAction = .forget(app) }
    }

    private func appMenu(_ app: LibraryApp) -> some View {
        Menu {
            appActions(app)
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(EmTheme.secondary)
                .frame(width: 22, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .disabled(isRefreshing)
    }

    private func libraryCard(_ app: LibraryApp, compact: Bool) -> some View {
        HStack(spacing: compact ? 10 : 16) {
            AppIconView(dataURI: app.icon, size: compact ? 40 : 60)
                .clipShape(RoundedRectangle(cornerRadius: compact ? 10 : 14, style: .continuous))

            VStack(alignment: .leading, spacing: compact ? 2 : 5) {
                Text(app.displayName)
                    .font(.system(size: compact ? 13 : 20, weight: .bold))
                    .foregroundStyle(EmTheme.label)
                    .lineLimit(1)
                Text(installedLine(app))
                    .font(.system(size: compact ? 11 : 15))
                    .foregroundStyle(EmTheme.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            VStack(alignment: .trailing, spacing: compact ? 2 : 6) {
                if !compact {
                    Text("Expires in")
                        .font(.system(size: 13))
                        .foregroundStyle(EmTheme.secondary)
                }
                expiryPill(app, compact: compact)
            }
        }
        .padding(compact ? 10 : 20)
        .background(EmTheme.elevated, in: RoundedRectangle(cornerRadius: compact ? 14 : 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: compact ? 14 : 22, style: .continuous)
                .strokeBorder(EmTheme.hairline, lineWidth: 1)
        }
    }

    /// The expiry pill doubles as the per-app refresh button. Its dropdown
    /// menu is the same one used by the card's ellipsis button.
    private func expiryPill(_ app: LibraryApp, compact: Bool) -> some View {
        Button {
            Task { await refresh(bundleIds: [app.bundleId]) }
        } label: {
            Text(pillTitle(app))
                .font(.system(size: compact ? 11 : 16, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, compact ? 10 : 18)
                .padding(.vertical, compact ? 5 : 8)
                .background(Capsule().fill(pillColor(app)))
        }
        .buttonStyle(.plain)
        .disabled(isRefreshing)
        .contextMenu { appActions(app) }
        .help("Re-sign and reinstall \(app.displayName)")
    }

    private func pillTitle(_ app: LibraryApp) -> String {
        guard !app.expired, let days = app.daysLeft, days > 0 else { return "EXPIRED" }
        return "\(max(1, Int(ceil(days)))) DAYS"
    }

    private func pillColor(_ app: LibraryApp) -> Color {
        guard !app.expired, let days = app.daysLeft, days > 0 else {
            return Color(red: 0.91, green: 0.32, blue: 0.32)
        }
        switch days {
        case 6...: return Color(red: 0.31, green: 0.75, blue: 0.37)
        case 4..<6: return Color(red: 0.90, green: 0.72, blue: 0.22)
        case 2..<4: return Color(red: 0.95, green: 0.55, blue: 0.22)
        default: return Color(red: 0.91, green: 0.32, blue: 0.32)
        }
    }

    private var setupNotice: String? {
        guard state.isReady else { return nil }
        let signedIn = state.account?.authenticated == true
        let hasDevice = !state.devices.isEmpty
        if !signedIn && !hasDevice {
            return "Personal-team signing and connected-device installation are not configured yet."
        }
        if !signedIn {
            return "Personal-team signing is not configured yet."
        }
        if !hasDevice {
            return "Connected-device installation is not configured yet."
        }
        return nil
    }

    private func installedLine(_ app: LibraryApp) -> String {
        guard let installedAt = app.installedAt else { return app.compactStatus }
        return "Installed \(Self.installedFormatter.string(from: installedAt))"
    }

    private static let installedFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, yyyy 'at' h:mm a"
        return formatter
    }()

    // MARK: - Actions

    private func reload() async {
        guard state.engine != nil, !isLoading else { return }
        isLoading = true
        toolbarModel.isLoading = true
        defer {
            isLoading = false
            toolbarModel.isLoading = false
        }
        do {
            apps = LibraryApp.list(from: try await state.call("library.list"))
            toolbarModel.appCount = apps.count
            if apps.isEmpty {
                status = ""
            }
        } catch {
            state.report(error)
        }
    }

    private func refresh(bundleIds: [String]) async {
        guard !bundleIds.isEmpty, !isRefreshing else { return }
        isRefreshing = true
        toolbarModel.isRefreshing = true
        activeRefreshBundleID = nil
        refreshProgress = nil
        status = "Refreshing \(bundleIds.count) app(s)…"
        state.setBusy(true, status)
        defer {
            isRefreshing = false
            toolbarModel.isRefreshing = false
            activeRefreshBundleID = nil
            refreshProgress = nil
            state.setBusy(false)
        }

        var params: [String: Any] = [
            "bundleIds": bundleIds,
            "keepSigned": state.settings.keepSigned,
        ]
        if !state.settings.signedDir.isEmpty {
            params["signedDir"] = state.settings.signedDir
        }

        var totalFailed = 0
        var totalRefreshed = 0
        var failures: [String] = []
        for (index, bundleId) in bundleIds.enumerated() {
            activeRefreshBundleID = bundleId
            refreshProgress = nil
            let appName = apps.first(where: { $0.bundleId == bundleId })?.displayName ?? bundleId
            status = "Refreshing \(appName) (\(index + 1) of \(bundleIds.count))…"
            var appParams = params
            appParams["bundleIds"] = [bundleId]

            do {
                let raw = try await state.call(
                    "library.refresh",
                    appParams,
                    onProgress: { update in
                        if let percent = update.percent {
                            refreshProgress = min(1, max(0, percent / 100))
                        }
                        if let step = update.step, !step.isEmpty {
                            status = "[\(update.phase)] \(step)"
                        }
                    }
                )
                let result = JSON.dict(raw) ?? [:]
                let rows = result["results"] as? [[String: Any]] ?? []
                let failed = JSON.int(result["failed"]) ?? 0
                totalFailed += failed
                totalRefreshed += rows.count - failed
                for row in rows {
                    let bundle = JSON.string(row["bundle_id"]) ?? "app"
                    if JSON.string(row["status"]) == "error" {
                        failures.append("\(bundle): \(JSON.string(row["error"]) ?? "failed")")
                    } else if JSON.string(row["status"]) == "not_tracked" {
                        failures.append("\(bundle): not tracked")
                    }
                }
            } catch {
                totalFailed += 1
                failures.append("\(bundleId): \(error.localizedDescription)")
            }
        }

        status = totalFailed == 0
            ? "Refreshed \(totalRefreshed) app(s)."
            : "Refreshed \(totalRefreshed) app(s); \(totalFailed) failed."
        state.statusMessage = status
        if !failures.isEmpty {
            state.alertMessage = failures.joined(separator: "\n")
        }

        await reload()
    }

    private func perform(_ action: PendingAction) async {
        switch action {
        case .uninstall(let app):
            do {
                _ = try await state.call("apps.uninstall", ["bundleId": app.bundleId])
                status = "Uninstalled \(app.bundleId)."
                state.statusMessage = status
                await reload()
            } catch {
                state.report(error)
            }

        case .forget(let app):
            do {
                _ = try await state.call("library.forget", ["bundleId": app.bundleId])
                status = "Stopped tracking \(app.bundleId)."
                await reload()
            } catch {
                state.report(error)
            }
        }
    }

    // MARK: - Confirmation

    private enum PendingAction: Identifiable {
        case uninstall(LibraryApp)
        case forget(LibraryApp)

        var id: String {
            switch self {
            case .uninstall(let app): return "uninstall-\(app.bundleId)"
            case .forget(let app): return "forget-\(app.bundleId)"
            }
        }

        var title: String {
            switch self {
            case .uninstall: return "Uninstall app?"
            case .forget: return "Stop tracking this app?"
            }
        }

        var buttonTitle: String {
            switch self {
            case .uninstall: return "Uninstall"
            case .forget: return "Forget"
            }
        }

        var message: String {
            switch self {
            case .uninstall(let app):
                return "Uninstall \(app.displayName) from the device? The app is removed; the sideload record is kept."
            case .forget(let app):
                return "Remove the sideload record for \(app.displayName)? This does not uninstall it or delete its signing certificate."
            }
        }
    }
}
