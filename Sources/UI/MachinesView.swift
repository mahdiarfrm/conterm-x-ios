import SwiftUI
import UniformTypeIdentifiers

struct MachinesView: View {
    let fleet: Fleet
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            MachineList(fleet: fleet)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } } }
        }
    }
}

struct MachineList: View {
    let fleet: Fleet
    @State private var editing: Machine?
    @State private var adding = false
    @State private var removing: MachineModel?
    @State private var tailnet = Tailnet.shared

    var body: some View {
        List {
            ForEach(fleet.machines) { m in
                Button { editing = m.machine } label: {
                    Entry(title: Text(m.machine.name), detail: Text(m.machine.detail)) { mark(m) } tail: { Text(state(m)).contentTransition(.interpolate).moves(with: m.state) }
                        .lineLimit(1)
                }
                .tint(.primary)
                .confirmationDialog("Remove this machine?", isPresented: Binding(get: { removing?.id == m.id }, set: { if !$0 { removing = nil } }),
                                    titleVisibility: .visible, presenting: removing) { m in
                    Button("Remove \(m.machine.name)", role: .destructive) { fleet.remove(m) }
                } message: { _ in Text("Its sessions keep running there.") }
                .swipeActions { Button("Remove", systemImage: "trash") { removing = m }.tint(.red) }
                .contextMenu {
                    Button("Edit", systemImage: "pencil") { editing = m.machine }
                    Button("Remove", systemImage: "trash", role: .destructive) { removing = m }
                }
            }
            .listRowBackground(RowFill())
            if fleet.canAddFound {
                Section {
                    Toggle("Add My Machines", isOn: Binding(get: { fleet.addsFound }, set: { fleet.addsFound = $0 }))
                } footer: {
                    Text("Adds each machine that is signed in to Tailscale as you and open to your devices. One you remove stays away.")
                }
                .listRowBackground(RowFill())
            }
            OfferedMachines(fleet: fleet)
            if tailnet.phase != .off { TailscaleSignIn(tailnet: tailnet) }
        }
        .modifier(Grouped())
        .moves(with: fleet.machines.map(\.id))
        .moves(with: fleet.offered.map(\.name)).moves(with: fleet.looking).moves(with: tailnet.phase)
        .overlay {
            if fleet.machines.isEmpty, tailnet.phase == .off {
                VStack(spacing: 24) {
                    Emblem(symbol: "desktopcomputer")
                    Text("No Machines").font(.title3.weight(.semibold)).foregroundStyle(Color.text)
                }
                .modifier(Arriving(order: 0))
            }
        }
        .task(id: fleet.asked) { await fleet.look() }
        .navigationTitle("Machines")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .primaryAction) { Button("Add", systemImage: "plus") { adding = true } } }
        .sheet(item: $editing) { MachineEditor(machine: $0, fleet: fleet) }
        .sheet(isPresented: $adding) { MachineEditor(machine: nil, fleet: fleet) }
    }
    private func mark(_ m: MachineModel) -> some View {
        ZStack {
            switch m.state {
            case .ready: Image(systemName: m.kind.symbol).transition(.swap)
            case .connecting: DotMark(size: 26, form: .connecting).transition(.swap)
            case .lost: Image(systemName: "exclamationmark.triangle").transition(.swap)
            }
        }
        .moves(Motion.pop, with: m.state)
    }
    private func state(_ m: MachineModel) -> String {
        switch m.state { case .ready: "Connected"; case .connecting: "Connecting"; case .lost: "No answer" }
    }
}

/// The user's other machines that are open to this phone, one tap from here.
struct OfferedMachines: View {
    let fleet: Fleet
    var added: () -> Void = {}
    @State private var tailnet = Tailnet.shared
    @Environment(\.accessibilityReduceMotion) private var still
    static let how: LocalizedStringKey = "On a Mac, turn on Settings › Machines › Open to my devices in Conterm X. On Linux, run “cx tailscale on”."

    var body: some View {
        if fleet.offered.isEmpty {
            if tailnet.phase == .running {
                Section {
                    if fleet.looking {
                        Entry(title: Text("Looking for your machines")) { DotMark(size: 26, form: .connecting) } tail: {}
                    } else {
                        Text(fleet.found.contains(where: \.open) ? "All your open machines are added" : "None of your machines is open to this device").foregroundStyle(Color.detail)
                        Button("Look Again") { Task { await fleet.look() } }
                    }
                } header: { TailscaleTitle("On Your Tailnet") } footer: { Text(Self.how) }
                .listRowBackground(RowFill())
            }
        } else {
            Section {
                ForEach(fleet.offered, id: \.name) { m in
                    Button { withAnimation(Motion.unless(still)) { fleet.add(m) }; added() } label: {
                        Entry(title: Text(m.name)) { Image(systemName: (MachineKind(name: m.name) ?? .other).symbol) } tail: { Image(systemName: "plus") }
                    }
                    .tint(.primary)
                    .accessibilityLabel("Add \(m.name)")
                }
            } header: { TailscaleTitle("On Your Tailnet") }
            .listRowBackground(RowFill())
        }
    }
}

