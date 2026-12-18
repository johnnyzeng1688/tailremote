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
    @EnvironmentObject private var languages: LanguageSettings
    @State private var address = ""
    @State private var error: String?
    @State private var scanning = false
    @State private var scannedCode: String?
    @State private var rescan = false
    @State private var connection: Connection?
    @State private var renaming: HostEntry?
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField(L("hosts.address.placeholder"), text: $address)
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
                        .accessibilityLabel(L("scan.button"))
                    }
                    Button(L("hosts.connect"), action: connectTyped)
                        .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                    if let error {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                } header: {
                    Text(L("hosts.address.header"))
                } footer: {
                    Text(L("hosts.address.footer"))
                }

                if !store.hosts.isEmpty {
                    Section(L("hosts.recent")) {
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
                                Button(L("hosts.rename")) {
                                    newName = host.name
                                    renaming = host
                                }
                                Button(L("hosts.copyAddress")) { UIPasteboard.general.string = host.url }
                            }
                            // Not .onDelete: the system's button follows the phone's language.
                            .swipeActions(edge: .trailing) {
                                Button(L("hosts.delete"), role: .destructive) { store.remove(host) }
                            }
                        }
                    }
                }

                Section {
                } footer: {
                    Text(Self.versionText).frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("TailRemote")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker(L("language.label"), selection: $languages.language) {
                            ForEach(AppLanguage.allCases) { Text($0.displayName).tag($0) }
                        }
                    } label: {
                        Label(languages.language.displayName, systemImage: "globe").labelStyle(.titleAndIcon)
                    }
                    .accessibilityLabel(L("language.label"))
                    .accessibilityValue(languages.language.displayName)
                }
            }
        }
        .sheet(isPresented: $scanning, onDismiss: openScannedCode) {
            NavigationStack {
                QRScannerView { code in
                    scannedCode = code
                    scanning = false
                }
                .ignoresSafeArea()
                .navigationTitle(L("scan.button"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("common.cancel")) { scanning = false }
                    }
                }
            }
        }
        .alert(L("hosts.rename.title"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(L("hosts.rename.field"), text: $newName)
            Button(L("common.save")) {
                if let renaming { store.rename(renaming, to: newName) }
                renaming = nil
            }
            Button(L("common.cancel"), role: .cancel) { renaming = nil }
        }
        .fullScreenCover(item: $connection, onDismiss: scanAgainIfAsked) { connection in
            ViewerScreen(url: connection.url, tokenStore: store.tokens) { rescan = true }
        }
    }

    private static var versionText: String {
        let info = Bundle.main.infoDictionary
        return L("hosts.version", info?["CFBundleShortVersionString"] as? String ?? "",
                 info?["CFBundleVersion"] as? String ?? "")
    }

    private func scanAgainIfAsked() {
        guard rescan else { return }
        rescan = false
        scanning = true
    }

    /// Runs after the scanner sheet has fully closed, so the viewer can be presented.
    private func openScannedCode() {
        guard let code = scannedCode else { return }
        scannedCode = nil
        if HostEntry.parse(code) != nil {
            open(code)
        } else {
            error = L("scan.invalid")
        }
    }

    private func connectTyped() {
        open(address)
    }

    private func open(_ raw: String) {
        guard let url = HostEntry.parse(raw) else {
            error = L("hosts.address.invalid")
            return
        }
        error = nil
        address = ""
        store.remember(url)
        connection = Connection(url: url)
    }
}
