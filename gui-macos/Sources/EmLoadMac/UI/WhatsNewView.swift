import SwiftUI

/// Handoff from the OTA updater to the next launch. The updater writes the
/// installed version just before it terminates; the relaunched app consumes it
/// and opens the "What's New" sheet for that version.
enum EmLoadUpdateHandoff {
    private static let pendingKey = "emload.update.pendingWhatsNew"

    static var pendingVersion: String? {
        UserDefaults.standard.string(forKey: pendingKey)
    }

    static func markPending(_ version: String) {
        UserDefaults.standard.set(version, forKey: pendingKey)
    }

    @discardableResult
    static func consumePending() -> String? {
        let version = pendingVersion
        UserDefaults.standard.removeObject(forKey: pendingKey)
        return version
    }
}

/// Apple-style "What's New" sheet shown once after updating to a new release.
enum EmLoadWhatsNew {
    /// Hardcoded marker for the upcoming release. The bundle version is left
    /// untouched until v27.3 ships, so this is deliberately independent of it.
    static let identifier = "27.3-beta1"
    static let versionLabel = "EmLoad v27.3 Beta 1"

    private static let lastSeenIdentifierKey = "emload.whatsNew.lastSeenIdentifier"

    static var shouldShow: Bool {
        EmLoadUpdateHandoff.pendingVersion != nil
            || UserDefaults.standard.string(forKey: lastSeenIdentifierKey) != identifier
    }

    static func markSeen() {
        UserDefaults.standard.set(identifier, forKey: lastSeenIdentifierKey)
    }
}

struct WhatsNewView: View {
    /// Set after an OTA update so the sheet names the version just installed.
    var versionLabel: String? = nil
    var onContinue: () -> Void

    private let highlights: [Highlight] = [
        Highlight(
            icon: "sparkles",
            title: "A refreshed EmLoad",
            detail: "A cleaner window with quicker access to the tools you use most."
        ),
        Highlight(
            icon: "iphone.and.arrow.forward",
            title: "Smoother pairing",
            detail: "Pair with EmLoad iOS and keep your device connected with fewer interruptions."
        ),
        Highlight(
            icon: "bolt.fill",
            title: "Faster under the hood",
            detail: "Quicker source updates and general stability improvements."
        ),
    ]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 18) {
                    BrandMark(size: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                        .padding(.top, 28)

                    VStack(spacing: 6) {
                        Text("What's New")
                            .font(.largeTitle.weight(.bold))
                            .foregroundStyle(EmTheme.label)
                        Text(versionLabel ?? EmLoadWhatsNew.versionLabel)
                            .font(.subheadline)
                            .foregroundStyle(EmTheme.secondary)
                    }

                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(highlights) { highlight in
                            HStack(alignment: .top, spacing: 14) {
                                Image(systemName: highlight.icon)
                                    .font(.title3)
                                    .foregroundStyle(EmTheme.accent)
                                    .frame(width: 32)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(highlight.title)
                                        .font(.headline)
                                        .foregroundStyle(EmTheme.label)
                                    Text(highlight.detail)
                                        .font(.subheadline)
                                        .foregroundStyle(EmTheme.secondary)
                                }
                            }
                        }
                    }
                    .padding(18)
                    .background(EmTheme.elevated, in: RoundedRectangle(cornerRadius: 18))
                }
                .padding(.horizontal, 28)
            }

            Divider()
                .background(EmTheme.hairline)

            HStack {
                Spacer()
                Button {
                    EmLoadWhatsNew.markSeen()
                    onContinue()
                } label: {
                    Text("Continue")
                        .frame(minWidth: 140)
                }
                .buttonStyle(.borderedProminent)
                .tint(EmTheme.accent)
            }
            .padding(20)
        }
        .background(EmTheme.window)
        .frame(minWidth: 520, idealWidth: 560, minHeight: 560)
    }
}

private struct Highlight: Identifiable {
    let id = UUID()
    let icon: String
    let title: String
    let detail: String
}
