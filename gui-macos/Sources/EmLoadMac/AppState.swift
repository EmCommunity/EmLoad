import AppKit
import Foundation
import SwiftUI
import EmLoadServerKit

/// Process-wide state: the engine client, the latest device inventory, the
/// persisted settings snapshot, and the shared activity log.
@MainActor
final class AppState: ObservableObject {
    @Published var engineVersion = "?"
    @Published var devices: [Device] = []
    @Published var settings = SettingsSnapshot()
    @Published var account: AccountStatus?
    @Published var statusMessage = "Starting the EmLoad engine…"
    @Published var isReady = false
    @Published var isBusy = false
    @Published var busyMessage = ""
    @Published var startupError: String?
    @Published var logs: [String] = []
    @Published var alertMessage: String?
    @Published var showLogin = false
    @Published var emstore: EmStoreStatus?
    @Published var availableUpdate: AppUpdate?
    /// Channel recorded by EmLoader; OTA updates are filtered to this tier.
    @Published var selectedTier: AppTier = .stable
    /// Drives the OTA splash (available → downloading → installing → relaunch).
    @Published var otaPhase: OTAUpdatePhase = .idle
    @Published var pendingIPAPath: String?
    @Published var settingsTab: SettingsTab = .general
    /// Canary channel access from the $3.99 monthly subscription.
    @Published var canaryEntitled = false
    @Published var canarySubscriptionBusy = false
    @Published var canarySubscriptionNote = ""
    /// A Canary install must verify its subscription before the app unlocks.
    @Published var canaryEntitlementChecked = false
    @Published var canaryPaywallActive = false

    private(set) var engine: RPCClient?
    private var started = false
    private var didAutoCheckForUpdate = false
    private var didAutoRefreshOnLaunch = false
    private let logLimit = 2_000

    var logText: String {
        logs.joined(separator: "\n")
    }

    init() {
        selectedTier = InstallReceipt.load().tier
    }

    // MARK: - Startup

    func initialize() async {
        guard !started else { return }
        started = true
        appendLog("Starting the EmLoad engine…")
        await refreshCanarySubscription()
        canaryEntitlementChecked = true

        // A Canary PKG can be downloaded straight from GitHub, so the app
        // itself is the paywall. Hold the engine and the UI until the
        // subscription is verified.
        if selectedTier == .canary && !canaryEntitled {
            canaryPaywallActive = true
            statusMessage = "Canary subscription required"
            appendLog("Canary requires the \(CanarySubscription.monthlyPrice) monthly subscription.")
            return
        }

        await startEngine()
    }

