import BackgroundTasks
import Observation
import UIKit
import UserNotifications
#if canImport(ActivityKit) && !targetEnvironment(macCatalyst)
import ActivityKit
#endif

/// Tells the user what agents do while another app is in front: with
/// notifications, and a Live Activity.
///
/// iOS stops an app soon after it is left and nothing outside can wake it, so
/// this lasts for that short time and whenever iOS refreshes the app. A Live
/// Activity that is no longer kept says when it was last true.
@MainActor @Observable
final class Watcher {
    static let shared = Watcher()
    static let alertsKey = "alerts", liveKey = "live"
    nonisolated static let refreshTask = "app.conterm-x.refresh"
    private static let knownKey = "known"

    /// From a notification, for the root view to open.
    var asked: SessionRef?
    /// Nil until iOS has said.
    private(set) var permission: UNAuthorizationStatus?
    private(set) var liveAllowed = true
    /// The session on the screen.
    @ObservationIgnored var shown: SessionRef? { didSet { if let shown { looked(at: shown) } } }

    @ObservationIgnored private let fleet = Fleet.shared
    @ObservationIgnored private var watch: Watch
    @ObservationIgnored private var isActive = false
    /// Machines not heard from since the app was last stopped.
    @ObservationIgnored private var gaps: Set<UUID> = []
    @ObservationIgnored private var lingering: Task<Void, Never>?
    @ObservationIgnored private var time = UIBackgroundTaskIdentifier.invalid
    @ObservationIgnored private var started = false
    @ObservationIgnored private let answers = Answers()
    @ObservationIgnored private let live = LiveShow()

    private init() {
        watch = UserDefaults.standard.data(forKey: Self.knownKey).flatMap { try? JSONDecoder().decode(Watch.self, from: $0) } ?? .init()
        UserDefaults.standard.register(defaults: [Self.alertsKey: true, Self.liveKey: true])
    }
    private var alerts: Bool { UserDefaults.standard.bool(forKey: Self.alertsKey) }
    private var isLiveOn: Bool { UserDefaults.standard.bool(forKey: Self.liveKey) }

    func start() {
        guard !started else { return }
        started = true
        UNUserNotificationCenter.current().delegate = answers
        gaps = Set(fleet.machines.map(\.id))
        observe()
    }

    private func observe() {
        withObservationTracking {
            for m in fleet.machines { _ = m.revision; _ = m.state }
        } onChange: {
            Task { @MainActor [weak self] in
                // Events come in bursts.
                try? await Task.sleep(for: .milliseconds(250))
                self?.look(); self?.observe()
            }
        }
    }

    // MARK: Looking

    private func look() {
        var news: [Watch.News] = []
        let old = watch
        watch.forget(besides: Set(fleet.machines.map(\.id)))
        for m in fleet.machines where m.state == .ready {
            let now = Dictionary(m.sessions.map { ($0.id, Fleet.Group($0.agent)) }, uniquingKeysWith: { $1 })
            let gap = gaps.remove(m.id) != nil
            let new = watch.take(now, on: m.id, at: .now, afterGap: gap)
            // Back in the app, the list says what happened meanwhile.
            if !(gap && isActive) { news += new }
        }
        if watch != old { keep() }
        if watch.isBusy, isActive, alerts, permission == .notDetermined { Task { await askPermission() } }
        // The list, or the session itself, already shows it.
        for n in news where !isActive || (shown != nil && shown != n.ref) { tell(n) }
        showLive()
    }
    private func keep() { UserDefaults.standard.set(try? JSONEncoder().encode(watch), forKey: Self.knownKey) }

    private func looked(at r: SessionRef) {
        Task { await Self.takeBack(Self.id(r)) }
        let old = watch
        watch.saw(r)
        if watch != old { keep(); showLive() }
    }

    // MARK: Notifications

    private static func id(_ r: SessionRef) -> String { r.machine.uuidString + " " + r.session }

    /// All that a session has said.
    private nonisolated static func takeBack(_ thread: String) async {
        let c = UNUserNotificationCenter.current()
        c.removeDeliveredNotifications(withIdentifiers: await c.deliveredNotifications().filter { $0.request.content.threadIdentifier == thread }.map(\.request.identifier))
    }

