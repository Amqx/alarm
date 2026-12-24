import AVFoundation
import Foundation
import Testing
@testable import ChallengeAlarm

@MainActor private final class Fakes: StateStoring, SystemAlarms, Ringing, AwakeNotifying {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var saved = AppState()
    var isAuthorized = true
    var isAllowed = true
    var scheduleFails = false
    /// How many one-off alarms fit before scheduling fails.
    var oneOffLimit = Int.max
    var regular: Set<UUID> = []
    var oneOffs: [UUID: Date] = [:]
    var alerting: Set<UUID> = []
    var isRinging = false
    var ringtone: Ringtone?
    var oneOffRingtone: Ringtone?
    var notifiedAt: Date?
    var notifiedDeadline: Date?

    struct Failure: Error {}

    func load() -> AppState { saved }
    func save(_ state: AppState) { saved = state }

    func requestAuthorization() async -> Bool { isAuthorized }
    func schedule(_ alarm: AlarmItem) async throws {
        await Task.yield()
        if scheduleFails { throw Failure() }
        regular.insert(alarm.id)
    }
    func scheduleOnce(id: UUID, at date: Date, for alarm: AlarmItem) async throws {
        await Task.yield()
        if scheduleFails || oneOffs.count >= oneOffLimit { throw Failure() }
        oneOffs[id] = date
        oneOffRingtone = alarm.ringtone
    }
    func silence(_ id: UUID) { alerting.remove(id) }
    func cancel(_ id: UUID) {
        alerting.remove(id)
        regular.remove(id)
        oneOffs[id] = nil
    }
    func scheduledIDs() -> Set<UUID>? { regular.union(oneOffs.keys) }
    func alertingIDs() -> Set<UUID> { alerting }

    func start(_ ringtone: Ringtone) {
        isRinging = true
        self.ringtone = ringtone
    }
    func stop() { isRinging = false }

    func schedule(opensAt: Date, deadline: Date) async {
        notifiedAt = opensAt
        notifiedDeadline = deadline
    }
    func cancel() {
        notifiedAt = nil
        notifiedDeadline = nil
    }
}

@MainActor struct AlarmCoordinatorTests {
    private let fakes = Fakes()
    private let coordinator: AlarmCoordinator
    private let alarm = AlarmItem(
        weekdays: [.monday], awakeCheck: .init(isEnabled: true, delayMinutes: 5, windowMinutes: 2)
    )

    init() { coordinator = Self.make(fakes) }

    private static func make(_ fakes: Fakes) -> AlarmCoordinator {
        AlarmCoordinator(store: fakes, system: fakes, ringer: fakes, notifier: fakes, now: { fakes.now })
    }

    private func fire(_ alarm: AlarmItem) async {
        await coordinator.save(alarm)
        fakes.alerting = [alarm.id]
        await coordinator.alarmFired(alarm.id)
    }

    private func seconds(_ value: TimeInterval) -> Date { fakes.now.addingTimeInterval(value) }

    private var backstopTimes: [Date] { times(coordinator.state.backstop?.ids) }
    private var guardTimes: [Date] { times(coordinator.state.guards?.ids) }
    private func times(_ ids: [UUID]?) -> [Date] { (ids ?? []).compactMap { fakes.oneOffs[$0] }.sorted() }

    /// Every one-off system alarm must be one the coordinator knows of, and the reverse.
    private func expectNoStrays() {
        let state = coordinator.state
        #expect(Set(fakes.oneOffs.keys) == Set((state.backstop?.ids ?? []) + (state.guards?.ids ?? [])))
    }

    private func guards(after date: Date) -> [Date] {
        (1...AlarmCoordinator.Timing.guardCount).map {
            date.addingTimeInterval(Double($0) * AlarmCoordinator.Timing.guardInterval)
        }
    }

    /// When a full backstop rings if its first alarm is `start` seconds away.
    private func chain(from start: TimeInterval) -> [Date] {
        (0..<AlarmCoordinator.Timing.backstopCount).map {
            seconds(start + Double($0) * AlarmCoordinator.Timing.backstopInterval)
        }
    }

    @Test func stoppingTheSystemAlertKeepsRingingAndArmsABackstop() async {
        await fire(alarm)
        #expect(coordinator.session?.isRinging == true)
        #expect(fakes.isRinging)
        #expect(fakes.alerting.isEmpty)
        #expect(backstopTimes == chain(from: 30))
    }

