import AppKit
import SwiftUI

/// Drives the OTA splash from update detection through download, install and
/// the automatic relaunch. The phase lives on `AppState` so it survives the
/// sheet being dismissed and recreated.
enum OTAUpdatePhase: Equatable {
    case idle
    case available(AppUpdate)
    case downloading(AppUpdate, Double)
    case installing(AppUpdate)
    case failed(AppUpdate, String)
    case saved(AppUpdate, URL)

    var update: AppUpdate? {
        switch self {
        case .idle: return nil
        case .available(let update),
             .downloading(let update, _),
             .installing(let update),
             .failed(let update, _),
             .saved(let update, _): return update
        }
    }

    var isBusy: Bool {
        switch self {
        case .downloading, .installing: return true
        case .idle, .available, .failed, .saved: return false
        }
    }
}

/// Full-pane splash that tells the user an update for their channel is being
/// downloaded and installed, then quits so the detached replacer can relaunch
/// EmLoad with the "What's New" sheet.
struct OTASplashView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                BrandMark(size: 82)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 3)

                Text("Software Update")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(EmTheme.label)

                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(EmTheme.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 30)

            Spacer(minLength: 24)

            statusPanel

            Spacer(minLength: 24)

            buttons
        }
        .padding(.horizontal, 32)
        .padding(.bottom, 24)
        .background(EmTheme.window)
        .frame(minWidth: 520, idealWidth: 560, minHeight: 500)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(state.otaPhase.isBusy)
    }

    private var subtitle: String {
        switch state.otaPhase {
        case .idle:
            return ""
        case .available:
            return "A newer \(state.selectedTier.displayName) build is available for EmLoad."
        case .downloading:
            return "Downloading the update. EmLoad will restart when it is ready."
        case .installing:
            return "Installing the update. EmLoad will quit and reopen automatically."
        case .failed:
            return "The update could not be installed."
        case .saved:
            return "The update could not replace this copy, so it was saved to Downloads."
        }
    }

    @ViewBuilder
    private var statusPanel: some View {
        switch state.otaPhase {
        case .idle:
            EmptyView()

        case .available(let update):
            GlassPanel {
                VStack(alignment: .leading, spacing: 10) {
                    detailRow("Channel", state.selectedTier.displayName)
                    detailRow("Installed", ReleaseVersion.current().description)
                    detailRow("Update", update.version.description)
                    detailRow("Download", update.assetName)
                    if !update.notes.isEmpty {
                        Divider().background(EmTheme.hairline)
                        Text(update.notes)
                            .font(.footnote)
                            .foregroundStyle(EmTheme.secondary)
                            .lineLimit(8)
                            .textSelection(.enabled)
                    }
                }
            }

        case .downloading(_, let fraction):
            VStack(spacing: 12) {
                HStack {
                    Label("Downloading update", systemImage: "arrow.down.circle")
                        .font(.headline)
                        .foregroundStyle(EmTheme.label)
                    Spacer()
                    Text("\(Int(fraction * 100))%")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(EmTheme.secondary)
                }
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .tint(EmTheme.accent)
                Text("Keep EmLoad open while the update downloads.")
                    .font(.footnote)
                    .foregroundStyle(EmTheme.tertiary)
            }
            .padding(16)
            .background(EmTheme.elevated, in: RoundedRectangle(cornerRadius: 14))

        case .installing:
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.large)
                Label("Installing and reopening…", systemImage: "gearshape.arrow.triangle.2.circlepath")
                    .font(.headline)
                    .foregroundStyle(EmTheme.label)
                Text("EmLoad will restart with the new version and show what's changed.")
                    .font(.footnote)
                    .foregroundStyle(EmTheme.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(24)
            .background(EmTheme.elevated, in: RoundedRectangle(cornerRadius: 14))

        case .failed(_, let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(EmTheme.elevated, in: RoundedRectangle(cornerRadius: 14))

        case .saved(_, let url):
            VStack(alignment: .leading, spacing: 8) {
                detailRow("Saved to", url.path)
                Text("Quit EmLoad and open the downloaded archive to update manually.")
                    .font(.footnote)
                    .foregroundStyle(EmTheme.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(EmTheme.elevated, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    @ViewBuilder
    private var buttons: some View {
        HStack(spacing: 10) {
            switch state.otaPhase {
            case .available(let update):
                Button("Later") { state.dismissOTAUpdate() }
                    .emSecondaryButton()
                Button("View Release") { NSWorkspace.shared.open(update.htmlURL) }
                    .emSecondaryButton()
                Spacer()
                Button("Update Now") { state.startOTAUpdate() }
                    .buttonStyle(.borderedProminent)
                    .tint(EmTheme.accent)

            case .failed(let update, _):
                Button("Close") { state.dismissOTAUpdate() }
                    .emSecondaryButton()
                Spacer()
                Button("Try Again") { state.retryOTAUpdate(update) }
                    .buttonStyle(.borderedProminent)
                    .tint(EmTheme.accent)

            case .saved(_, let url):
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                .emSecondaryButton()
                Spacer()
                Button("Done") { state.dismissOTAUpdate() }
                    .buttonStyle(.borderedProminent)
                    .tint(EmTheme.accent)

            case .downloading, .installing, .idle:
                Spacer()
                Text(state.otaPhase.isBusy
                     ? "Please keep EmLoad open…"
                     : "")
                    .font(.footnote)
                    .foregroundStyle(EmTheme.tertiary)
            }
        }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title + ":")
                .font(.caption.weight(.semibold))
                .foregroundStyle(EmTheme.secondary)
                .frame(width: 84, alignment: .leading)
            Text(value)
                .font(.caption)
                .foregroundStyle(EmTheme.label)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }
}