struct MachineEditor: View {
    let machine: Machine?
    let fleet: Fleet
    /// Opens on SSH, for who said so already.
    var ssh = false
    /// Fills in the machine of a code. It is added only when the user says so.
    var link: MachineLink?
    /// Fills in a machine as another one calls it, such as `ts://studio`.
    var host: String?
    var saved: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var way = 0
    @State private var name = ""
    @State private var typed = ""
    @State private var login = SSHLogin()
    @State private var port = "22"
    @State private var password = ""
    @State private var testing: Task<Void, Never>?
    @State private var problem: String?
    @State private var importing = false
    @State private var scanning = false
    @State private var scanned: PairLink?
    @State private var pairing: PairLink?
    @State private var isKnown = false
    @State private var copied = false
    @State private var keys = KeyLibrary.shared
    @State private var tailnet = Tailnet.shared
    @FocusState private var focus: Field?
    private enum Field { case tailnet, host }

    var body: some View {
        NavigationStack {
            Form {
                if way != 2 {
                    Section {
                        Picker("Connect over", selection: $way) { Text("Tailscale").tag(0); Text("SSH").tag(1) }
                            .pickerStyle(.segmented)
                            .listRowBackground(Color.clear).listRowInsets(.init())
                    }
                }
                if way == 0, machine == nil || tailnet.phase == .expired { TailscaleSignIn(tailnet: tailnet) }
                if way == 0, machine == nil { OfferedMachines(fleet: fleet) { dismiss() } }
                Group { if way == 0 { tailscale } else if way == 1 { overSSH } else { overPairing } }.listRowBackground(RowFill())
                if machine != nil || made != nil { Section { TextField("Name", text: $name, prompt: Text(suggested.isEmpty ? "Optional" : suggested)) } header: { Text("Name").modifier(Headed()) }.listRowBackground(RowFill()) }
                if isKnown { Section { Text("This machine is in your list already.").foregroundStyle(Color.detail) }.listRowBackground(RowFill()) }
                if let problem {
                    Section {
                        Label { Text(problem) } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                        Button("Save Anyway") { save() }
                    }
                    .listRowBackground(RowFill())
                }
            }
            .modifier(Grouped())
            .moves(with: shape)
            .sensoryFeedback(.error, trigger: problem) { _, now in now != nil }
            .navigationTitle(machine == nil ? "Add a Machine" : "Edit Machine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { testing?.cancel(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if testing != nil { DotMark(size: 24, form: .connecting) } else {
                        Button(machine == nil ? "Add" : "Save", systemImage: "checkmark", action: check).disabled(made == nil)
                    }
                }
            }
            .task(id: fleet.asked) { if machine == nil { await fleet.look() } }
            .hostKeyQuestion()
            .interactiveDismissDisabled(testing != nil)
            .onAppear(perform: fill)
            .onChange(of: way) { problem = nil; isKnown = false }
            .onChange(of: typed) { isKnown = false }
            // One sheet has to be gone before the next can come.
            .sheet(isPresented: $scanning, onDismiss: { pairing = scanned; scanned = nil }) { ScannerView(found: take) { scanned = $0 } }
            .sheet(item: $pairing) { PairView(link: $0, fleet: fleet, asks: false) { _ in saved(); dismiss() } }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { r in if case .success(let u) = r { importKey(u) } }
        }
    }

    /// What makes rows come and go.
    private struct Shape: Equatable {
        var way: Int, auth: SSHLogin.Auth, phase: Tailnet.Phase, offered: [String]
        var isMade, isKnown, isLooking, hasLine, isLocked: Bool
        var problem: String?
    }
    private var shape: Shape {
        .init(way: way, auth: login.auth, phase: tailnet.phase, offered: fleet.offered.map(\.name), isMade: made != nil, isKnown: isKnown, isLooking: fleet.looking,
              hasLine: publicLine != nil, isLocked: login.keyID.flatMap(keys.key)?.isEncrypted == true, problem: problem)
    }

    private var tailscale: some View {
        Section {
            TextField("Name on your tailnet", text: $typed).plainTyping().focused($focus, equals: .tailnet)
            if machine == nil { Button("Scan a Code", systemImage: "qrcode.viewfinder") { focus = nil; scanning = true } }
        } header: { if machine == nil { Text("By Name").modifier(Headed()) } } footer: {
            if tailnet.phase == .off { Text("With the Tailscale app on, here and on that machine.\n\(Text(OfferedMachines.how))") }
            else if tailnet.phase == .running, !fleet.offered.isEmpty { Text(OfferedMachines.how) }
        }
    }

    @ViewBuilder private var overPairing: some View {
        if case .paired(let p) = machine?.way {
            Section { ForEach(p.hosts, id: \.self) { Text($0) } } header: { Text("Addresses").modifier(Headed()) } footer: {
                Text("Paired with this device. If its address has changed, pair it again with “cx pair”.")
            }
        }
    }

    @ViewBuilder private var overSSH: some View {
        Section {
            TextField("Host", text: $login.hostname).plainTyping().keyboardType(.URL).focused($focus, equals: .host)
            TextField("User", text: $login.username).plainTyping()
            TextField("Port", text: $port).keyboardType(.numberPad)
        } footer: { Text("Conterm X has to be on that machine.") }
        Section {
            Picker("Log in with", selection: $login.auth) {
                Text("Password").tag(SSHLogin.Auth.password)
                Text("Key").tag(SSHLogin.Auth.privateKey)
            }
            if login.auth == .password {
                SecureField(machine == nil ? "Password" : "Password (unchanged)", text: $password)
            } else {
                Picker("Key", selection: $login.keyID) {
                    Text("None").tag(UUID?.none)
                    ForEach(keys.keys) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                Button("Make a New Key", action: makeKey)
                Button("Import a Key") { importing = true }
                if let line = publicLine {
                    Button { copy(line); copied = true } label: { Text(copied ? "Copied" : "Copy Public Key").contentTransition(.interpolate).moves(Motion.quick, with: copied) }
                }
                if let k = login.keyID.flatMap(keys.key), k.isEncrypted { SecureField("Passphrase", text: $password) }
            }
        } footer: {
            if login.auth == .privateKey, publicLine != nil { Text("Add the public key to ~/.ssh/authorized_keys on that machine.") }
        }
    }

    private var suggested: String {
        way == 2 ? machine?.name ?? "" : way == 0 ? typed.replacingOccurrences(of: "ts://", with: "").split(separator: ".").first.map(String.init) ?? "" : login.hostname
    }
    private var made: Machine? {
        let n = name.trimmingCharacters(in: .whitespaces)
        var m = machine ?? Machine(name: "", way: .ssh(login))
        m.name = n.isEmpty ? suggested : n
        if way == 2 { return m }
        if way == 0 {
            guard let w = Machine.tailscale(typed) else { return nil }
            m.way = w
        } else {
            var l = login
            l.hostname = l.hostname.trimmingCharacters(in: .whitespaces)
            l.username = l.username.trimmingCharacters(in: .whitespaces)
            guard !l.hostname.isEmpty, !l.username.isEmpty, let p = Int(port), 1...65535 ~= p, l.auth == .password || l.keyID != nil else { return nil }
            l.port = p
            m.way = .ssh(l)
        }
        return m
    }

    /// The name it has there stays its name: a session finds it by that, also
    /// when this device needs another address.
    private func name(after host: String) {
        if host.hasPrefix(Tailscale.scheme) { way = 0; typed = String(host.dropFirst(Tailscale.scheme.count)); return }
        way = 1
        let parts = host.split(separator: "@", maxSplits: 1).map(String.init)
        if parts.count > 1 { login.username = parts[0] }
        login.hostname = parts.last ?? ""
        name = SessionLink(machine: host, session: "").machine
    }
    private func fill() {
        guard let machine else { way = ssh ? 1 : 0; link.map(take); host.map(name(after:)); return }
        name = machine.name
        switch machine.way {
        case .tailscale(let n, let p): way = 0; typed = p == TCPLink.port ? n : "\(n):\(p)"
        case .ssh(let l): way = 1; login = l; port = "\(l.port)"
        case .paired: way = 2
        }
    }

    private func take(_ l: MachineLink) {
        way = 0
        typed = l.port == TCPLink.port ? l.host : "\(l.host):\(l.port)"
        name = l.name
        // After the field's own change, which clears it.
        Task { isKnown = fleet.machines.contains { $0.machine.way == l.way } }
    }

    /// Tried before it is saved, so what is wrong is said here.
    private func check() {
        guard let m = made else { return }
        problem = nil
        storeSecret()
        testing = Task {
            defer { testing = nil }
            do {
                if case .ssh(let l) = m.way { await SSHLines.shared.drop(l.id) }
                let c = try await m.open()
                _ = try await c.ask(.init(op: .ping))
                c.close()
                save()
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }
    private func storeSecret() {
        guard way == 1, !password.isEmpty else { return }
        do { try KeyStore.shared.set(password, for: login.id, kind: login.auth == .password ? .password : .passphrase) } catch { problem = error.localizedDescription }
    }
    private func save() {
        guard let m = made else { return }
        storeSecret()
        fleet.save(m)
        saved()
        dismiss()
    }

    // MARK: Keys

    private var publicLine: String? { login.keyID.flatMap { UserDefaults.standard.string(forKey: "public." + $0.uuidString) } }
    private func makeKey() {
        let k = SSHKeyGen.ed25519(comment: "conterm-x-ios")
        do {
            let key = try keys.add(text: k.privateKey, name: "Key \(keys.keys.count + 1)")
            UserDefaults.standard.set(k.publicLine, forKey: "public." + key.id.uuidString)
            login.keyID = key.id
            copied = false
        } catch { problem = error.localizedDescription }
    }
    private func importKey(_ u: URL) {
        let open = u.startAccessingSecurityScopedResource()
        defer { if open { u.stopAccessingSecurityScopedResource() } }
        do { login.keyID = try keys.add(text: String(contentsOf: u, encoding: .utf8), name: u.lastPathComponent).id }
        catch { problem = error.localizedDescription }
    }
}

private extension View {
    func plainTyping() -> some View { textInputAutocapitalization(.never).autocorrectionDisabled() }
}

/// Asked the first time a machine is reached over ssh.
private struct HostKeyQuestion: ViewModifier {
    @State private var trust = HostKeyTrust.shared
    @State private var here = false
    func body(content: Content) -> some View {
        content
            .alert("Is this the right machine?", isPresented: Binding(get: { here && trust.pending != nil }, set: { _ in }), presenting: trust.pending) { r in
                Button("Trust") { trust.resolve(r, trust: true) }
                Button("Cancel", role: .cancel) { trust.resolve(r, trust: false) }
            } message: { r in
                Text("This is the first connection to \(r.address.hostname). Its key is:\n\(r.fingerprint)")
            }
            .onAppear { here = true }.onDisappear { here = false }
    }
}
extension View { func hostKeyQuestion() -> some View { modifier(HostKeyQuestion()) } }

struct SettingsView: View {
    @State private var tailnet = Tailnet.shared
    @AppStorage(TextSize.key) private var size = 0
    @AppStorage(Look.key) private var look = Look.dark
    @Environment(\.dismiss) private var dismiss
    @State private var keys = KeyLibrary.shared
    @State private var welcoming = false

    var body: some View {
        NavigationStack {
            Form {
                TailscaleSettings(tailnet: tailnet)
                Group {
                    Section {
                        NavigationLink { MachineList(fleet: .shared) } label: { LabeledContent("Machines", value: "\(Fleet.shared.machines.count)") }
                        NavigationLink { TransferList(transfers: .shared) } label: { Text("Transfers") }
                    }
                    AlertSettings()
                    Section {
                        Picker("Appearance", selection: $look) { ForEach(Look.allCases) { Text($0.title).tag($0) } }
                    } header: { Text("Look").modifier(Headed()) }
                    Section {
                        TerminalSample(step: size)
                        Stepper("Text Size", value: $size, in: TextSize.range)
                    } footer: { Text("For sessions you open from now on.") }
                    if !keys.keys.isEmpty {
                        Section {
                            ForEach(keys.keys) { k in LabeledContent(k.name, value: k.format.label) }
                                .onDelete { $0.map { keys.keys[$0] }.forEach(keys.delete) }
                        } header: { Text("SSH Keys").modifier(Headed()) }
                    }
                    Section {
                        Button("Show the Welcome Again") { welcoming = true }
                        NavigationLink("Licences") { NoticesView() }
                        Wordmark(height: 40).frame(maxWidth: .infinity).padding(.vertical, 8)
                        LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    } footer: { Text("Terminal by Ghostty. SSH by libssh2 and OpenSSL. Tailscale’s own library, under its BSD licence; this app isn’t made by Tailscale.") }
                }
                .listRowBackground(RowFill())
            }
            .modifier(Grouped())
            .moves(with: tailnet.phase)
            .fullScreenCover(isPresented: $welcoming) { WelcomeView(.init(fleet: .shared, tailnet: tailnet)) { welcoming = false } }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } } }
        }
    }
}