    @Test func theChosenRingtoneIsUsedInTheAppAndForTheBackstop() async {
        var alarm = alarm
        alarm.ringtone = .siren
        await fire(alarm)
        #expect(fakes.ringtone == .siren)
        #expect(fakes.oneOffRingtone == .siren)
    }

    @Test func deletingARingtoneMovesItsAlarmsToTheClassicOne() async {
        let song = Ringtone(rawValue: "My song")
        var alarm = alarm
        alarm.ringtone = song
        await coordinator.save(alarm)
        await coordinator.save(AlarmItem(ringtone: .siren))
        coordinator.quickSettings.template.ringtone = song
        await coordinator.stopUsing(song)
        #expect(Set(coordinator.alarms.map(\.ringtone)) == [.classic, .siren])
        #expect(coordinator.quickSettings.template.ringtone == .classic)
        #expect(fakes.regular.count == 2)
    }

    @Test func backstopRingsAgainEvenAfterTheAppIsKilled() async throws {
        await fire(alarm)
        let relaunched = Self.make(fakes)
        fakes.isRinging = false
        fakes.now += 30
        let backstop = try #require(coordinator.state.backstop?.id)
        await relaunched.alarmFired(backstop)
        #expect(relaunched.session?.isRinging == true)
        #expect(fakes.isRinging)
        #expect(fakes.oneOffs.values.sorted() == chain(from: 30))
    }

    /// iOS may not run the app when an alert is dismissed, so nothing can re-arm then.
    @Test func dismissingABackstopWithoutRunningTheAppLeavesMoreToCome() async throws {
        await fire(alarm)
        await coordinator.appEnteredBackground()
        let first = try #require(coordinator.state.backstop?.id)
        fakes.now += 20
        fakes.oneOffs[first] = nil
        #expect(backstopTimes.first == seconds(60))
        #expect(backstopTimes.count == AlarmCoordinator.Timing.backstopCount - 1)

        let relaunched = Self.make(fakes)
        await relaunched.appBecameActive()
        #expect(relaunched.session?.isRinging == true)
        #expect(fakes.oneOffs.values.sorted() == chain(from: 90))
    }

    @Test func reachingTheAlarmLimitKeepsAShorterBackstop() async {
        fakes.oneOffLimit = 3
        await fire(alarm)
        #expect(backstopTimes == Array(chain(from: 30).prefix(3)))
        await coordinator.challengeTouched()
        #expect(backstopTimes == Array(chain(from: 90).prefix(3)))
        #expect(coordinator.errorMessage == nil)
        expectNoStrays()
    }

    @Test func solvingClearsTheWholeBackstop() async {
        var alarm = alarm
        alarm.awakeCheck.isEnabled = false
        await fire(alarm)
        await coordinator.appEnteredBackground()
        await coordinator.appBecameActive()
        await coordinator.challengeSolved()
        #expect(coordinator.state.backstop == nil)
        expectNoStrays()
    }

