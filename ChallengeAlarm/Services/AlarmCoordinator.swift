import AlarmKit
import Foundation
import Observation

/// Owns all alarm state and the wake-up flow:
///
///     alarm fires → ringing → challenge solved → awaiting check → confirmed
///                      ↑                               │
///                      └──────── not confirmed ────────┘
///
/// While a session is open there is always a chain of future system alarms scheduled
/// (the "backstop"). It rings unless the user makes progress, so killing the app,
/// leaving it, or sleeping through the check never ends the session. It has to be a
/// chain because iOS doesn't always run the app when an alert is dismissed, in which
/// case nothing would arm the next alarm.
///
/// Before a session, the next alarm due has a few "guards" after it for the same reason:
/// dismissing its alert might not start the session.
@MainActor @Observable final class AlarmCoordinator {
    static let shared = AlarmCoordinator(
        store: FileStateStore(), system: AlarmKitAlarms(), ringer: Ringer(), notifier: AwakeNotifier()
    )

    enum Timing {
        /// Time to unlock the phone and reach the challenge after pressing Stop.
        static let open: TimeInterval = 30
        /// Time without touching the challenge before the system alarm joins in.
        static let idle: TimeInterval = 90
        /// Time until the system alarm rings after leaving the app.
        static let left: TimeInterval = 20
        /// Longest silence from one press of Mute. Kept below `idle * 2 / 3`, so the
        /// system alarm never goes off during a mute while the challenge is open.
        static let mute: TimeInterval = 30
        /// How many alarms the backstop consists of, and the time between them. They keep
        /// ringing without any help from the app. iOS caps the alarms per app at an
        /// undocumented number, so this can't be arbitrarily large.
        static let backstopCount = 10
        static let backstopInterval: TimeInterval = 60
        /// How many guards follow the next alarm due, and the time between them.
        static let guardCount = 5
        static let guardInterval: TimeInterval = 60
        /// How long after an unanswered alarm opening the app still leads to its challenge.
        static let missed: TimeInterval = 60 * 60
    }

    private(set) var state: AppState
    private(set) var liveActivitiesDenied = false
    /// When the in-app sound comes back, or nil if it isn't muted. Deliberately not
    /// saved, so relaunching the app always rings.
    private(set) var mutedUntil: Date?
    var errorMessage: String?

    @ObservationIgnored private let store: any StateStoring
    @ObservationIgnored private let system: any SystemAlarms
    @ObservationIgnored private let ringer: any Ringing
    @ObservationIgnored private let notifier: any AwakeNotifying
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let sleep: (Duration) async throws -> Void
    @ObservationIgnored private(set) var muteTimer: Task<Void, Never>?
    @ObservationIgnored private var isActive = false
    @ObservationIgnored private var lastSync: Task<Void, Never>?
    /// Alarms part-way through `save`, which reconciling must leave alone.
    @ObservationIgnored private var saving: Set<UUID> = []
    /// The backstop alarm or guard being scheduled, not yet in `state`. Also off limits to reconciling.
    @ObservationIgnored private var arming: UUID?

    var alarms: [AlarmItem] {
        state.alarms.filter { !$0.isQuick }.sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
    }
    var quickAlarms: [AlarmItem] {
        state.alarms.filter(\.isQuick).sorted { ($0.firesAt ?? .distantPast) < ($1.firesAt ?? .distantPast) }
    }
    var quickSettings: QuickAlarmSettings {
        get { state.quickSettings }
        set { update { $0.quickSettings = newValue } }
    }
    var session: WakeSession? { state.session }

    init(
        store: any StateStoring, system: any SystemAlarms, ringer: any Ringing,
        notifier: any AwakeNotifying, now: @escaping () -> Date = { .now },
        sleep: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.store = store
        self.system = system
        self.ringer = ringer
        self.notifier = notifier
        self.now = now
        self.sleep = sleep
        state = store.load()
    }

    // MARK: Editing alarms

    func save(_ alarm: AlarmItem) async {
        await register(alarm)
        await syncSystemAlarms()
    }

