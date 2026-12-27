import DiskhoundSync
import SwiftUI
import UIKit

struct PairingAndSettingsView: View {
    let model: VaultAppModel

    @State private var useCustomRelay = false
    @State private var customRelayInput = ""
    @State private var joinURIInput = ""
    @State private var showingScanner = false
    @State private var copiedNotice = false

    private var selectedRelayURL: String {
        if useCustomRelay {
            let trimmed = customRelayInput.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? DiskhoundSharedConstants.officialRelayURL : trimmed
        }
        return DiskhoundSharedConstants.officialRelayURL
    }

    var body: some View {
        NavigationStack {
            Form {
                if let error = model.errorBanner {
                    Section {
                        ErrorBannerView(message: error) {
                            model.errorBanner = nil
                        }
                    }
                }

                if model.isPaired {
                    pairedVaultSections
                } else {
                    unpairedSetupSections
                }
            }
            .navigationTitle("Settings")
            .onAppear {
                if let url = model.credentials?.relayURL, url != DiskhoundSharedConstants.officialRelayURL {
                    useCustomRelay = true
                    customRelayInput = url
                }
            }
            .sheet(isPresented: $showingScanner) {
                QRCodeScannerSheet { scanned in
                    showingScanner = false
                    joinURIInput = scanned
                    Task { await model.joinVault(uriString: scanned) }
                } onCancel: {
                    showingScanner = false
                }
            }
        }
    }

    // MARK: Unpaired Flow

    @ViewBuilder
    private var unpairedSetupSections: some View {
        Section("Relay Server") {
            Picker("Relay", selection: $useCustomRelay) {
                Text("Official").tag(false)
                Text("Self-Hosted").tag(true)
            }
            .pickerStyle(.segmented)

            if useCustomRelay {
                TextField("https://relay.example.com", text: $customRelayInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
            } else {
                LabeledContent("Endpoint", value: DiskhoundSharedConstants.officialRelayURL)
            }
        }

        Section("Create a New Vault") {
            Button {
                Task { await model.createVault(relayURL: selectedRelayURL) }
            } label: {
                Label("Create Encrypted Vault", systemImage: "plus.circle.fill")
            }
            .disabled(model.isLoading)
        }

        Section("Join an Existing Vault") {
            Button {
                showingScanner = true
            } label: {
                Label("Scan Pairing QR Code", systemImage: "qrcode.viewfinder")
            }

            TextField("diskhound://pair?v=1&...", text: $joinURIInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            Button("Join Vault") {
                Task { await model.joinVault(uriString: joinURIInput) }
            }
            .disabled(joinURIInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isLoading)
        }
    }

    // MARK: Paired Settings

    @ViewBuilder
    private var pairedVaultSections: some View {
        Section("Pair Another Device") {
            if let uri = model.generatedPairingURI {
                VStack(spacing: 12) {
                    QRCodeImageView(content: uri)
                        .frame(width: 190, height: 190)
                        .padding(8)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 12))

                    Text(uri)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)

                    HStack {
                        Button {
                            UIPasteboard.general.string = uri
                            copiedNotice = true
                        } label: {
                            Label(copiedNotice ? "Copied" : "Copy URI", systemImage: "doc.on.doc")
                        }
                        .buttonStyle(.bordered)

                        Button("Refresh Token") {
                            copiedNotice = false
                            Task { await model.mintPairingURI() }
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            } else {
                Button {
                    Task { await model.mintPairingURI() }
                } label: {
                    Label("Generate Pairing QR & URI", systemImage: "qrcode")
                }
            }
        }

        Section("Relay & Sync") {
            Picker("Relay", selection: $useCustomRelay) {
                Text("Official").tag(false)
                Text("Self-Hosted").tag(true)
            }
            .pickerStyle(.segmented)
            .onChange(of: useCustomRelay) { _, isCustom in
                if !isCustom {
                    model.updateRelayURL(DiskhoundSharedConstants.officialRelayURL)
                }
            }

            if useCustomRelay {
                HStack {
                    TextField("https://relay.example.com", text: $customRelayInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button("Save") {
                        model.updateRelayURL(customRelayInput)
                    }
                    .buttonStyle(.bordered)
                }
            }

            if let creds = model.credentials {
                Toggle(
                    "iCloud Keychain Sync",
                    isOn: Binding(
                        get: { creds.iCloudKeychainSync },
                        set: { model.setICloudKeychainSync($0) }
                    )
                )
            }
        }

        Section {
            let eligible = model.allEligibleQuickActionRecipes
            if eligible.isEmpty {
                Text("No built-in safe remote cleanups reported yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                let pinned = Set(model.credentials?.pinnedQuickActionIds ?? [])
                ForEach(eligible, id: \.id) { recipe in
                    Button {
                        model.togglePinnedQuickAction(recipe.id)
                    } label: {
                        HStack {
                            Text(recipe.name)
                                .foregroundStyle(.primary)
                            Spacer()
                            if pinned.contains(recipe.id) {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.blue)
                            }
                        }
                    }
                }
            }
        } header: {
            Text("Lock-Screen Quick Actions (Max 2)")
        } footer: {
            Text("Only built-in safe recipes with remote access enabled can appear on notification quick actions.")
        }

        Section("Paired Devices") {
            if model.allDevices.isEmpty {
                Text("No devices loaded.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.allDevices) { device in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(deviceDisplayName(for: device))
                                    .font(.subheadline.weight(.medium))
                                if device.deviceId == model.credentials?.deviceId {
                                    Text("This iPhone")
                                        .font(.caption2)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.blue.opacity(0.15), in: Capsule())
                                }
                            }
                            Text("\(device.role.rawValue.capitalized) • \(device.online ? "Online" : "Offline")")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Revoke", role: .destructive) {
                            Task { await model.revokeDevice(device.deviceId) }
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                }
            }
        }

        Section {
            Button("Leave Vault on This Device", role: .destructive) {
                model.signOutVault()
            }
        }
    }

    private func deviceDisplayName(for device: RelayDeviceStateDTO) -> String {
        if let host = model.hosts.first(where: { $0.deviceId == device.deviceId }) {
            return host.displayName
        }
        return String(device.deviceId.prefix(12))
    }
}