    @Test func stateSavedWithASingleBackstopStillLoads() throws {
        let json = Data(#"{"id":"\#(UUID().uuidString)","date":0}"#.utf8)
        let backstop = try JSONDecoder().decode(AppState.Backstop.self, from: json)
        #expect(backstop.ids == [backstop.id])
    }

    @Test func dismissingTheFirstAlertStillLeadsToTheChallenge() async throws {
        await coordinator.addQuickAlarm(minutes: 5)
        let quick = try #require(coordinator.quickAlarms.first)
        #expect(guardTimes == guards(after: seconds(5 * 60)))

        // iOS dropped the dismissed alarm without running the app; then a guard rings.
        fakes.now += 6 * 60
        fakes.regular = []
        let first = try #require(coordinator.state.guards?.ids.first)
        fakes.alerting = [first]
        let relaunched = Self.make(fakes)
        await relaunched.alarmFired(first)
        #expect(relaunched.session?.alarm == quick)
        #expect(relaunched.quickAlarms.isEmpty)
        #expect(relaunched.state.guards == nil)
        #expect(fakes.alerting.isEmpty)
        #expect(fakes.oneOffs.values.sorted() == chain(from: 30))
    }

    @Test func aGuardAlsoSilencesTheAlarmItFollows() async throws {
        await coordinator.save(alarm)
        let first = try #require(coordinator.state.guards?.ids.first)
        fakes.alerting = [alarm.id, first]
        await coordinator.alarmFired(first)
        #expect(fakes.alerting.isEmpty)
        #expect(fakes.regular == [alarm.id])
    }

    @Test func openingTheAppAfterDismissingTheAlarmStartsTheChallenge() async {
        await coordinator.addQuickAlarm(minutes: 5)
        fakes.regular = []
        fakes.now += 5 * 60 + 10
        await coordinator.appBecameActive()
        #expect(coordinator.session?.isRinging == true)
        #expect(coordinator.quickAlarms.isEmpty)
        #expect(backstopTimes == chain(from: 90))
        expectNoStrays()
    }

    @Test func openingTheAppBeforeTheAlarmStartsNothing() async {
        await coordinator.addQuickAlarm(minutes: 5)
        fakes.now += 4 * 60
        await coordinator.appBecameActive()
        #expect(coordinator.session == nil)
        #expect(guardTimes == guards(after: seconds(60)))
    }

    @Test func guardsFollowTheNextAlarmDue() async throws {
        await coordinator.addQuickAlarm(minutes: 20)
        await coordinator.addQuickAlarm(minutes: 10)
        #expect(guardTimes == guards(after: seconds(10 * 60)))

        let soonest = try #require(coordinator.quickAlarms.first)
        await coordinator.delete(soonest.id).value
        #expect(guardTimes == guards(after: seconds(20 * 60)))
        expectNoStrays()

        let last = try #require(coordinator.quickAlarms.first)
        await coordinator.setEnabled(false, for: last.id)
        #expect(coordinator.state.guards == nil)
        expectNoStrays()
    }

    @Test func finishingASessionGuardsTheNextOccurrence() async throws {
        var alarm = alarm
        alarm.awakeCheck.isEnabled = false
        await coordinator.save(alarm)
        let due = try #require(coordinator.state.guards?.date)
        fakes.now = due
        await coordinator.alarmFired(alarm.id)
        #expect(coordinator.state.guards == nil)
        await coordinator.challengeSolved()
        let next = try #require(Calendar.current.date(byAdding: .day, value: 7, to: due))
        #expect(guardTimes == guards(after: next))
    }

    @Test func overlappingEditsLeaveNoStrayGuards() async {
        async let a: Void = coordinator.save(alarm)
        async let b: Void = coordinator.addQuickAlarm(minutes: 5)
        async let c: Void = coordinator.appBecameActive()
        async let d: Void = coordinator.setEnabled(false, for: alarm.id)
        _ = await (a, b, c, d)
        await coordinator.delete(alarm.id).value
        #expect(guardTimes == guards(after: seconds(5 * 60)))
        expectNoStrays()
    }

    @Test func nextDateSkipsToTheRightDay() throws {
        let calendar = Calendar(identifier: .gregorian)
        // A Friday.
        let friday = try #require(calendar.date(from: .init(year: 2027, month: 1, day: 15, hour: 8)))
        func next(_ weekdays: Set<Locale.Weekday>, hour: Int) -> DateComponents? {
            AlarmItem(hour: hour, weekdays: weekdays).nextDate(after: friday)
                .map { calendar.dateComponents([.day, .hour], from: $0) }
        }
        #expect(next([], hour: 9) == .init(day: 15, hour: 9))
        #expect(next([], hour: 7) == .init(day: 16, hour: 7))
        #expect(next([.friday], hour: 8) == .init(day: 22, hour: 8))
        #expect(next([.monday, .sunday], hour: 7) == .init(day: 17, hour: 7))
    }

    @Test func workingOnTheChallengePostponesTheBackstop() async {
        await fire(alarm)
        fakes.now += 10
        await coordinator.challengeTouched()
        #expect(backstopTimes == chain(from: 90))
    }

    @Test func mutingIsTemporaryAndCanBeRepeated() async {
        let coordinator = AlarmCoordinator(
            store: fakes, system: fakes, ringer: fakes, notifier: fakes, now: { fakes.now }, sleep: { _ in }
        )
        await coordinator.save(alarm)
        await coordinator.alarmFired(alarm.id)
        for _ in 1...2 {
            await coordinator.mute()
            await coordinator.muteTimer?.value
            #expect(fakes.isRinging)
            #expect(coordinator.mutedUntil == nil)
        }
    }

    @Test func mutingSilencesAndKeepsTheBackstopPastTheMute() async {
        await fire(alarm)
        fakes.now += 25
        await coordinator.mute()
        #expect(!fakes.isRinging)
        #expect(coordinator.mutedUntil == seconds(30))
        #expect(backstopTimes == chain(from: 90))
        coordinator.unmute()
        #expect(fakes.isRinging)
        #expect(coordinator.mutedUntil == nil)
    }

    @Test func returningToTheAppKeepsButNeverExtendsAMute() async {
        await fire(alarm)
        await coordinator.mute()
        let end = coordinator.mutedUntil
        fakes.now += 10
        await coordinator.mute()
        await coordinator.appEnteredBackground()
        #expect(backstopTimes == chain(from: 20))
        await coordinator.appBecameActive()
        #expect(!fakes.isRinging)
        #expect(coordinator.mutedUntil == end)

        fakes.now += 20
        await coordinator.appBecameActive()
        #expect(fakes.isRinging)
        #expect(coordinator.mutedUntil == nil)
    }

    @Test func anotherAlarmEndsTheMute() async {
        await fire(alarm)
        await coordinator.mute()
        await fire(AlarmItem())
        #expect(fakes.isRinging)
        #expect(coordinator.mutedUntil == nil)
    }

    @Test func solvingWhileMutedStaysQuiet() async {
        await fire(alarm)
        await coordinator.mute()
        await coordinator.challengeSolved()
        #expect(!fakes.isRinging)
        #expect(coordinator.mutedUntil == nil)
        coordinator.unmute()
        #expect(!fakes.isRinging)
    }

    @Test func leavingTheAppBringsTheBackstopForward() async {
        await fire(alarm)
        await coordinator.challengeTouched()
        await coordinator.appEnteredBackground()
        #expect(backstopTimes == chain(from: 20))
    }

    @Test func overlappingChangesLeaveNoStrayAlarms() async {
        await fire(alarm)
        async let a: Void = coordinator.challengeTouched()
        async let b: Void = coordinator.appEnteredBackground()
        async let c: Void = coordinator.appBecameActive()
        async let d: Void = coordinator.alarmFired(alarm.id)
        _ = await (a, b, c, d)
        #expect(fakes.oneOffs.count == AlarmCoordinator.Timing.backstopCount)
        expectNoStrays()
    }

    @Test func solvingSchedulesTheAwakeCheckAndTheNextAlarm() async {
        await fire(alarm)
        await coordinator.challengeSolved()
        #expect(!fakes.isRinging)
        #expect(fakes.notifiedAt == seconds(5 * 60))
        #expect(fakes.notifiedDeadline == seconds(7 * 60))
        #expect(backstopTimes == chain(from: 7 * 60))
    }

    @Test func savingWarnsWhenTheAwakeCheckCannotBeAnnounced() async {
        fakes.isAllowed = false
        await coordinator.save(alarm)
        #expect(coordinator.liveActivitiesDenied)
        fakes.isAllowed = true
        await coordinator.save(alarm)
        #expect(!coordinator.liveActivitiesDenied)
    }

    @Test func awakeCheckOnlyCountsOnceItOpens() async {
        await fire(alarm)
        await coordinator.challengeSolved()
        await coordinator.confirmAwake()
        #expect(coordinator.session != nil)

        fakes.now += 5 * 60
        await coordinator.confirmAwake()
        #expect(coordinator.session == nil)
        #expect(fakes.notifiedAt == nil)
        #expect(coordinator.state.backstop == nil)
        expectNoStrays()
        #expect(fakes.regular == [alarm.id])
    }

    @Test func missingTheAwakeCheckRingsAgainWithAnotherChallenge() async throws {
        await fire(alarm)
        await coordinator.challengeSolved()
        fakes.now += 7 * 60
        fakes.alerting = [try #require(coordinator.state.backstop?.id)]
        await coordinator.appBecameActive()
        #expect(coordinator.session?.isRinging == true)
        #expect(fakes.isRinging)

        await coordinator.challengeSolved()
        #expect(fakes.notifiedAt == seconds(5 * 60))
    }

    @Test func confirmingAfterTheDeadlineIsTooLate() async {
        await fire(alarm)
        await coordinator.challengeSolved()
        fakes.now += 7 * 60
        await coordinator.confirmAwake()
        #expect(coordinator.session?.isRinging == true)
    }

    @Test func withoutAnAwakeCheckSolvingEndsTheSession() async {
        var alarm = alarm
        alarm.awakeCheck.isEnabled = false
        await fire(alarm)
        await coordinator.challengeSolved()
        #expect(coordinator.session == nil)
        #expect(coordinator.state.backstop == nil)
        expectNoStrays()
    }

    @Test func deletingTheAlarmDoesNotEscapeThePendingCheck() async {
        await fire(alarm)
        await coordinator.challengeSolved()
        coordinator.delete(alarm.id)
        #expect(coordinator.session != nil)
        #expect(backstopTimes == chain(from: 7 * 60))
    }

    @Test func aSecondAlarmKeepsTheStricterSettings() async {
        await fire(alarm)
        await fire(AlarmItem(mode: .typing, difficulty: .hard, awakeCheck: .init(isEnabled: false)))
        #expect(coordinator.session?.alarm.mode == .typing)
        #expect(coordinator.session?.alarm.awakeCheck == alarm.awakeCheck)
        await fire(AlarmItem(difficulty: .easy))
        #expect(coordinator.session?.alarm.difficulty == .hard)
    }

    @Test func idleBackstopIsNotSilencedByTheOpenApp() async throws {
        await fire(alarm)
        let backstop = try #require(coordinator.state.backstop?.id)
        fakes.now += 30
        fakes.alerting = [backstop]
        await coordinator.takeOver([backstop])
        #expect(fakes.alerting == [backstop])
        await coordinator.challengeTouched()
        #expect(fakes.alerting.isEmpty)
    }

    @Test func oneOffAlarmsTurnThemselvesOff() async {
        await fire(AlarmItem())
        #expect(coordinator.alarms.first?.isEnabled == false)
    }

    @Test func failedOrUnauthorizedAlarmsAreShownAsOff() async {
        fakes.scheduleFails = true
        await coordinator.save(alarm)
        #expect(coordinator.alarms.first?.isEnabled == false)
        #expect(coordinator.errorMessage != nil)

        fakes.scheduleFails = false
        fakes.isAuthorized = false
        await coordinator.setEnabled(true, for: alarm.id)
        #expect(coordinator.alarms.first?.isEnabled == false)
    }

    @Test func activatingMidSaveDoesNotDisableTheAlarm() async {
        let oneOff = AlarmItem()
        async let save: Void = coordinator.save(oneOff)
        async let activate: Void = coordinator.appBecameActive()
        _ = await (save, activate)
        #expect(coordinator.alarms.first?.isEnabled == true)
        #expect(fakes.regular == [oneOff.id])
    }

    @Test func activatingRepairsMissingAndStrayAlarms() async {
        await coordinator.save(alarm)
        fakes.regular = [UUID()]
        await coordinator.appBecameActive()
        #expect(fakes.regular == [alarm.id])
    }

    @Test func quickAlarmsUseTheDefaultsAndDisappearOnceTheyRing() async throws {
        coordinator.quickSettings.template.mode = .typing
        coordinator.quickSettings.template.difficulty = .hard
        await coordinator.addQuickAlarm(minutes: 90)
        let quick = try #require(coordinator.quickAlarms.first)
        #expect(quick.firesAt == seconds(90 * 60))
        #expect(coordinator.alarms.isEmpty)
        #expect(fakes.regular == [quick.id])

        await coordinator.alarmFired(quick.id)
        #expect(coordinator.quickAlarms.isEmpty)
        #expect(coordinator.session?.isRinging == true)
        #expect(coordinator.session?.alarm.mode == .typing)
        #expect(coordinator.session?.alarm.difficulty == .hard)
    }

    @Test func quickAlarmsThatCannotBeScheduledAreNotListed() async {
        fakes.isAuthorized = false
        await coordinator.addQuickAlarm(minutes: 5)
        #expect(coordinator.quickAlarms.isEmpty)
        #expect(coordinator.errorMessage != nil)
    }

    @Test func activatingRestoresPendingQuickAlarmsAndRemovesPastOnes() async {
        await coordinator.addQuickAlarm(minutes: 5)
        fakes.regular = []
        await coordinator.appBecameActive()
        #expect(fakes.regular.count == 1)

        fakes.regular = []
        fakes.now += 5 * 60 + AlarmCoordinator.Timing.missed
        await coordinator.appBecameActive()
        #expect(coordinator.quickAlarms.isEmpty)
        #expect(coordinator.session == nil)
    }
}

struct RingtoneTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private var importer: RingtoneImporter { RingtoneImporter(folder: folder.appending(path: "Sounds")) }

    private func makeAudio(_ name: String, seconds: Double) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2,
        ])
        defer { file.close() }
        let frames = AVAudioFrameCount(seconds * 44_100)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
        buffer.frameLength = frames
        for channel in 0..<2 {
            for frame in 0..<Int(frames) {
                buffer.floatChannelData?[channel][frame] = sin(Float(frame) * 0.06) / 2
            }
        }
        try file.write(from: buffer)
        return url
    }

    /// The system ringtones are only there if scripts/copy-system-ringtones.py was run.
    @Test(arguments: Ringtone.builtIn + Ringtone.system) func everyBuiltInRingtoneIsBundled(ringtone: Ringtone) {
        #expect(ringtone.url?.lastPathComponent == ringtone.fileName)
        #expect(ringtone.playable == ringtone)
    }

    @Test func alarmsSavedBeforeRingtonesGetTheClassicOne() throws {
        let alarm = AlarmItem(label: "Work", ringtone: .siren)
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(alarm)) as? [String: Any])
        #expect(json["ringtone"] as? String == "siren")
        json["ringtone"] = nil
        let loaded = try JSONDecoder().decode(AlarmItem.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(loaded.ringtone == .classic)
        #expect(loaded.label == "Work")
    }

    @Test func missingImportsPlayTheClassicRingtone() {
        #expect(Ringtone(rawValue: "removed").playable == .classic)
    }

    @Test func ringtonesSurviveSaving() throws {
        let alarm = AlarmItem(ringtone: Ringtone(rawValue: "My song"))
        #expect(try JSONDecoder().decode(AlarmItem.self, from: JSONEncoder().encode(alarm)) == alarm)
    }

    @Test func importsAreConvertedAndCutShort() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let ringtone = try await importer.add(makeAudio("My song é.m4a", seconds: 40))
        #expect(ringtone.title == "My song é")
        #expect(importer.ringtones().count == 1)

        let file = try AVAudioFile(forReading: ringtone.importedURL(in: importer.folder))
        #expect(file.fileFormat.commonFormat == .pcmFormatInt16)
        #expect(file.length == Int64(RingtoneImporter.maxSeconds * 44_100))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 44_100))
        try file.read(into: buffer)
        let samples = UnsafeBufferPointer(start: buffer.floatChannelData?[0], count: 44_100)
        #expect(try #require(samples.max()) > 0.4)

        importer.remove(ringtone)
        #expect(importer.ringtones().isEmpty)
    }

    @Test func importsNeverReuseAName() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try makeAudio("Siren.m4a", seconds: 1)
        let first = try await importer.add(source)
        let second = try await importer.add(source)
        #expect([first.title, second.title] == ["Siren 2", "Siren 3"])
    }

    @Test func filesThatAreNotAudioAreRejected() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = folder.appending(path: "fake.mp3")
        try Data("not audio".utf8).write(to: source)
        await #expect(throws: (any Error).self) { try await importer.add(source) }
        #expect(importer.ringtones().isEmpty)
    }
}

