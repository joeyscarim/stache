import SwiftUI

/// A small spinner for the toolbar, where it stands in for a button while work runs.
/// Toolbar items size to their content, and a bare ProgressView comes out as a thin sliver
/// in its glass capsule, so it gets a button's square size.
struct ToolbarSpinner: View {
    var body: some View {
        ProgressView()
            .controlSize(.small)
            .frame(width: 28, height: 28)
    }
}
