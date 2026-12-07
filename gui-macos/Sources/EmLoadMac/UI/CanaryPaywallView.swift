import AppKit
import SwiftUI

/// Launch gate for Canary installs. The Canary PKG is a public GitHub asset,
/// so the app itself has to enforce the subscription: the engine stays stopped
/// and the UI is covered until entitlement is verified.
struct CanaryPaywallView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                BrandMark(size: 88)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 3)

                Text("EmLoad Canary")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(EmTheme.label)

                Text("Canary is a preview channel for subscribers. Verify your subscription to continue.")
                    .font(.subheadline)
                    .foregroundStyle(EmTheme.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 34)

            Spacer(minLength: 22)

            GlassPanel {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Canary subscription", systemImage: "flame.fill")
                            .font(.headline)
                            .foregroundStyle(EmTheme.label)
                        Spacer()
                        Text("\(CanarySubscription.monthlyPrice) / month")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(EmTheme.accent)
                    }
                    Divider().background(EmTheme.hairline)
                    detailRow("Channel", state.selectedTier.displayName)
                    detailRow("Installed", ReleaseVersion.current().description)
                    if !state.canarySubscriptionNote.isEmpty {
                        Divider().background(EmTheme.hairline)
                        Text(state.canarySubscriptionNote)
                            .font(.footnote)
                            .foregroundStyle(EmTheme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    if state.canarySubscriptionBusy {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            }

            Spacer(minLength: 22)

            HStack(spacing: 10) {
                Button("Refresh") {
                    Task { await refresh() }
                }
                .emSecondaryButton()
                .disabled(state.canarySubscriptionBusy)

                if CanarySubscription.storedCustomerId() != nil {
                    Button("Manage") {
                        Task { await state.manageCanarySubscription() }
                    }
                    .emSecondaryButton()
                }

                Spacer()

                Button("Subscribe — \(CanarySubscription.monthlyPrice)/month") {
                    Task { await subscribe() }
                }
                .buttonStyle(.borderedProminent)
                .tint(EmTheme.accent)
                .disabled(state.canarySubscriptionBusy)
            }
        }
        .padding(.horizontal, 32)
        .padding(.bottom, 26)
        .background(EmTheme.window)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(.dark)
    }

    private func refresh() async {
        await state.refreshCanarySubscription()
        await state.unlockCanaryPaywall()
    }

    private func subscribe() async {
        await state.subscribeToCanary()
        await state.unlockCanaryPaywall()
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title + ":")
                .font(.caption.weight(.semibold))
                .foregroundStyle(EmTheme.secondary)
                .frame(width: 78, alignment: .leading)
            Text(value)
                .font(.caption)
                .foregroundStyle(EmTheme.label)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }
}