struct DurationEntryTests {
    private func typing(_ digits: Int...) -> DurationEntry {
        digits.reduce(into: DurationEntry()) { $0.append($1) }
    }

    @Test func digitsFillInFromTheRight() {
        #expect(typing(5).totalMinutes == 5)
        #expect(typing(9, 0).totalMinutes == 90)
        #expect(typing(1, 3, 0).totalMinutes == 90)
        #expect(typing(0, 0, 7).totalMinutes == 7)
        #expect(typing(1, 0, 0, 0, 0).totalMinutes == 100 * 60)
        #expect(typing(1, 2, 3, 4, 5, 6, 7, 8) == typing(1, 2, 3, 4, 5, 6, 7))
    }

    @Test func doubleZeroNeedsRoomForBothDigits() {
        var entry = typing(8)
        entry.appendDoubleZero()
        #expect(entry.totalMinutes == 8 * 60)
        entry.appendDoubleZero()
        entry.appendDoubleZero()
        #expect(entry.totalMinutes == 80_000 * 60)
        entry.appendDoubleZero()
        #expect(entry.totalMinutes == 80_000 * 60)
        entry.deleteLast()
        #expect(entry.totalMinutes == 8_000 * 60)
    }

    @Test(arguments: QuickAlarmSettings.presetChoices) func presetsRoundTrip(minutes: Int) {
        #expect(DurationEntry(totalMinutes: minutes).totalMinutes == minutes)
    }
}