    private func tell(_ n: Watch.News) {
        guard alerts, let m = fleet[n.ref.machine], let s = m.sessions.first(where: { $0.id == n.ref.session }) else { return }
        let c = UNMutableNotificationContent()
        c.title = m.name(of: s)
        if fleet.machines.count > 1 { c.subtitle = m.machine.name }
        c.body = n.phase == .waiting ? String(localized: "Waiting for you") : String(localized: "Done")
        c.sound = .default
        c.threadIdentifier = Self.id(n.ref)
        c.userInfo = ["url": LiveLink.url(machine: n.ref.machine, session: n.ref.session).absoluteString]
        // The same name: what a session says replaces what it said before.
        UNUserNotificationCenter.current().add(.init(identifier: Self.id(n.ref), content: c, trigger: nil))
    }

    /// A block has something to tell the user.
    func noticed(_ e: Cx.Event, on m: MachineModel) {
        guard started, alerts, let title = e.data?["title"]?.text, let session = e.session else { return }
        let r = SessionRef(machine: m.id, session: session), of = e.data?["pane"]?.text ?? e.block ?? ""
        guard !isActive || shown != r else { return }
        let c = UNMutableNotificationContent()
        c.title = title
        if fleet.machines.count > 1 { c.subtitle = m.machine.name }
        c.body = e.data?["text"]?.text ?? ""
        // Only what they have to see to is heard.
        if e.data?["asks"]?.flag == true { c.sound = .default }
        c.threadIdentifier = Self.id(r)
        c.userInfo = ["url": LiveLink.url(machine: m.id, session: session).absoluteString]
        // One of several things that its session may say.
        UNUserNotificationCenter.current().add(.init(identifier: Self.id(r) + " " + of, content: c, trigger: nil))
    }

    func askPermission() async {
        #if DEBUG
        if Staging.isStaged { return }
        #endif
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        await readPermission()
    }
    func readPermission() async {
        permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        liveAllowed = live.isAllowed
    }
    /// A switch in Settings was turned.
    func changed() {
        if alerts, permission == .notDetermined { Task { await askPermission() } }
        showLive()
    }

    // MARK: The Live Activity

    private func state(asOf: Date? = nil) -> LiveState {
        let all: [LiveState.Row] = watch.order(at: .now).compactMap { r, k in
            guard let m = fleet[r.machine], let s = m.sessions.first(where: { $0.id == r.session }) else { return nil }
            let pane = s.panes.compactMap(m.info).first { $0.agent == s.agent }
            let icon = switch Program.icon(pane) { case .mark(let n): n; case .symbol(let n): n }
            // An update may be 4 KB in all.
            return .init(id: r.session, machine: r.machine, name: String(m.name(of: s).prefix(80)), place: fleet.machines.count > 1 ? String(m.machine.name.prefix(40)) : nil,
                         icon: icon, phase: k.phase, since: k.since)
        }
        return .init(rows: Array(all.prefix(3)), more: max(0, all.count - 3), asOf: asOf)
    }

    private func showLive(asOf: Date? = nil) {
        guard started else { return }
        let s = state(asOf: asOf)
        if !isLiveOn { live.end(nil) }
        else if s.rows.contains(where: { $0.phase != .done }) { live.show(s, mayStart: isActive) }
        // Known from before, but its machine hasn't answered yet.
        else if watch.isBusy { return }
        else { live.end(isActive || s.rows.isEmpty ? nil : s) }
    }

    // MARK: Coming and going

    func cameBack() {
        lingering?.cancel(); lingering = nil
        isActive = true
        if !fleet.isActive { gaps = Set(fleet.machines.map(\.id)) }
        fleet.comeBack()
        giveBack()
        Task { await readPermission(); look() }
    }