    private func register(_ alarm: AlarmItem) async {
        update { state in
            if let index = state.alarms.firstIndex(where: { $0.id == alarm.id }) {
                state.alarms[index] = alarm
            } else {
                state.alarms.append(alarm)
            }
        }
        system.cancel(alarm.id)
        guard alarm.isEnabled else { return }
        saving.insert(alarm.id)
        defer { saving.remove(alarm.id) }

        guard await system.requestAuthorization() else {
            retire(alarm.id)
            let nextStep = alarm.isQuick ? "set the quick alarm again" : "turn the alarm back on"
            errorMessage = "Allow alarms for this app in Settings, then \(nextStep)."
            return
        }
        do {
            do {
                try await system.schedule(alarm)
            } catch where state.guards?.ids.isEmpty == false {
                // The guards may fill the app's quota, and an alarm matters more.
                clearGuards()
                try await system.schedule(alarm)
            }
        } catch {
            retire(alarm.id)
            errorMessage = "The alarm could not be scheduled: \(error.localizedDescription)"
            return
        }
        if alarm.awakeCheck.isEnabled {
            liveActivitiesDenied = !notifier.isAllowed
        }
    }

    func addQuickAlarm(minutes: Int) async {
        await save(state.quickSettings.alarm(at: now().addingTimeInterval(Double(minutes) * 60)))
    }

    func setEnabled(_ isEnabled: Bool, for id: UUID) async {
        guard var alarm = state.alarms.first(where: { $0.id == id }) else { return }
        alarm.isEnabled = isEnabled
        await save(alarm)
    }

    /// Returns the task that moves the guards on to the next alarm.
    @discardableResult func delete(_ id: UUID) -> Task<Void, Never> {
        system.cancel(id)
        if state.guards?.alarm.id == id { clearGuards() }
        update { $0.alarms.removeAll { $0.id == id } }
        return Task { await syncSystemAlarms() }
    }

    /// Moves everything that uses a ringtone back to the classic one, before it is deleted.
    func stopUsing(_ ringtone: Ringtone) async {
        if quickSettings.template.ringtone == ringtone { quickSettings.template.ringtone = .classic }
        for var alarm in state.alarms where alarm.ringtone == ringtone {
            alarm.ringtone = .classic
            await save(alarm)
        }
    }

    /// Turns off an alarm that won't ring any more. Quick alarms are removed instead.
    private func retire(_ id: UUID) {
        update { state in
            guard let index = state.alarms.firstIndex(where: { $0.id == id }) else { return }
            if state.alarms[index].isQuick {
                state.alarms.remove(at: index)
                return
            }
            state.alarms[index].isEnabled = false
        }
    }

    // MARK: Wake-up flow

    /// A system alarm went off and the user (or the open app) is responding to it.
    func alarmFired(_ id: UUID) async {
        // A guard stands in for the alarm it follows.
        let guarded = state.guards.flatMap { $0.ids.contains(id) ? $0.alarm : nil }
        let alarm = guarded ?? state.alarms.first { $0.id == id }
        guard alarm != nil || state.session != nil else {
            system.cancel(id)
            return
        }

        let backstopAt = now().addingTimeInterval(Timing.open)
        update { state in
            if var session = state.session {
                if let alarm { session.absorb(alarm) }
                state.session = session
            } else if let alarm {
                state.session = WakeSession(alarm: alarm, backstopAt: backstopAt)
            }
        }
        // After the session holds its copy, so the alarm is never missing from both.
        if let alarm, !alarm.repeats { retire(alarm.id) }
        clearMute()
        await ring(backstopAt: backstopAt)
        // Only once the backstop is armed is it safe to quiet the alert.
        system.silence(id)
        if let alarm { system.silence(alarm.id) }
    }

    /// Any touch or keystroke in the challenge.
    func challengeTouched() async {
        guard let session = state.session, session.isRinging,
              session.backstopAt.timeIntervalSince(now()) < Timing.idle * 2 / 3 else { return }
        await moveBackstop(to: now().addingTimeInterval(Timing.idle))
    }

