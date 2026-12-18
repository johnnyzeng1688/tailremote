import SwiftUI
import WebKit

struct ViewerScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model: ViewerModel
    @State private var keyboardShown = false
    @State private var controlsHidden = false

    /// Called after closing the viewer because the user wants to scan a new QR code.
    private let onRescan: () -> Void

    init(url: URL, tokenStore: TokenStoring, onRescan: @escaping () -> Void) {
        _model = StateObject(wrappedValue: ViewerModel(url: url, tokenStore: tokenStore))
        self.onRescan = onRescan
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                WebViewContainer(webView: model.webView)
                    .ignoresSafeArea(.container, edges: [.top, .horizontal])
                    .overlay { errorOverlay }

                if keyboardShown {
                    KeyBarView(input: model.input, platform: model.platform) {
                        keyboardShown = false
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if !controlsHidden && !keyboardShown {
                    controlStrip
                }
            }

            // Owns the iOS keyboard; invisible.
            KeyCaptureView(isActive: $keyboardShown, input: model.input)
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            if controlsHidden && !keyboardShown {
                Button {
                    withAnimation { controlsHidden = false }
                } label: {
                    Image(systemName: "chevron.up.circle.fill")
                        .font(.system(size: 30))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.white)
                        .padding(12)
                }
                .accessibilityLabel(L("viewer.showControls"))
            }
        }
        .animation(.easeOut(duration: 0.2), value: keyboardShown)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear { model.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { model.input.releaseAll() }
        }
        .alert(
            authNoticeTitle,
            isPresented: Binding(get: { model.authNotice != nil }, set: { if !$0 { model.authNotice = nil } }),
            presenting: model.authNotice
        ) { notice in
            if notice == .rejected {
                Button(L("scan.button")) {
                    onRescan()
                    close()
                }
                // The page behind the alert shows its own token field.
                Button(L("auth.enterToken"), role: .cancel) {}
            } else {
                Button(L("common.ok"), role: .cancel) {}
            }
        } message: { notice in
            switch notice {
            case .rejected: Text(L("auth.rejected.message"))
            case .rateLimited: Text(L("auth.rateLimited.message"))
            case .notSaved: Text(L("auth.notSaved.message"))
            }
        }
    }

    private var authNoticeTitle: String {
        switch model.authNotice {
        case .rateLimited: return L("auth.rateLimited.title")
        case .notSaved: return L("auth.notSaved.title")
        case .rejected, nil: return L("auth.rejected.title")
        }
    }

    private func close() {
        keyboardShown = false
        model.disconnect()
        dismiss()
    }

    private var controlStrip: some View {
        HStack(spacing: 18) {
            Button(action: close) {
                Image(systemName: "xmark")
            }
            .accessibilityLabel(L("viewer.disconnect"))

            displayMenu

            Circle()
                .fill(model.input.channelOpen ? Color.green : Color.orange)
                .frame(width: 8, height: 8)
                .accessibilityLabel(L(model.input.channelOpen ? "viewer.connected" : "viewer.connecting"))

            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 0)

            Button {
                model.reload()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .accessibilityLabel(L("viewer.reload"))

            Button {
                withAnimation { controlsHidden = true }
            } label: {
                Image(systemName: "chevron.down")
            }
            .accessibilityLabel(L("viewer.hideControls"))

            Button {
                keyboardShown.toggle()
            } label: {
                Image(systemName: keyboardShown ? "keyboard.fill" : "keyboard")
            }
            .accessibilityLabel(L(keyboardShown ? "viewer.hideKeyboard" : "viewer.showKeyboard"))
        }
        .font(.system(size: 18, weight: .medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(Color(white: 0.07))
        .environment(\.colorScheme, .dark)
    }

    private var title: String {
        let name = model.hostName.isEmpty ? (model.origin.host ?? "") : model.hostName
        if let display = model.displays.first(where: { $0.id == model.currentDisplayID }), model.displays.count > 1 {
            return name + " · " + display.name
        }
        return name
    }

    private var displayMenu: some View {
        Menu {
            if model.displays.isEmpty {
                Text(L("displays.none"))
            }
            ForEach(model.displays) { display in
                Button {
                    model.select(display)
                } label: {
                    if display.id == model.currentDisplayID {
                        Label(display.name, systemImage: "checkmark")
                    } else {
                        Text(display.name)
                    }
                    Text(display.subtitle)
                }
            }
            Divider()
            Button {
                model.refreshStatus()
            } label: {
                Label(L("displays.refresh"), systemImage: "arrow.clockwise")
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: model.displays.count > 1 ? "rectangle.on.rectangle" : "display")
                if model.displays.count > 1 {
                    Text("\(model.displays.count)").font(.footnote.monospacedDigit())
                }
            }
        }
        .accessibilityLabel(L("displays.label"))
    }

    @ViewBuilder
    private var errorOverlay: some View {
        if let error = model.loadError {
            VStack(spacing: 12) {
                Image(systemName: "wifi.exclamationmark").font(.largeTitle)
                Text(L("error.title", model.origin.host ?? "")).font(.headline)
                Text(error).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button(L("error.retry")) { model.reload() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
            .foregroundStyle(.white)
        }
    }
}

struct WebViewContainer: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
