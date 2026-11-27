import AppKit
import SwiftUI
import WebKit

/// Built-in localhost web preview pane (⇧⌘L) — inspect your app side by side with coding agents,
/// with quick port chips and a desktop/mobile viewport toggle.
struct WebPreviewPane: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var controller = WebPreviewController()
    @State private var addressText = ""
    @State private var mobileViewport = false

    private static let quickPorts = [3000, 5173, 8000]

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Rectangle().fill(Palette.border).frame(height: 1)
            ZStack {
                Palette.background
                if mobileViewport {
                    VStack(spacing: 0) {
                        HStack(spacing: 6) {
                            Image(systemName: "iphone").font(.system(size: 10))
                            Text("390 × Mobile Viewport").font(.code(10, .medium))
                        }
                        .foregroundStyle(Palette.faint)
                        .padding(.vertical, 6)
                        WebViewHost(controller: controller)
                            .frame(width: 390)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.borderStrong, lineWidth: 1))
                            .padding(.bottom, 12)
                    }
                } else {
                    WebViewHost(controller: controller)
                }

                if let error = controller.loadError {
                    offlineOverlay(error: error)
                } else if controller.isLoading && !controller.hasLoadedOnce {
                    VStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Connecting to \(model.previewURL)…")
                            .font(.code(11))
                            .foregroundStyle(Palette.muted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.background)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Palette.panel)
        .onAppear {
            addressText = model.previewURL
            controller.load(urlString: model.previewURL)
        }
        .onChange(of: model.previewURL) { newValue in
            if addressText != newValue { addressText = newValue }
            controller.load(urlString: newValue)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            navButton("chevron.left", disabled: !controller.canGoBack, help: "Back") { controller.goBack() }
            navButton("chevron.right", disabled: !controller.canGoForward, help: "Forward") { controller.goForward() }
            navButton(controller.isLoading ? "xmark" : "arrow.clockwise", disabled: false, help: controller.isLoading ? "Stop" : "Reload") {
                if controller.isLoading { controller.stop() } else { controller.reload() }
            }

            HStack(spacing: 6) {
                Circle()
                    .fill(controller.loadError != nil ? Palette.faint : controller.isLoading ? Palette.warning : Palette.live)
                    .frame(width: 6, height: 6)
                TextField("http://localhost:3000", text: $addressText)
                    .textFieldStyle(.plain)
                    .font(.code(11))
                    .foregroundStyle(Palette.cream)
                    .onSubmit { navigate(to: addressText) }
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.background))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Palette.border))

            HStack(spacing: 3) {
                ForEach(Self.quickPorts, id: \.self) { port in
                    let portText = String(port)
                    let target = "http://localhost:\(portText)"
                    let active = model.previewURL.contains(":\(portText)")
                    Button {
                        navigate(to: target)
                    } label: {
                        Text(":\(portText)")
                            .font(.code(9.5, active ? .semibold : .medium))
                            .foregroundStyle(active ? Palette.accent : Palette.faint)
                            .padding(.horizontal, 5)
                            .frame(height: 20)
                            .background(RoundedRectangle(cornerRadius: 4.5, style: .continuous).fill(active ? Palette.accent.opacity(0.14) : Palette.raised))
                    }
                    .buttonStyle(.plain)
                    .help("Open \(target)")
                }
            }

            navButton(mobileViewport ? "desktopcomputer" : "iphone", disabled: false, active: mobileViewport,
                      help: mobileViewport ? "Switch to desktop viewport" : "Switch to 390px mobile viewport") {
                withAnimation(.easeOut(duration: 0.16)) { mobileViewport.toggle() }
            }
            navButton("arrow.up.right.square", disabled: false, help: "Open in default browser") {
                if let url = Self.normalizedURL(from: model.previewURL) {
                    NSWorkspace.shared.open(url)
                }
            }
            navButton("xmark", disabled: false, help: "Close preview (\(Keys.preview.label))") {
                model.showsPreview = false
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 34)
        .background(Palette.panel)
    }

    private func navButton(_ symbol: String, disabled: Bool, active: Bool = false, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(disabled ? Palette.faint.opacity(0.45) : active ? Palette.accent : Palette.muted)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(active ? Palette.accent.opacity(0.14) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
    }

    private func offlineOverlay(error: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "globe")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(Palette.accent)
                .frame(width: 48, height: 48)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.raised))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.cardRim))
            VStack(spacing: 4) {
                Text("Preview waiting for server")
                    .font(.mono(13.5, .semibold))
                    .foregroundStyle(Palette.cream)
                Text(model.previewURL)
                    .font(.code(11))
                    .foregroundStyle(Palette.accent)
                Text(error)
                    .font(.mono(11))
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
                    .padding(.top, 2)
            }
            HStack(spacing: 8) {
                Button {
                    controller.reload()
                } label: {
                    Label("Retry", systemImage: "arrow.clockwise")
                        .font(.mono(11.5, .semibold))
                        .foregroundStyle(Palette.background)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.accent))
                }
                .buttonStyle(.plain)

                ForEach(Self.quickPorts, id: \.self) { port in
                    let portText = String(port)
                    Button(":\(portText)") {
                        navigate(to: "http://localhost:\(portText)")
                    }
                    .buttonStyle(.plain)
                    .font(.code(11, .medium))
                    .foregroundStyle(Palette.muted)
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.raised))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.border))
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.background)
    }

    private func navigate(to raw: String) {
        let cleaned = Self.normalizedString(from: raw)
        addressText = cleaned
        model.previewURL = cleaned
        controller.load(urlString: cleaned)
    }

    static func normalizedString(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "http://localhost:3000" }
        if trimmed.hasPrefix(":") { return "http://localhost" + trimmed }
        if trimmed.contains("://") { return trimmed }
        return "http://" + trimmed
    }

    static func normalizedURL(from raw: String) -> URL? {
        URL(string: normalizedString(from: raw))
    }
}

@MainActor
final class WebPreviewController: NSObject, ObservableObject, WKNavigationDelegate {
    @Published var isLoading = false
    @Published var hasLoadedOnce = false
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var loadError: String?

    let webView: WKWebView
    private var lastRequestedURL: String?

    override init() {
        let config = WKWebViewConfiguration()
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        self.webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        self.webView.navigationDelegate = self
        self.webView.setValue(false, forKey: "drawsBackground")
    }

    func load(urlString: String) {
        let normalized = WebPreviewPane.normalizedString(from: urlString)
        guard normalized != lastRequestedURL || loadError != nil else { return }
        guard let url = URL(string: normalized) else {
            loadError = "Invalid URL."
            return
        }
        lastRequestedURL = normalized
        loadError = nil
        isLoading = true
        webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10))
    }

    func reload() {
        loadError = nil
        if webView.url != nil {
            isLoading = true
            webView.reload()
        } else if let last = lastRequestedURL {
            lastRequestedURL = nil
            load(urlString: last)
        }
    }

    func stop() {
        webView.stopLoading()
        isLoading = false
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }

    private func syncNav() {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
        loadError = nil
        syncNav()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        hasLoadedOnce = true
        loadError = nil
        syncNav()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        if nsError.code == NSURLErrorCancelled { return }
        isLoading = false
        loadError = "Start a local dev server in any agent pane, or pick another port."
        syncNav()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        if nsError.code == NSURLErrorCancelled { return }
        isLoading = false
        loadError = error.localizedDescription
        syncNav()
    }
}

private struct WebViewHost: NSViewRepresentable {
    let controller: WebPreviewController

    func makeNSView(context: Context) -> WKWebView { controller.webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
