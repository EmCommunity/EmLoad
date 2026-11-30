import AppKit
import SwiftUI

/// Stand-alone preferences window opened from EmLoad → Settings… in the menu
/// bar. It uses the same window chrome, solid content surface and sidebar
/// material as the main window so the rounded corners match, with a solid
/// fallback when Reduce Transparency is enabled. Window chrome is applied by
/// `SettingsWindowConfigurator` in Glass.swift.
struct SettingsWindow: View {
    var body: some View {
        SettingsView()
            .preferredColorScheme(.dark)
            .frame(minWidth: 860, minHeight: 620)
    }
}