    /// Quiets the alarm for a short while. The sound returns by itself.
    func mute() async {
        guard state.session?.isRinging == true, mutedUntil == nil else { return }
        mutedUntil = now().addingTimeInterval(Timing.mute)
        ringer.stop()
        muteTimer = Task { [weak self, sleep] in
            do { try await sleep(.seconds(Timing.mute)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.unmute()
        }
        await challengeTouched()
    }

    func unmute() {
        clearMute()
        if let session = state.session, session.isRinging { ringer.start(session.alarm.ringtone) }
    }

    private func clearMute() {
        muteTimer?.cancel()
        muteTimer = nil
        mutedUntil = nil
    }

    func challengeSolved() async {
        guard let session = state.session, session.isRinging else { return }
        clearMute()
        ringer.stop()
        let check = session.alarm.awakeCheck
        guard check.isEnabled else { return await endSession() }

        let opensAt = now().addingTimeInterval(Double(check.delayMinutes) * 60)
        let deadline = opensAt.addingTimeInterval(Double(check.windowMinutes) * 60)
        update { $0.session?.phase = .awaitingCheck(opensAt: opensAt, deadline: deadline) }
        // The next alarm is armed now, so it needs no code to run later.
        await moveBackstop(to: deadline)
        await notifier.schedule(opensAt: opensAt, deadline: deadline)
    }

    func confirmAwake() async {
        guard case .awaitingCheck(let opensAt, let deadline)? = state.session?.phase, now() >= opensAt else { return }
        if now() < deadline {
            await endSession()
        } else {
            await ring(backstopAt: now().addingTimeInterval(Timing.idle))
        }
    }

    private func ring(backstopAt: Date) async {
        update { $0.session?.phase = .ringing }
        notifier.cancel()
        // Briefly leaving and returning must neither cut a mute short nor extend it.
        if mutedUntil.map({ $0 <= now() }) ?? true { unmute() }
        await moveBackstop(to: backstopAt)
    }

    private func endSession() async {
        update { $0.session = nil }
        notifier.cancel()
        // This also sets guards for the next alarm.
        await syncSystemAlarms()
    }

    // MARK: App lifecycle

    /// Follows system alarms for as long as the app runs.
    func observeSystemAlarms() async {
        for await alarms in AlarmManager.shared.alarmUpdates where isActive {
            await takeOver(Set(alarms.filter { $0.state == .alerting }.map(\.id)))
        }
    }

    func appBecameActive() async {
        isActive = true
        await takeOver(system.alertingIDs())
        // The alarm went off, but its alert was dismissed without running the app.
        if state.session == nil, let missed = unansweredAlarm { await alarmFired(missed.id) }

        switch state.session?.phase {
        case .ringing:
            await ring(backstopAt: now().addingTimeInterval(Timing.idle))
        case .awaitingCheck(_, let deadline) where now() >= deadline:
            await ring(backstopAt: now().addingTimeInterval(Timing.idle))
        default:
            break
        }
        await reconcile()
    }

    func appEnteredBackground() async {
        isActive = false
        guard state.session?.isRinging == true else { return }
        await moveBackstop(to: now().addingTimeInterval(Timing.left))
    }

    /// Moves alerts that go off while the app is open straight into the challenge.
    func takeOver(_ alerting: Set<UUID>) async {
        for id in alerting {
            let isAlarm = state.alarms.contains { $0.id == id }
            // A backstop during ringing means the user went idle: let it blare
            // until they press its button or get back to the challenge.
            if !isAlarm, state.session?.isRinging == true { continue }
            await alarmFired(id)
        }
    }

    /// Brings saved alarms and system alarms back in line, e.g. after a crash.
    /// Also re-arms the backstop if the system lost it.
    private func reconcile() async {
        // Let any backstop being scheduled land first, so it isn't seen as a stray.
        await syncSystemAlarms()
        guard let scheduled = system.scheduledIDs() else { return }
        let known = Set(
            state.alarms.filter(\.isEnabled).map(\.id) + (state.backstop?.ids ?? []) + (state.guards?.ids ?? [])
        )
        for id in scheduled.subtracting(known) where id != arming {
            system.cancel(id)
        }
        for alarm in state.alarms where alarm.isEnabled && !scheduled.contains(alarm.id) && !saving.contains(alarm.id) {
            if alarm.repeats || alarm.firesAt.map({ $0 > now() }) == true {
                await save(alarm)
            } else {
                // A one-off alarm the system no longer has already went off.
                retire(alarm.id)
            }
        }
        await syncSystemAlarms()
    }

    // MARK: Backstop and guards

    private func moveBackstop(to date: Date) async {
        update { $0.session?.backstopAt = date }
        await syncSystemAlarms()
    }

    /// Makes the scheduled backstop match the session, and the guards match the next
    /// alarm. Calls run one at a time, so overlapping changes can't leave a stray alarm behind.
    private func syncSystemAlarms() async {
        let previous = lastSync
        let task = Task {
            await previous?.value
            await performBackstopSync()
            await performGuardSync()
        }
        lastSync = task
        await task.value
    }

    private func performBackstopSync() async {
        let current = state.backstop
        guard let session = state.session else {
            current?.ids.forEach(system.cancel)
            update { $0.backstop = nil }
            return
        }
        if let current, current.date == session.backstopAt, current.ids.count == Timing.backstopCount,
           system.scheduledIDs()?.isSuperset(of: current.ids) != false { return }

        let first = max(session.backstopAt, now().addingTimeInterval(2))
        var old = current?.ids ?? []
        var new: [UUID] = []
        defer { arming = nil }
        do {
            // Swap one at a time, adding before removing: there is never a gap, even if
            // the app is killed part-way, and never more than one alarm too many.
            for index in 0..<Timing.backstopCount {
                let id = UUID()
                let date = first.addingTimeInterval(Double(index) * Timing.backstopInterval)
                arming = id
                do {
                    try await system.scheduleOnce(id: id, at: date, for: session.alarm)
                } catch where index == 0 && (old.count > 1 || state.guards?.ids.isEmpty == false) {
                    // The app's quota may be full. Give up the last of the other alarms to make room.
                    if let last = state.guards?.ids.last {
                        update { _ = $0.guards?.ids.removeLast() }
                        system.cancel(last)
                    } else {
                        let last = old.removeLast()
                        update { $0.backstop?.repeatIDs = Array(old.dropFirst()) }
                        system.cancel(last)
                    }
                    try await system.scheduleOnce(id: id, at: date, for: session.alarm)
                }
                new.append(id)
                let replaced = old.isEmpty ? nil : old.removeFirst()
                let ids = new + old
                update {
                    $0.backstop = .init(id: ids[0], date: session.backstopAt, repeatIDs: Array(ids.dropFirst()))
                }
                if let replaced { system.cancel(replaced) }
                // From here the backstop does the guards' job, and may need their room.
                clearGuards()
            }
        } catch {
            // Whatever is armed stays armed. Only having no new alarm at all is worth reporting.
            if new.isEmpty {
                errorMessage = "The follow-up alarm could not be scheduled: \(error.localizedDescription)"
                return
            }
        }
        // Left over if scheduling stopped early. These would ring at outdated times.
        guard !old.isEmpty else { return }
        update { $0.backstop?.repeatIDs = Array(new.dropFirst()) }
        old.forEach(system.cancel)
    }

    /// The guarded alarm, if it went off recently and nobody answered it.
    private var unansweredAlarm: AlarmItem? {
        guard let guards = state.guards, state.alarms.contains(guards.alarm),
              guards.date <= now(), now() < guards.date.addingTimeInterval(Timing.missed) else { return nil }
        return guards.alarm
    }

    private func clearGuards() {
        guard let guards = state.guards else { return }
        update { $0.guards = nil }
        guards.ids.forEach(system.cancel)
    }

    /// Only the next alarm is guarded, to stay clear of the system's limit on alarms.
    private func performGuardSync() async {
        guard state.session == nil else { return clearGuards() }
        // Its guards are still needed, and moving on would forget it was missed.
        guard unansweredAlarm == nil else { return }

        let next = state.alarms
            .filter { $0.isEnabled && !saving.contains($0.id) }
            .compactMap { alarm in alarm.nextDate(after: now()).map { AppState.Guards(alarm: alarm, date: $0) } }
            .min { $0.date < $1.date }
        guard var next else { return clearGuards() }
        if let current = state.guards, current.alarm == next.alarm, current.date == next.date,
           current.ids.count == Timing.guardCount,
           system.scheduledIDs()?.isSuperset(of: current.ids) != false { return }

        clearGuards()
        // Saved even without any guards, because it also tells whether the alarm was missed.
        update { $0.guards = next }
        defer { arming = nil }
        for index in 1...Timing.guardCount {
            let id = UUID()
            arming = id
            do {
                try await system.scheduleOnce(
                    id: id, at: next.date.addingTimeInterval(Double(index) * Timing.guardInterval), for: next.alarm
                )
            } catch {
                // Probably the quota. The alarm itself is set, so fewer guards will do.
                return
            }
            // The alarm was answered, changed or deleted meanwhile. The next sync takes over.
            guard state.guards == next else { return system.cancel(id) }
            next.ids.append(id)
            update { $0.guards = next }
        }
    }

    private func update(_ change: (inout AppState) -> Void) {
        var next = state
        change(&next)
        guard next != state else { return }
        state = next
        store.save(next)
    }
}