    /// Starts the engine and supporting services, either at launch or after
    /// a Canary subscription clears the paywall.
    private func startEngine() async {
        guard engine == nil else { return }
        do {
            let client = try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<RPCClient, Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        continuation.resume(returning: try RPCClient.start())
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }

            engine = client
            engineVersion = client.version
            wire(client)

            await reloadSettings()
            do {
                _ = try await call("watch.start")
            } catch {
                appendLog("Device watcher did not start: \(error.localizedDescription)")
            }
            await refreshDevices()
            await refreshAccount()
            do {
                try IPAImportServer.shared.start()
                appendLog("EmLoadServer is ready to receive paired iOS IPA imports.")
            } catch {
                appendLog("Could not start the paired iOS IPA import service: \(error.localizedDescription)")
            }

            isReady = true
            startupError = nil
            statusMessage = "Engine ready (emload \(engineVersion))"
            appendLog("Engine ready (emload \(engineVersion)).")
            // Let the UI come up first: renewing signatures can take a while.
            Task { await autoRefreshExpiredApps() }
        } catch {
            let message = error.localizedDescription
            startupError = message
            statusMessage = "Engine offline"
            appendLog("Startup failed: \(message)")
        }
    }

    /// Looks for a newer GitHub release, including pre-releases. The automatic
    /// check runs once per launch and stays quiet when nothing is newer.
    func checkForAppUpdate(interactive: Bool = false) async {
        guard interactive || !didAutoCheckForUpdate else { return }
        if !interactive {
            didAutoCheckForUpdate = true
            guard Bundle.main.bundleURL.pathExtension == "app" else { return }
            if ProcessInfo.processInfo.environment["EMLOAD_SKIP_UPDATES"] == "1" {
                return
            }
        }

        if selectedTier == .canary && !canaryEntitled {
            await refreshCanarySubscription()
        }
        if selectedTier == .canary && !canaryEntitled {
            let message = "Canary updates require the \(CanarySubscription.monthlyPrice) monthly subscription."
            appendLog(message)
            if interactive { alertMessage = message }
            return
        }

        let current = ReleaseVersion.current()
        do {
            if let update = try await AppUpdateChecker.latest(
                newerThan: current,
                tier: selectedTier
            ) {
                availableUpdate = update
                appendLog("Update available in \(selectedTier.displayName): \(update.title)")
                otaPhase = .available(update)
            } else if interactive {
                alertMessage = "EmLoad \(current.description) is up to date on the \(selectedTier.displayName) channel."
            }
        } catch {
            appendLog("Update check failed: \(error.localizedDescription)")
            if interactive {
                alertMessage = "Could not check for updates. \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Canary subscription

    func refreshCanarySubscription() async {
        do {
            let status = try await CanarySubscription.refresh()
            canaryEntitled = status.active
            canarySubscriptionNote = status.active
                ? (status.isDeviceGrant
                    ? "Canary access granted for this device."
                    : "Canary subscription is active.")
                : "Canary is a \(CanarySubscription.monthlyPrice) monthly subscription."
        } catch {
            canaryEntitled = false
            canarySubscriptionNote = "Couldn't verify the Canary subscription: \(error.localizedDescription)"
        }
    }

    /// Dismisses the paywall once a subscription is active and starts the
    /// engine that the locked launch skipped.
    func unlockCanaryPaywall() async {
        guard selectedTier == .canary, canaryEntitled, canaryPaywallActive else { return }
        canaryPaywallActive = false
        statusMessage = "Starting the EmLoad engine…"
        appendLog("Canary access verified. Starting the engine.")
        await startEngine()
    }

    func subscribeToCanary() async {
        guard !canarySubscriptionBusy else { return }
        canarySubscriptionBusy = true
        canarySubscriptionNote = "Waiting for the \(CanarySubscription.monthlyPrice) monthly checkout to finish."
        defer { canarySubscriptionBusy = false }
        do {
            let status = try await CanarySubscription.startCheckout(app: "emload")
            canaryEntitled = status.active
            canarySubscriptionNote = status.active
                ? "Canary subscription is active."
                : "Checkout ended before the subscription started."
        } catch {
            canarySubscriptionNote = error.localizedDescription
        }
    }

    func manageCanarySubscription() async {
        do {
            guard let url = try await CanarySubscription.portalURL() else {
                canarySubscriptionNote = "Subscribe before managing the Canary plan."
                return
            }
            NSWorkspace.shared.open(url)
        } catch {
            canarySubscriptionNote = error.localizedDescription
        }
    }

    // MARK: - OTA update splash

    func dismissOTAUpdate() {
        otaPhase = .idle
        availableUpdate = nil
    }

    func retryOTAUpdate(_ update: AppUpdate) {
        otaPhase = .available(update)
        startOTAUpdate()
    }

    /// Downloads and installs with no further clicks. The splash shows each
    /// phase; on success the app asks the detached replacer to relaunch it.
    func startOTAUpdate() {
        guard case .available(let update) = otaPhase else { return }
        otaPhase = .downloading(update, 0)

        let target = update
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let result = try await AppUpdateInstaller.apply(target) { fraction in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if case .downloading(let current, _) = self.otaPhase, current == target {
                            self.otaPhase = .downloading(current, fraction)
                        }
                    }
                }
                switch result {
                case .relaunching:
                    self.otaPhase = .installing(target)
                    // The relaunched app reads this and opens What's New for
                    // the version just installed.
                    EmLoadUpdateHandoff.markPending(target.version.description)
                    self.appendLog("Installing \(target.version.description); EmLoad will reopen.")
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    NSApp.terminate(nil)
                case .savedToDownloads(let url):
                    self.otaPhase = .saved(target, url)
                }
            } catch {
                self.otaPhase = .failed(target, error.localizedDescription)
                self.appendLog("Update failed: \(error.localizedDescription)")
            }
        }
    }

    func retryStartup() {
        engine?.stop()
        engine = nil
        started = false
        startupError = nil
        isReady = false
        didAutoRefreshOnLaunch = false
        statusMessage = "Starting the EmLoad engine…"
        Task { await initialize() }
    }

    func shutdown() {
        IPAImportServer.shared.stop()
        engine?.stop()
        engine = nil
        isReady = false
    }

    private func wire(_ client: RPCClient) {
        client.onEvent = { [weak self] payload in
            Task { @MainActor in self?.handleEvent(payload) }
        }
        client.onStderr = { [weak self] line in
            Task { @MainActor in self?.appendLog("engine: \(line)") }
        }
        client.onExit = { [weak self] message in
            Task { @MainActor in
                guard let self else { return }
                self.appendLog(message)
                self.statusMessage = message
                self.isReady = false
            }
        }
    }

    // MARK: - Calls

    /// Convenience wrapper that gives a useful error when the engine is offline.
    func call(
        _ method: String,
        _ params: [String: Any] = [:],
        onProgress: ((EngineProgress) -> Void)? = nil,
        onLog: ((String) -> Void)? = nil
    ) async throws -> Any {
        guard let engine else {
            throw EngineFailure(
                message: "The EmLoad engine is not running. Restart the app.",
                kind: "Offline"
            )
        }
        return try await engine.call(method, params, onProgress: onProgress, onLog: onLog)
    }

    func refreshDevices() async {
        guard engine != nil else { return }
        do {
            devices = Device.list(from: try await call("devices.list"))
            statusMessage = devices.isEmpty
                ? "No device connected"
                : "\(devices.count) device(s) connected"
        } catch {
            statusMessage = "Could not list devices: \(error.localizedDescription)"
        }
    }

    func reloadSettings() async {
        guard engine != nil else { return }
        do {
            let raw = try await call("settings.get")
            settings = SettingsSnapshot(dictionary: JSON.dict(raw) ?? [:])
        } catch {
            appendLog("Could not load settings: \(error.localizedDescription)")
        }
    }

    func saveSettings(_ patch: [String: Any]) async {
        guard engine != nil else { return }
        do {
            let raw = try await call("settings.set", patch)
            settings = SettingsSnapshot(dictionary: JSON.dict(raw) ?? [:])
            statusMessage = "Settings saved"
        } catch {
            statusMessage = "Could not save settings: \(error.localizedDescription)"
        }
    }

    func refreshAccount() async {
        guard engine != nil else { return }
        do {
            let raw = try await call("account.status")
            var status = AccountStatus(dictionary: JSON.dict(raw) ?? [:])

            // A saved session exists but none is active: resume it.
            if !status.authenticated && status.accountCount > 0 {
                _ = try? await call("account.resume")
                let retried = try await call("account.status")
                status = AccountStatus(dictionary: JSON.dict(retried) ?? [:])
            }
            account = status
        } catch {
            appendLog("Account status unavailable: \(error.localizedDescription)")
        }
    }

    /// Re-signs and reinstalls apps whose signature has run out, the way
    /// Sideloadly renews profiles when it opens. Runs once per launch and stays
    /// quiet when nothing is due.
    func autoRefreshExpiredApps() async {
        guard !didAutoRefreshOnLaunch else { return }
        didAutoRefreshOnLaunch = true
        guard settings.autoRefresh else {
            appendLog("Auto-refresh is off in Settings → General.")
            return
        }
        guard engine != nil else { return }
        guard account?.authenticated == true else {
            appendLog("Auto-refresh skipped: no Apple ID is signed in.")
            return
        }

        let due: [LibraryApp]
        do {
            // registry.records() annotates each app with days_left, rounded to
            // two decimals; "0 days" means expired or about to expire.
            let apps = LibraryApp.list(from: try await call("library.list"))
            due = apps.filter { $0.expired || ($0.daysLeft ?? 1) <= 0 }
        } catch {
            appendLog("Auto-refresh could not list apps: \(error.localizedDescription)")
            return
        }
        guard !due.isEmpty else { return }

        let connected = Set(devices.map(\.udid))
        var refreshed = 0
        var failed = 0

        for app in due {
            if let udid = app.udid, !connected.isEmpty, !connected.contains(udid) {
                appendLog("Auto-refresh skipped \(app.displayName): device not connected.")
                continue
            }

            var params: [String: Any] = [
                "bundleIds": [app.bundleId],
                "keepSigned": settings.keepSigned,
            ]
            if !settings.signedDir.isEmpty {
                params["signedDir"] = settings.signedDir
            }

            appendLog("Auto-refreshing \(app.displayName) (0 days left)…")
            var lastStep = ""
            do {
                let raw = try await call(
                    "library.refresh",
                    params,
                    onProgress: { update in
                        guard let step = update.step, !step.isEmpty else { return }
                        Task { @MainActor in
                            guard step != lastStep else { return }
                            lastStep = step
                            self.appendLog("Auto-refresh \(app.displayName): \(step)")
                        }
                    },
                    onLog: { message in
                        Task { @MainActor in
                            self.appendLog("Auto-refresh \(app.displayName): \(message)")
                        }
                    }
                )
                let rows = (JSON.dict(raw) ?? [:])["results"] as? [[String: Any]] ?? []
                if rows.isEmpty {
                    failed += 1
                    appendLog("Auto-refresh \(app.displayName): no result from the engine.")
                }
                for row in rows {
                    let status = JSON.string(row["status"]) ?? ""
                    if status == "ok" {
                        refreshed += 1
                    } else {
                        failed += 1
                        let detail = JSON.string(row["error"]) ?? status
                        appendLog("Auto-refresh \(app.displayName): \(detail)")
                    }
                }
            } catch {
                failed += 1
                appendLog("Auto-refresh \(app.displayName) failed: \(error.localizedDescription)")
            }
        }

        statusMessage = failed == 0
            ? "Auto-refreshed \(refreshed) expired app(s)"
            : "Auto-refresh: \(refreshed) renewed, \(failed) failed"
        appendLog(statusMessage)
        NotificationCenter.default.post(name: .emloadLibraryReload, object: nil)
    }

    func refreshEmStore() async {
        guard engine != nil else { return }
        do {
            let raw = try await call("emstore.status")
            emstore = EmStoreStatus(dictionary: JSON.dict(raw) ?? [:])
        } catch {
            appendLog("EmSideStore status unavailable: \(error.localizedDescription)")
        }
    }

    // MARK: - Events

    private func handleEvent(_ payload: [String: Any]) {
        guard let name = payload["event"] as? String else { return }

        switch name {
        case "devices":
            devices = Device.list(from: payload["data"] ?? [])
            statusMessage = devices.isEmpty
                ? "No device connected"
                : "\(devices.count) device(s) connected"

        case "provision.result":
            let result = JSON.dict(payload["result"]) ?? [:]
            let status = JSON.string(result["status"]) ?? ""
            let udid = JSON.string(payload["udid"]) ?? ""
            if status == "reprovisioned" {
                appendLog("Provisioned \(udid) with a fresh certificate and profile.")
                statusMessage = "Provisioned a new device"
            }

        case "watch.error":
            let message = JSON.string(payload["message"]) ?? "unknown error"
            appendLog("Device watch: \(message)")
            statusMessage = "Device watch stopped (the device list still refreshes)"

        case "log":
            if let message = JSON.string(payload["message"]), !message.isEmpty {
                appendLog(message)
            }

        case "emstore.result":
            let result = JSON.dict(payload["result"]) ?? [:]
            let udid = JSON.string(payload["udid"]) ?? ""
            let status = JSON.string(result["status"]) ?? "unknown"
            let error = JSON.string(result["error"])
            if let error {
                appendLog("EmSideStore on \(udid) failed: \(error)")
            } else {
                appendLog("EmSideStore on \(udid): \(status)")
            }
            Task { await refreshEmStore() }

        default:
            break
        }
    }

    // MARK: - Logging / status

    func appendLog(_ message: String) {
        let stamp = Self.timeFormatter.string(from: Date())
        logs.append("\(stamp)  \(message)")
        if logs.count > logLimit {
            logs.removeFirst(logs.count - logLimit)
        }
    }

    func setBusy(_ busy: Bool, _ message: String? = nil) {
        isBusy = busy
        if let message { busyMessage = message }
        if !busy { busyMessage = "" }
    }

    func report(_ error: Error) {
        alertMessage = error.localizedDescription
        appendLog("error: \(error.localizedDescription)")
        statusMessage = "Something went wrong"
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}
