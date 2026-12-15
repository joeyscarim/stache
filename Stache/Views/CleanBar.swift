import StacheKit
import SwiftUI

/// The bar under the list: what's selected, the last result, and the clean button.
struct CleanBar: View {
    let model: CleanerModel
    let removalMode: RemovalMode
    let clean: () -> Void
    @Environment(AppModel.self) private var appModel
    @State private var showsFailures = false
    @State private var confirmsEmptyTrash = false

    var body: some View {
        HStack(spacing: 12) {
            if model.isCleaning {
                ProgressView().controlSize(.small)
                Text("Cleaning…")
                    .foregroundStyle(.secondary)
            } else if let result = model.lastResult, model.selection.isEmpty {
                resultText(result)
            } else {
                selectionText
            }

            Spacer()

            Menu {
                Button("Select All") { model.selectAll() }
                Button("Select Untouched for 3+ Months") { model.selectUntouched(months: 3) }
                    .disabled(model.untouched(months: 3).isEmpty)
                Button("Select Untouched for a Year+") { model.selectUntouched(months: 12) }
                    .disabled(model.untouched(months: 12).isEmpty)
                Divider()
                Button("Select None") { model.selectNone() }
            } label: {
                Text("Select")
            }
            .fixedSize()
            .disabled(model.items.isEmpty || model.isCleaning)

            Button(action: clean) {
                Text(model.cleanButtonTitle(mode: removalMode))
                    .frame(minWidth: 100)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(model.selectedItems.isEmpty || model.isCleaning || model.isScanning)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var selectionText: some View {
        let count = model.selectedItems.count
        let usage = model.selectedUsage
        return VStack(alignment: .leading, spacing: 1) {
            Text(count == 0 ? "Nothing selected" : "\(count) selected · \(usage.allocated.bytesText)")
                .monospacedDigit()
            if count > 0, usage.isMostlyShared {
                Text("Frees about \(usage.reclaimable.bytesText); the rest is shared with clones")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func resultText(_ result: CleanResult) -> some View {
        HStack(spacing: 8) {
            Image(systemName: result.failures.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(result.failures.isEmpty ? .green : .orange)
            VStack(alignment: .leading, spacing: 1) {
                Text(summary(result))
                if result.bytesInTrash > 0 {
                    Text("Empty the Trash to free the space.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let space = appModel.diskSpace {
                    Text("\(space.available.bytesText) now available")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            // Only when Stache can read the Trash (it needs Full Disk Access for that).
            if result.bytesInTrash > 0, let trash = appModel.trashUsage, trash.fileCount > 0 {
                Button("Empty Trash…") { confirmsEmptyTrash = true }
                    .disabled(appModel.isEmptyingTrash)
                    .alert("Empty the Trash?", isPresented: $confirmsEmptyTrash) {
                        Button("Empty Trash", role: .destructive) {
                            Task {
                                _ = await appModel.emptyTrash()
                                model.lastResult = nil
                            }
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("This permanently deletes everything in the Trash\(appModel.trashUsage.map { " (\($0.allocated.bytesText))" } ?? ""), not just what Stache moved there.")
                    }
            }
            if !result.failures.isEmpty {
                Button(result.failures.count == 1 ? "1 failed" : "\(result.failures.count) failed") {
                    showsFailures = true
                }
                .buttonStyle(.link)
                .popover(isPresented: $showsFailures) {
                    FailureList(failures: result.failures)
                }
            }
        }
    }

    private func summary(_ result: CleanResult) -> String {
        let bytes = result.bytes.bytesText
        if result.removed.isEmpty { return "Nothing was removed" }
        if result.bytesInTrash == result.bytes { return "Moved \(bytes) to the Trash" }
        if result.bytesInTrash > 0 { return "Removed \(bytes)" }
        return "Freed \(bytes)"
    }
}

private struct FailureList: View {
    let failures: [CleanResult.Failure]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(failures) { failure in
                VStack(alignment: .leading, spacing: 2) {
                    Text(failure.item.title).font(.headline)
                    Text(failure.message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
        .padding()
        .frame(width: 360, alignment: .leading)
    }
}
