import DiskhoundSync
import SwiftUI

struct CleanupConfirmSheet: View {
    let pending: PendingCleanupConfirmation
    let onConfirm: () -> Void
    let onCancel: () -> Void

    private var requiresBiometric: Bool {
        BiometricAuthPolicy.requiresBiometricAuth(for: pending.recipe)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Target Host") {
                    LabeledContent("Device", value: pending.hostName)
                }

                Section("Cleanup Playbook") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(pending.recipe.name)
                                .font(.headline)
                            Spacer()
                            riskBadge
                        }
                        if !pending.recipe.description.isEmpty {
                            Text(pending.recipe.description)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)

                    if let est = pending.recipe.estimatedReclaimableBytes, est > 0 {
                        LabeledContent("Estimated Savings", value: HostFormatting.formatBytes(est))
                    }

                    if pending.recipe.isCustom {
                        Label("Custom host recipe (requires Face ID / Touch ID)", systemImage: "faceid")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    } else if requiresBiometric {
                        Label("Face ID / Touch ID required for this risk level", systemImage: "faceid")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle("Confirm Cleanup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(requiresBiometric ? "Authenticate & Run" : "Run Cleanup", action: onConfirm)
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var riskBadge: some View {
        let label = pending.recipe.isCustom ? "Custom" : pending.recipe.risk.rawValue.capitalized
        let color: Color = switch pending.recipe.risk {
        case .safe: pending.recipe.isCustom ? .orange : .green
        case .moderate: .orange
        case .caution: .red
        }
        return Text(label)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }
}
