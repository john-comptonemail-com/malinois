//
//  Item290MediaLimitTests.swift
//  MalinoisTests
//
//  Which photos and clips go first at the size limit: what iCloud has, then what is only here, each the oldest first, and last of all the latest armed session's first files.
//  Until 1.18 the files of a long handling went before all others, those of the same night too. The rules alone, on made-up logs; the store asks them once its own order
//  gives way. Written before the rules, red at that commit against stand-ins.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290MediaLimitTests: XCTestCase {
    private let mb: Int64 = 1_000_000

    // MARK: - The order

    /// A newer file that iCloud has goes before an older one that is only here; and of each kind the oldest first.
    func testFilesThatICloudHasGoFirst() {
        let log = [event(.synced), event(), event(.synced), event()]
        XCTAssertEqual(removed(log, over: 10), [log[2].id], "the older one that iCloud has")
        XCTAssertEqual(removed(log, over: 20), [log[2].id, log[0].id], "then the newer")
        XCTAssertEqual(removed(log, over: 30), [log[2].id, log[0].id, log[3].id], "then the oldest that is only here")
    }

    /// A long handling's files go by their age, like any other's: its own record's opening clip and its later photos. A newest one stays, and an older photo of
    /// a single touch goes.
    func testAHandlingsFilesGoByTheirAge() {
        let photos = [event { $0.sustainedCount = 1 }, event { $0.sustainedCount = 1 }], opening = event { $0.sustainedCount = 14 }
        let log = photos + [opening, event(), event()]
        XCTAssertEqual(removed(log, over: 20), [log[4].id, log[3].id], "the two touches from before it")
        XCTAssertEqual(removed(log, over: 30), [log[4].id, log[3].id, opening.id], "then its opening clip")
    }

    /// Another device's downloaded photo is one that iCloud has.
    func testADownloadGoesWithWhatICloudHas() {
        let download = event(.synced) { $0.sourceDevice = "Desk iPhone" }
        XCTAssertEqual(removed([download, event(), event()], over: 10), [download.id])
    }

    /// Another device's downloaded clip of which iCloud is known to have no copy any more is only here, though its record is synced: it goes after what can be
    /// downloaded again. Red: it went first, the last copy anywhere.
    func testADownloadThatICloudNoLongerHasGoesLikeAFileThatIsOnlyHere() {
        let last = event(.synced) { ($0.sourceDevice, $0.mediaDiscarded) = ("Desk iPhone", true) }
        let log = [event(.synced), last]
        XCTAssertEqual(removed(log, over: 10), [log[0].id])
        XCTAssertEqual(removed(log, over: 20), [log[0].id, last.id], "the limit holds")
    }

    /// A file that stays on this iPhone for good is only here, though its event's record is synced: past its armed session's allowance none is uploaded.
    func testAFileThatStaysHereIsNotInICloud() {
        let stays = event(.synced) { $0.filesStayOnThisPhone = true }
        let log = [event(.synced), stays]
        XCTAssertEqual(removed(log, over: 10), [log[0].id])
        XCTAssertEqual(EventStore.mediaToRemove(from: rows(log), budget: 0).notInICloud, [stays.id], "its event has to say that it is gone")
    }

    /// The mark that the right PIN leaves changes nothing, and nor does a clock that was set back: the place in the log decides.
    func testNeitherTheRightPINNorTheClockChangesTheOrder() {
        let marked = event { $0.ownerAttributed = true }, others = [event(), event()]
        XCTAssertEqual(removed([marked] + others, over: 10), [others[1].id], "marked, and the newest: it stays")
        XCTAssertEqual(removed(others + [marked], over: 10), [marked.id], "marked, and the oldest: it goes")
        let log = [event(at: -9_000), event(at: 60), event(at: 0)]   // the newest was made with the clock set back
        XCTAssertEqual(removed(log, over: 10), [log[2].id], "the oldest by its place")
    }

    // MARK: - The first files of the latest armed session

    /// One session alone is over the limit: its start and its end stay, and its middle goes, the oldest first.
    func testTheFirstFilesOfTheSessionGoLast() {
        let armed = armedEntry(), session = (0..<6).map { _ in event(in: armed) }
        let log = Array(session.reversed()) + [armed]   // session[0] is its first
        let rows = EventStore.mediaRows(of: log, bytes: sizes(log), firstBytes: 20 * mb)
        XCTAssertEqual(rows.filter(\.isAmongTheFirst).map(\.id), [session[1].id, session[0].id])
        XCTAssertEqual(EventStore.mediaToRemove(from: rows, budget: 40 * mb).removed, [session[2].id, session[3].id])
    }

    /// They stay though iCloud has them: older files that are nowhere else go in their place. On a full iPhone nothing can be downloaded again.
    func testTheFirstFilesStayThoughICloudHasThem() {
        let armed = armedEntry(), first = event(.synced, in: armed), later = event(.synced, in: armed), old = event()
        let log = [later, first, armed, old]
        let rows = EventStore.mediaRows(of: log, bytes: sizes(log), firstBytes: 10 * mb)
        XCTAssertEqual(EventStore.mediaToRemove(from: rows, budget: 20 * mb).removed, [later.id])
        XCTAssertEqual(EventStore.mediaToRemove(from: rows, budget: 10 * mb).removed, [later.id, old.id])
    }

    /// The event whose file crosses the line is in, whole, and the next is out. An event without a file has a place and takes no room.
    func testTheFirstFilesEndAtTheirLimit() {
        let armed = armedEntry(), session = (0..<5).map { _ in event(in: armed) }
        let log = Array(session.reversed()) + [armed]
        var bytes = sizes(log)
        bytes[session[1].id] = 0
        func first(_ limit: Int64) -> [UUID] { EventStore.mediaRows(of: log, bytes: bytes, firstBytes: limit).filter(\.isAmongTheFirst).map(\.id).reversed() }
        XCTAssertEqual(first(10 * mb), [session[0].id], "reached exactly")
        XCTAssertEqual(first(15 * mb), [session[0].id, session[1].id, session[2].id], "crossed by the third")
        XCTAssertEqual(EventStore.firstFilesBytes(), 200 * mb)
    }

    /// Of a session with more than fifty events the first fifty alone can be spared, however small their files are.
    func testTheFirstFilesAreThoseOfFiftyEvents() {
        let armed = armedEntry(), session = (0..<53).map { _ in event(in: armed) }
        XCTAssertEqual(EventStore.firstOfTheLatestSession(Array(session.reversed()) + [armed]), session.prefix(50).map(\.id), "the oldest first")
    }

    /// The latest session's stay after its disarm, and no other's do: from the next arming on they go by their age.
    func testTheNextArmingEndsIt() {
        let armed = armedEntry(), first = event(in: armed), disarmed = entry("disarmed", in: armed)
        XCTAssertEqual(EventStore.firstOfTheLatestSession([disarmed, first, armed]), [first.id], "disarmed")
        XCTAssertEqual(EventStore.firstOfTheLatestSession([armedEntry(), disarmed, first, armed]), [], "armed again")
        var copy = armedEntry()
        copy.sourceDevice = "Desk iPhone"
        XCTAssertEqual(EventStore.firstOfTheLatestSession([copy, disarmed, first, armed]), [first.id], "another device's arm is none of this iPhone's")
        XCTAssertEqual(EventStore.firstOfTheLatestSession([first]), [], "no arm in the log")
    }

    /// A long session's "Monitoring armed" has left a full log: its "disarmed" names the session as well, and the first files stay. A newer arming decides, also one with no
    /// event yet. Red: no arming in the log, and no first files.
    func testADisarmNamesTheSessionWhoseArmingIsGone() {
        let armed = armedEntry(), first = event(in: armed), disarmed = entry("disarmed", in: armed)
        XCTAssertEqual(EventStore.firstOfTheLatestSession([disarmed, first]), [first.id])
        XCTAssertEqual(EventStore.firstOfTheLatestSession([armedEntry(), disarmed, first]), [], "armed again, and nothing has happened yet")
        var copy = disarmed
        copy.sourceDevice = "Desk iPhone"
        XCTAssertEqual(EventStore.firstOfTheLatestSession([copy, first]), [], "another device's")
        var ofNone = disarmed, nobodys = first
        (ofNone.armedSession, nobodys.armedSession) = (Event.noArmedSession, Event.noArmedSession)
        XCTAssertEqual(EventStore.firstOfTheLatestSession([ofNone, nobodys]), [], "it names no session")
    }

    /// A noise that persists and that nothing joined has none of the places, as at the event limit: a machine beside the phone would have them all. Joined, it has one.
    func testANoiseThatPersistsHasNoPlaceAmongTheFirst() {
        let armed = armedEntry(), noise = event(in: armed, sensors: [.audio]) { $0.persistentNoise = true }, visit = event(in: armed)
        XCTAssertEqual(EventStore.firstOfTheLatestSession([visit, noise, armed]), [visit.id])
        var joined = noise
        joined.triggeredSensors = [.audio, .touch]
        XCTAssertEqual(EventStore.firstOfTheLatestSession([visit, joined, armed]), [joined.id, visit.id])
    }

    /// Where only first files are left the limit holds all the same, the oldest of them first.
    func testTheLimitHoldsWhereOnlyFirstFilesAreLeft() {
        let armed = armedEntry(), session = (0..<3).map { _ in event(in: armed) }
        let rows = EventStore.mediaRows(of: Array(session.reversed()) + [armed], bytes: sizes(session))
        XCTAssertTrue(session.allSatisfy { event in rows.contains { $0.id == event.id && $0.isAmongTheFirst } }, "a control")
        XCTAssertEqual(EventStore.mediaToRemove(from: rows, budget: 20 * mb).removed, [session[0].id])
    }

    // MARK: - What is counted

    /// A file whose upload runs is neither counted nor taken, and Vision's stills are counted and never taken.
    func testWhatIsCountedAndWhatIsTaken() {
        let log = [event(.synced), event(.synced)], rows = rows(log)
        XCTAssertEqual(EventStore.mediaToRemove(from: rows, budget: 10 * mb, uploading: [log[1].id]).removed, [], "ten without it")
        XCTAssertEqual(EventStore.mediaToRemove(from: rows, budget: 5 * mb, uploading: [log[1].id]).removed, [log[0].id])
        XCTAssertEqual(EventStore.mediaToRemove(from: rows, budget: 20 * mb).removed, [], "just full")
        XCTAssertEqual(EventStore.mediaToRemove(from: rows, budget: 20 * mb, stillBytes: 1).removed, [log[1].id])
        XCTAssertEqual(EventStore.mediaToRemove(from: rows, budget: 0, stillBytes: 5 * mb).removed, [log[0].id, log[1].id], "and no more")
        XCTAssertEqual(EventStore.mediaToRemove(from: rows, budget: 0).notInICloud, [], "iCloud has both")
    }

    // MARK: - Helpers

    private func event(_ state: CloudSyncState = .localOnly, in session: Event? = nil, sensors: [SensorType] = [.motion], at seconds: TimeInterval = 0,
                       _ change: (inout Event) -> Void = { _ in }) -> Event {
        let at = Date(timeIntervalSince1970: 1_793_000_000 + seconds)
        var event = Event(startDate: at, endDate: at, triggeredSensors: sensors, cloudSyncState: state)
        event.armedSession = session?.id.uuidString
        change(&event)
        return event
    }

    private func entry(_ kind: String, in session: Event? = nil) -> Event {
        let at = Date(timeIntervalSince1970: 1_793_000_000)
        var entry = Event(startDate: at, endDate: at, triggeredSensors: [], stateChange: kind)
        entry.armedSession = session?.id.uuidString
        return entry
    }

    private func armedEntry() -> Event { entry("armed") }

    /// Ten megabytes for each incident.
    private func sizes(_ events: [Event]) -> [UUID: Int64] { Dictionary(uniqueKeysWithValues: events.filter { $0.stateChange == nil }.map { ($0.id, 10 * mb) }) }

    private func rows(_ log: [Event]) -> [EventStore.MediaRow] { EventStore.mediaRows(of: log, bytes: sizes(log)) }

    /// Whose files go where `log`, newest first, is so many megabytes over the limit.
    private func removed(_ log: [Event], over: Int64) -> Set<UUID> {
        let rows = rows(log)
        return EventStore.mediaToRemove(from: rows, budget: rows.reduce(0) { $0 + $1.bytes } - over * mb).removed
    }
}
