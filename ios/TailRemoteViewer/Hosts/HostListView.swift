import SwiftUI
import UIKit

/// A connection target handed to the viewer. Wrapped so `fullScreenCover(item:)` gets a fresh id
/// for every connection, even to the same host.
struct Connection: Identifiable {
    let id = UUID()
    let url: URL
}

struct HostListView: View {
    @EnvironmentObject private var store: HostStore
    @State private var address = ""
    @State private var error: String?
    @State private var scanning = false
    @State private var scannedCode: String?
    @State private var connection: Connection?
    @State private var renaming: HostEntry?
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("mac.tailnet.ts.net:7443 or 192.168.1.20:7444", text: $address)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .submitLabel(.go)
                            .onSubmit(connectTyped)
                        Button {
                            scanning = true
                        } label: {
                            Image(systemName: "qrcode.viewfinder")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Scan QR code")
                    }
                    Button("Connect", action: connectTyped)
                        .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                    if let error {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                } header: {
                    Text("Host address")
                } footer: {
                    Text("Use the address shown in TailRemote on your Mac: the Tailscale link (https://…ts.net) or the Direct Network link / QR code.")
                }

                if !store.hosts.isEmpty {
                    Section("Recent") {
                        ForEach(store.hosts) { host in
                            Button {
                                open(host.url)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(host.name).foregroundStyle(.primary)
                                    Text(host.url).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .contextMenu {
                                Button("Rename") {
                                    newName = host.name
                                    renaming = host
                                }
                                Button("Copy Address") { UIPasteboard.general.string = host.url }
                            }
                        }
                        .onDelete { store.remove(at: $0) }
                    }
                }
            }
            .navigationTitle("TailRemote")
        }
        .sheet(isPresented: $scanning, onDismiss: openScannedCode) {
            NavigationStack {
                QRScannerView { code in
                    scannedCode = code
                    scanning = false
                }
                .ignoresSafeArea()
                .navigationTitle("Scan QR Code")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { scanning = false }
                    }
                }
            }
        }
        .alert("Rename Host", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Save") {
                if let renaming { store.rename(renaming, to: newName) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .fullScreenCover(item: $connection) { connection in
            ViewerScreen(url: connection.url)
        }
    }

    /// Runs after the scanner sheet has fully closed, so the viewer can be presented.
    private func openScannedCode() {
        guard let code = scannedCode else { return }
        scannedCode = nil
        if HostEntry.parse(code) != nil {
            open(code)
        } else {
            error = "That QR code is not a TailRemote address."
        }
    }

    private func connectTyped() {
        open(address)
    }

    private func open(_ raw: String) {
        guard let url = HostEntry.parse(raw) else {
            error = "Enter an address like https://mac.tailnet.ts.net:7443"
            return
        }
        error = nil
        address = ""
        store.remember(url)
        connection = Connection(url: url)
    }
}
