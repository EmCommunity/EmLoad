import SwiftUI

private struct SourceEntry: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let url: URL
}

private struct SourceApp: Identifiable {
    let id: String
    let name: String
    let bundleID: String
    let developer: String?
    let subtitle: String?
    let iconURL: URL?
    let downloadURL: URL?
    let version: String?
}

private enum EmLoadSources {
    static let storageKey = AppSources.customSourcesKey

    static let builtIn = [
        SourceEntry(
            id: "emload",
            name: "EmLoad",
            url: URL(string: "https://raw.githubusercontent.com/EmTechFlagship/EmLoad/main/EmLoadiOS/source.json")!
        ),
        SourceEntry(
            id: "altstore",
            name: "MikeBuildsApps",
            url: URL(string: "https://mikevillarroel.github.io/mikebuilds-source/source.json")!
        ),
        SourceEntry(
            id: "utm",
            name: "UTM",
            url: URL(string: "https://alt.getutm.app/")!
        ),
        SourceEntry(
            id: "sidestore-community",
            name: "SideStore Community",
            url: URL(string: "https://community-apps.sidestore.io/sidecommunity.json")!
        ),
    ]

    static func load() -> [SourceEntry] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let sources = try? JSONDecoder().decode([SourceEntry].self, from: data) else { return [] }
        return sources
    }

    static func save(_ sources: [SourceEntry]) {
        guard let data = try? JSONEncoder().encode(sources) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}

struct SourcesView: View {
    /// Receives a downloaded IPA path; RootView sends it to the Sideload tab.
    var onSideload: (String) -> Void = { _ in }

    @State private var customSources = EmLoadSources.load()
    @State private var removedBuiltInIDs = AppSources.removedBuiltInIDs()
    @State private var iconURLs: [String: URL] = [:]
    @State private var appCounts: [String: Int] = [:]
    @State private var checkedAt: [String: Date] = [:]
    @State private var address = ""
    @State private var message = "Add an AltStore or SideStore source URL to make its apps available in Store."
    @State private var hasError = false
    @State private var isAdding = false

    @State private var selectedSource: SourceEntry?
    @State private var sourceApps: [SourceApp] = []
    @State private var loadingApps = false
    @State private var downloadingID: String?

    private var availableBuiltInSources: [SourceEntry] {
        EmLoadSources.builtIn.filter { !removedBuiltInIDs.contains($0.id) }
    }

    private var allSources: [SourceEntry] {
        availableBuiltInSources + customSources
    }