    func left() {
        guard isActive else { return }
        isActive = false
        guard started, watch.isBusy, alerts || isLiveOn else { return fleet.setActive(false) }
        time = UIApplication.shared.beginBackgroundTask(withName: "agents") { [weak self] in
            MainActor.assumeIsolated { self?.lingering?.cancel(); self?.fleet.setActive(false); self?.giveBack() }
        }
        showLive()
        lingering = Task {
            while watch.isBusy, UIApplication.shared.backgroundTimeRemaining > 6 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
            await stop()
            if !Task.isCancelled { giveBack() }
        }
    }
    private func giveBack() {
        guard time != .invalid else { return }
        UIApplication.shared.endBackgroundTask(time)
        time = .invalid
    }

    /// The last the app can say before iOS stops it.
    private func stop() async {
        if watch.isBusy {
            showLive(asOf: .now)
            let r = BGAppRefreshTaskRequest(identifier: Self.refreshTask)
            r.earliestBeginDate = .now.addingTimeInterval(5 * 60)
            try? BGTaskScheduler.shared.submit(r)
        }
        await live.settled()
        if !isActive { fleet.setActive(false) }
    }

    /// iOS lets the app run for a moment, at a time of its choosing.
    func refresh() async {
        start()
        guard !isActive, !fleet.isActive else { return }
        gaps = Set(fleet.machines.map(\.id))
        fleet.setActive(true)
        for _ in 0..<80 where !Task.isCancelled && !isActive {
            if fleet.machines.allSatisfy({ if case .connecting = $0.state { false } else { true } }) { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        guard !isActive else { return }
        look()
        await stop()
    }
}

/// What the user does with a notification.
private final class Answers: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }
    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        guard let s = r.notification.request.content.userInfo["url"] as? String, let (m, id) = URL(string: s).flatMap(LiveLink.read) else { return }
        await MainActor.run { Watcher.shared.asked = .init(machine: m, session: id) }
    }
}

/// The one Live Activity. Its calls take time, and are made in their order.
@MainActor
private final class LiveShow {
    #if canImport(ActivityKit) && !targetEnvironment(macCatalyst)
    private var last: Task<Void, Never>?
    private var shown: LiveState?
    /// Swiped away: it stays away until there is something else to show.
    private var dismissed: Set<String> = []
    private var current: Activity<LiveAttributes>? { Activity<LiveAttributes>.activities.first { $0.activityState == .active || $0.activityState == .stale } }
    var isAllowed: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    func show(_ s: LiveState, mayStart: Bool) {
        let ids = Set(s.rows.filter { $0.phase != .done }.map(\.id))
        // Without the app nobody corrects it, and it says so after a while.
        let content = ActivityContent(state: s, staleDate: .now.addingTimeInterval(s.asOf == nil ? 180 : 8 * 3600), relevanceScore: s.rows.first?.phase == .waiting ? 100 : 50)
        if let id = current?.id {
            defer { shown = s }
            // Going to the background renews the date, even with nothing new.
            guard s != shown || !mayStart else { return }
            then { await Self.find(id)?.update(content) }
        } else if mayStart, isAllowed {
            if shown != nil { dismissed = Set(shown!.rows.map(\.id)); shown = nil }
            guard !ids.isSubset(of: dismissed) else { return }
            if (try? Activity.request(attributes: LiveAttributes(), content: content)) != nil { shown = s; dismissed = [] }
        }
    }
    /// With a last state it stays on the Lock Screen for a quarter of an hour.
    func end(_ s: LiveState?) {
        shown = nil; dismissed = []
        let ids = Activity<LiveAttributes>.activities.filter { $0.activityState != .ended || s == nil }.map(\.id)
        guard !ids.isEmpty else { return }
        then {
            for id in ids {
                await Self.find(id)?.end(s.map { .init(state: $0, staleDate: nil) }, dismissalPolicy: s == nil ? .immediate : .after(.now.addingTimeInterval(900)))
            }
        }
    }
    func settled() async { await last?.value }

    private nonisolated static func find(_ id: String) -> Activity<LiveAttributes>? { Activity<LiveAttributes>.activities.first { $0.id == id } }
    private func then(_ f: @escaping @Sendable () async -> Void) {
        let before = last
        last = Task.detached { await before?.value; await f() }
    }
    #else
    let isAllowed = false
    func show(_ s: LiveState, mayStart: Bool) {}
    func end(_ s: LiveState?) {}
    func settled() async {}
    #endif
}
