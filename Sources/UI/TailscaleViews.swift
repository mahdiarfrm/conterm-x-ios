import AuthenticationServices
import SwiftUI

/// Tailscale's own page. Nothing calls back when it is done: the node comes
/// up, and the page is closed then. Of the two ways to show one, this shares
/// Safari's sign-ins, so most people only confirm.
@MainActor
final class LoginPage: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = LoginPage()
    private var session: ASWebAuthenticationSession?

    func open(_ url: URL, closed: @escaping @MainActor () -> Void) {
        close()
        // The system wants a scheme; no page uses this one.
        let s = ASWebAuthenticationSession(url: url, callback: .customScheme("contermx-tailscale")) { @Sendable [weak self] _, _ in
            Task { @MainActor in
                // One that was closed here isn't news.
                guard let self, self.url == url else { return }
                self.session = nil; self.url = nil
                closed()
            }
        }
        s.presentationContextProvider = self
        session = s; self.url = url
        if !s.start() { session = nil; self.url = nil; closed() }
    }
    private var url: URL?

    func close() {
        url = nil
        session?.cancel(); session = nil
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes[0]
        return scene.keyWindow ?? ASPresentationAnchor(windowScene: scene)
    }
}

/// Everything between "not signed in" and "signed in", as rows of a list.
struct TailscaleSignIn: View {
    let tailnet: Tailnet
    var titled = false
    @ViewBuilder private var title: some View { if titled { TailscaleTitle() } }

    var body: some View {
        switch tailnet.phase {
        case .running: EmptyView()
        case .off, .expired:
            Section {
                if tailnet.phase == .expired { TailscaleRow(symbol: "person.crop.circle.badge.exclamationmark", tint: .orange, title: "Your sign-in has ended", detail: "Tailscale asks for it again from time to time.") }
                if tailnet.phase == .expired { Button("Sign In Again") { tailnet.signIn() }.disabled(tailnet.offline) }
                else {
                    // The main way, so it looks like it among the rows.
                    Button { tailnet.signIn() } label: { SignInLabel() }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large).tint(.primary)
                    .disabled(tailnet.offline)
                    .listRowBackground(Color.clear).listRowInsets(.init())
                }
            } header: { title } footer: {
                if tailnet.offline { Text("This device is offline.") }
                else if let p = tailnet.problem ?? (tailnet.status.error.isEmpty ? nil : tailnet.status.error) { Text(p) }
                else if tailnet.phase == .off { Text("Finds your computers by itself. It doesn't need the Tailscale app or a VPN.") }
            }
        case .starting:
            Section {
                waiting(tailnet.signingIn ? "Opening Tailscale" : "Connecting to Tailscale")
                if tailnet.signingIn { cancel }
            } header: { title } footer: { if tailnet.offline { Text("This device is offline. It goes on when the network is back.") } }
        case .waiting:
            Section {
                if tailnet.pageClosed { TailscaleRow(symbol: "person.crop.circle", tint: .secondary, title: "Not signed in yet", detail: "The page was closed before it was done.") }
                else { waiting("Waiting for you to sign in") }
                Button("Open the Page Again") { tailnet.showAgain() }
                cancel
            } header: { title } footer: { if let p = tailnet.problem { Text(p) } else if tailnet.offline { Text("This device is offline. It goes on when the network is back.") } }
        case .approval:
            Section {
                TailscaleRow(symbol: "hourglass", tint: .secondary, title: "Waiting for approval", detail: "Someone who manages your tailnet has to let this device in. It connects by itself then.")
                SignOutButton(tailnet: tailnet)
            } header: { title }
        }
    }

    private func waiting(_ what: LocalizedStringKey) -> some View {
        HStack(spacing: 12) { ProgressView().frame(width: 28); Text(what) }
    }
    private var cancel: some View { Button("Cancel", role: .cancel) { Task { await tailnet.cancel() } } }
}

struct TailscaleRow: View {
    let symbol: String, tint: Color
    let title: LocalizedStringKey, detail: LocalizedStringKey
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(tint).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

struct SignOutButton: View {
    let tailnet: Tailnet
    @State private var asking = false
    @State private var leaving = false
    var body: some View {
        Button(role: .destructive) { asking = true } label: {
            HStack { Text("Sign Out"); if leaving { Spacer(); ProgressView() } }
        }
        .disabled(leaving)
        .confirmationDialog("Sign out of Tailscale?", isPresented: $asking, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { leaving = true; Task { await tailnet.signOut(); leaving = false } }
        } message: { Text("Machines you reach through it stay in the list, but can't be opened until you sign in again.") }
    }
}

/// In Settings: who is signed in, or the way in.
struct TailscaleSettings: View {
    let tailnet: Tailnet
    var body: some View {
        if tailnet.phase == .running {
            Section {
                if let me = tailnet.status.me {
                    LabeledContent("Account", value: me.login)
                    LabeledContent("This Device", value: me.shown)
                }
                SignOutButton(tailnet: tailnet)
            } header: { TailscaleTitle() }
        } else { TailscaleSignIn(tailnet: tailnet, titled: true) }
    }
}