    var body: some View {
        PageScroll(horizontalPadding: 32) {
            PageHeader(
                title: "Sources",
                subtitle: "AltStore and SideStore sources that provide apps for Store."
            ) {
                if !removedBuiltInIDs.isEmpty {
                    Button {
                        restoreBuiltInSources()
                    } label: {
                        Label("Restore Built-ins", systemImage: "arrow.counterclockwise")
                    }
                    .emSecondaryButton()
                    .disabled(isAdding)
                    .help("Add back the sources that came with EmLoad")
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    TextField("https://example.com/source.json", text: $address)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .onSubmit { addSource() }
                    Button {
                        addSource()
                    } label: {
                        Label(isAdding ? "Adding…" : "Add Source", systemImage: "plus")
                    }
                    .emPrimaryButton()
                    .disabled(isAdding || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(hasError ? Color.red : EmTheme.secondary)
            }

            VStack(spacing: 10) {
                ForEach(availableBuiltInSources) { source in
                    sourceCard(source, removable: true)
                }
                ForEach(customSources) { source in
                    sourceCard(source, removable: true)
                }
            }
        }
        .task { await loadIcons() }
        .sheet(item: $selectedSource) { source in
            SourceAppsSheet(
                source: source,
                apps: sourceApps,
                isLoading: loadingApps,
                downloadingID: downloadingID
            ) { app in
                Task { await sideload(app) }
            }
            .frame(minWidth: 580, minHeight: 500)
            .onDisappear {
                sourceApps = []
            }
        }
    }

    private func sourceCard(_ source: SourceEntry, removable: Bool) -> some View {
        HStack(spacing: 16) {
            Button {
                openApps(for: source)
            } label: {
                HStack(spacing: 18) {
                    SourceIconView(url: iconURLs[source.id], size: 60)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(source.name)
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(EmTheme.label)
                            .lineLimit(1)
                        Text("Last Updated: \(lastUpdatedText(for: source))")
                            .font(.system(size: 16))
                            .foregroundStyle(EmTheme.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .buttonStyle(.plain)
            .help("Show apps from \(source.name)")

            Spacer(minLength: 8)

            if let count = appCounts[source.id] {
                Text("\(count)")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.white.opacity(0.18)))
                    .accessibilityLabel("\(count) apps")
            }

            if removable {
                Button(role: .destructive) {
                    removeSource(source)
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(EmTheme.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Remove \(source.name)")
            }
        }
        .padding(20)
        .background(EmTheme.elevated, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(EmTheme.hairline, lineWidth: 1)
        }
    }

    @MainActor
    private func removeSource(_ source: SourceEntry) {
        if EmLoadSources.builtIn.contains(where: { $0.id == source.id }) {
            removedBuiltInIDs.insert(source.id)
            AppSources.saveRemovedBuiltInIDs(removedBuiltInIDs)
        } else {
            customSources.removeAll { $0.id == source.id }
            EmLoadSources.save(customSources)
        }
        iconURLs[source.id] = nil
        appCounts[source.id] = nil
        checkedAt[source.id] = nil
        message = "Removed \(source.name)."
        hasError = false
    }

    @MainActor
    private func restoreBuiltInSources() {
        removedBuiltInIDs.removeAll()
        AppSources.saveRemovedBuiltInIDs(removedBuiltInIDs)
        message = "Restored the built-in sources."
        hasError = false
        Task { await loadIcons() }
    }

    private func lastUpdatedText(for source: SourceEntry) -> String {
        guard let date = checkedAt[source.id] else { return "Not checked yet" }
        return Self.shortDateFormatter.string(from: date)
    }

    private static let shortDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .none
        return formatter
    }()

    // MARK: - Apps popup

    @MainActor
    private func openApps(for source: SourceEntry) {
        selectedSource = source
        sourceApps = []
        Task { await loadApps(for: source) }
    }

    @MainActor
    private func loadApps(for source: SourceEntry) async {
        loadingApps = true
        defer { loadingApps = false }
        do {
            let root = try await fetchJSON(source.url)
            let rows = root["apps"] as? [[String: Any]] ?? []
            sourceApps = rows.compactMap { row in
                let bundleID = (row["bundleIdentifier"] as? String) ?? (row["appID"] as? String)
                guard let bundleID, let name = row["name"] as? String else { return nil }

                // AltStore/SideStore manifests keep downloads in `versions[]`;
                // only older or simpler sources use a top-level `downloadURL`.
                let versions = row["versions"] as? [[String: Any]] ?? []
                let versionData = versions.first { $0["downloadURL"] is String } ?? [:]
                let link = (versionData["downloadURL"] as? String) ?? (row["downloadURL"] as? String)
                guard let link,
                      let downloadURL = URL(string: link),
                      downloadURL.scheme?.lowercased() == "https" else { return nil }

                let icon = (row["iconURL"] as? String).flatMap(URL.init(string:))
                    .flatMap { $0.scheme?.lowercased() == "https" ? $0 : nil }
                let version = (versionData["version"] as? String)
                    ?? (row["version"] as? String)
                    ?? (row["absoluteVersion"] as? String)
                return SourceApp(
                    id: bundleID,
                    name: name,
                    bundleID: bundleID,
                    developer: row["developerName"] as? String,
                    subtitle: row["subtitle"] as? String,
                    iconURL: icon,
                    downloadURL: downloadURL,
                    version: version
                )
            }
        } catch {
            message = "Could not load apps from \(source.name): \(error.localizedDescription)"
            hasError = true
        }
    }

    @MainActor
    private func sideload(_ app: SourceApp) async {
        guard let url = app.downloadURL, downloadingID == nil else { return }
        downloadingID = app.id
        defer { downloadingID = nil }
        do {
            let (tempURL, _) = try await URLSession.shared.download(from: url)
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("EmLoad-\(app.bundleID)-\(UUID().uuidString).ipa")
            try FileManager.default.moveItem(at: tempURL, to: destination)
            selectedSource = nil
            onSideload(destination.path)
        } catch {
            message = "Could not download \(app.name): \(error.localizedDescription)"
            hasError = true
        }
    }

    // MARK: - Source metadata

    @MainActor
    private func loadIcons() async {
        var resolved: [String: URL] = [:]
        var counts: [String: Int] = [:]
        var dates: [String: Date] = [:]
        for source in allSources {
            if let manifest = try? await fetchManifest(source.url) {
                if let icon = manifest.icon { resolved[source.id] = icon }
                counts[source.id] = manifest.appCount
                dates[source.id] = Date()
            }
        }
        iconURLs = resolved
        appCounts = counts
        checkedAt = dates
    }

    @MainActor
    private func addSource() {
        guard !isAdding else { return }
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme?.lowercased() == "https", url.host != nil else {
            message = "Enter a valid https:// source URL."
            hasError = true
            return
        }
        guard !allSources.contains(where: { $0.url.absoluteString.caseInsensitiveCompare(url.absoluteString) == .orderedSame }) else {
            message = "That source is already added."
            hasError = true
            return
        }
        Task { await addSource(at: url) }
    }

    @MainActor
    private func addSource(at url: URL) async {
        // Re-adding a removed built-in restores it under its canonical name/id.
        if let builtIn = EmLoadSources.builtIn.first(where: {
            $0.url.absoluteString.caseInsensitiveCompare(url.absoluteString) == .orderedSame
        }), removedBuiltInIDs.contains(builtIn.id) {
            removedBuiltInIDs.remove(builtIn.id)
            AppSources.saveRemovedBuiltInIDs(removedBuiltInIDs)
            message = "Restored \(builtIn.name)."
            hasError = false
            Task { await loadIcons() }
            return
        }
        isAdding = true
        message = "Checking source…"
        hasError = false
        defer { isAdding = false }
        do {
            let manifest = try await fetchManifest(url)
            let source = SourceEntry(id: "custom:\(url.absoluteString)", name: manifest.name, url: url)
            customSources.append(source)
            EmLoadSources.save(customSources)
            if let icon = manifest.icon { iconURLs[source.id] = icon }
            appCounts[source.id] = manifest.appCount
            checkedAt[source.id] = Date()
            address = ""
            message = "Added \(manifest.name). Its apps will appear here."
        } catch {
            message = error.localizedDescription
            hasError = true
        }
    }

    @MainActor
    private func fetchManifest(_ url: URL) async throws -> (name: String, icon: URL?, appCount: Int) {
        let root = try await fetchJSON(url)
        let apps = root["apps"] as? [[String: Any]]
        guard let name = root["name"] as? String, apps != nil else {
            throw SourceError.invalid
        }
        let icon = (root["iconURL"] as? String).flatMap(URL.init(string:))
            .flatMap { $0.scheme?.lowercased() == "https" ? $0 : nil }
        return (name, icon, apps?.count ?? 0)
    }

    private func fetchJSON(_ url: URL) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SourceError.invalid
        }
        return root
    }

    private enum SourceError: LocalizedError {
        case invalid
        var errorDescription: String? { "That URL is not a valid AltStore or SideStore source." }
    }
}

/// Popup (sheet) listing the apps provided by one source.
private struct SourceAppsSheet: View {
    let source: SourceEntry
    let apps: [SourceApp]
    let isLoading: Bool
    let downloadingID: String?
    let sideload: (SourceApp) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(source.name)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(EmTheme.label)
                    Text("\(apps.count) apps available")
                        .font(.system(size: 12))
                        .foregroundStyle(EmTheme.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .emSecondaryButton()
            }
            .padding(20)

            Divider()

            if isLoading {
                ProgressView("Loading apps…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if apps.isEmpty {
                Text("No apps are available in this source.")
                    .foregroundStyle(EmTheme.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(apps) { app in
                    HStack(spacing: 12) {
                        SourceIconView(url: app.iconURL)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(app.name)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(EmTheme.label)
                            Text(app.developer ?? app.subtitle ?? app.bundleID)
                                .font(.system(size: 11))
                                .foregroundStyle(EmTheme.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        if let version = app.version {
                            Text(version)
                                .font(.system(size: 11))
                                .foregroundStyle(EmTheme.tertiary)
                        }
                        Button {
                            sideload(app)
                        } label: {
                            if downloadingID == app.id {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("Sideload")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(EmTheme.accent)
                        .disabled(downloadingID != nil)
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.inset)
            }
        }
        .background(EmTheme.window)
    }
}

/// Source/app icon from a manifest `iconURL`, with a visible list glyph fallback.
private struct SourceIconView: View {
    let url: URL?
    var size: CGFloat = 44

    private var radius: CGFloat { size * 0.27 }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(EmTheme.elevated)
            if let url {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                            .frame(width: size, height: size)
                    default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(EmTheme.hairline, lineWidth: 1)
        }
    }

    private var placeholder: some View {
        Image(systemName: "list.bullet")
            .font(.system(size: 20, weight: .semibold))
            .foregroundColor(.white.opacity(0.85))
    }
}
