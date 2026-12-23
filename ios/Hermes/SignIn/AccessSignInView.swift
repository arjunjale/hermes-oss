import SwiftUI
import WebKit
import HermesSync

/// Signing in at Cloudflare Access, the same page a browser shows: enter your email, get a
/// code, enter it. When Cloudflare sets its `CF_Authorization` cookie for the server, we keep
/// the token and close the page. Nothing here sees the code you type; Cloudflare checks it.
struct AccessSignInGate: View {
    @Environment(AppModel.self) private var model
    @State private var showing = false
    @State private var leaving: LeaveServer?

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "envelope.badge.shield.half.filled")
                .font(.system(size: 48))
                .foregroundStyle(.tint)
            Text("Sign in to \(model.server?.host ?? "Hermes")")
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            Text("Enter your email and Hermes sends you a 6-digit code. If it doesn't arrive, check your spam folder; codes come from Cloudflare.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button {
                showing = true
            } label: {
                Text("Sign in").bold().frame(maxWidth: 280).padding(.vertical, 6)
            }
            .prominentButton()
            if let error = model.error {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            Spacer()
            Button("Use a different server") { leaving = .forget }
                .font(.footnote)
        }
        .leaveServerDialog($leaving)
        .padding(28)
        .frame(maxWidth: 520)
        .sheet(isPresented: $showing) {
            if let server = model.server {
                NavigationStack {
                    AccessWebView(start: server.baseURL) { token in
                        showing = false
                        Task { await model.signedIn(token: token) }
                    }
                    .ignoresSafeArea(edges: .bottom)
                    .navigationTitle("Sign in")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { showing = false }
                        }
                    }
                }
            }
        }
        .onAppear { showing = true }
    }
}

/// A web view on the server's address; reports the Access token once Cloudflare sets it.
struct AccessWebView: UIViewRepresentable {
    let start: URL
    let onToken: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(host: start.host ?? "", onToken: onToken) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent() // a fresh sign-in; the token lives in the Keychain
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        config.websiteDataStore.httpCookieStore.add(context.coordinator)
        web.load(URLRequest(url: start.appending(path: "api/me")))
        return web
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKHTTPCookieStoreObserver {
        let host: String
        let onToken: (String) -> Void
        private var done = false

        init(host: String, onToken: @escaping (String) -> Void) {
            self.host = host
            self.onToken = onToken
        }

        nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
            Task { @MainActor in self.check(cookieStore) }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            check(webView.configuration.websiteDataStore.httpCookieStore)
        }

        private func check(_ store: WKHTTPCookieStore) {
            store.getAllCookies { cookies in
                guard !self.done else { return }
                let token = cookies.first { c in
                    c.name == "CF_Authorization" && (c.domain == self.host || self.host.hasSuffix(c.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))))
                }?.value
                if let token, !token.isEmpty {
                    self.done = true
                    self.onToken(token)
                }
            }
        }
    }
}
