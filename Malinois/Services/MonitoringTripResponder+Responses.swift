// Trip coordination owned by MonitoringTripResponder.
import Foundation
import UIKit
import OSLog

extension MonitoringTripResponder {

    /// The flood anchor as the store holds it now, or the engine's copy if the store has lost
    /// it. The copy taken at the onset, written back whole at the next coalesced
    /// trip, erased a photo the retry after an interruption had attached to the record meanwhile, and
    /// its flood-end push was refused as older than the retry's.
    private func storedAnchor(_ held: Event) -> Event {
        eventStore.events.first { $0.id == held.id } ?? held
    }

    /// Called by sensor monitors and by the touch overlay.
    func handleTrip(_ sensor: SensorType) {
        // Test Sensors mode: record the would-trip for the UI to flash and re-arm
        // the monitor so it can fire again — never create an event.
        if host?.tripConsumeDryRun(sensor) == true { return }
        if sensor == .motion { host?.tripNoteMotion() }   // movement → not stationary
        if Self.tripwiresOfAHand.contains(sensor) { lastHandled = steadyNow }
        let itsRecord = kept(.aTripArrives).record
        if itsRecord != .none { noteThatATripCame() }
        switch itsRecord {
        case .joinsTheCapture:
            joinTheAnswer(sensor)
            return
        case .onceItIsCounted:
            break
        default:
            return
        }
        // Trips count while armed, and also during the brief calibration review —
        // the sensors are live then (see startWatching), so a tamper in that window
        // must still fire (`startAnswer` ends the review and goes covert first).
        // NOTE: detection deliberately does NOT stop during disarm PIN entry — only the
        // presentation (flash/alert) is suppressed (see the capture host's `mayFlashScreen` / respond).
        // Suppressing detection here would make a hold on the screen a kill switch.
        let now = dateNow   // read once: a clock set forward between two readings would drop the trip as an old one
        recentTrips[sensor] = now
        latchedSensors.insert(sensor)
        recordFloodTrip(sensor)
        pruneStaleTrips(at: now)
        if shouldTrigger() { fireTrigger() }
    }

    /// Row 2. The capture already running IS the response: the trip is on its record, not dropped, and a running alert stays up. An "until clear" recording goes
    /// on longer. So with the typing of a wrong PIN, which is its Touch. A name that is new to the record is saved and on its way at once: until the capture ends
    /// it would be in memory alone.
    private func joinTheAnswer(_ sensor: SensorType) {
        if capturePipeline.isCapturingUntilClear { capturePipeline.noteActivity() }
        tripsDuringCapture[armSession, default: []].insert(sensor)
        if isHandlingTrigger, let lastAnswered,
           let joined = eventStore.join(sensor, to: lastAnswered, visionWatchedTheMove: visionWatches(aMoveAmong: [sensor])),
           kept(.aTripArrives).send == .quick {
            cloudCoordinator.pushAJoinedName(joined)
        }
        show(.somethingJoinsTheCapture)
    }

    /// Whether Device motion is among `sensors` while Vision watches: Vision takes whatever its camera then faces as the normal view, and the event's screen
    /// says that it may have missed somebody from then on (ADR 0132's fact `visionWatchedTheMove`).
    private func visionWatches(aMoveAmong sensors: [SensorType]) -> Bool { sensors.contains(.motion) && host?.tripVisionIsWatching() == true }

    /// Sound hears a noise that persists (ADR 0127): an event of its own, with its photo or clip and its alert. It is no trip, so no flood counts it. Answers
    /// whether it has its event; if not, with a photo or clip being taken, it is asked about again at Sound's next reading.
    func handleANoiseThatPersists() -> Bool {
        guard !dryRunActive, kept(.aNoisePersists).record == .itsOwn else { return false }
        return startAnswer(to: [.audio], since: Date(), aNoise: true)
    }

    /// Pure (unit-tested): an event's sensor list with capture-window trips folded in —
    /// deduplicated, sorted like every other sensor list, existing entries never removed.
    nonisolated static func foldedSensors(_ current: [SensorType],
                                          adding trips: Set<SensorType>) -> [SensorType] {
        let added = trips.subtracting(current)
        guard !added.isEmpty else { return current }
        return (current + added).sorted { $0.rawValue < $1.rawValue }
    }

    /// The Vision reference still an event takes (ADR 0081): the one `take` hands over, asked for only when
    /// Vision is among the tripwires the event records.
    nonisolated static func visionReferenceStill(for triggered: [SensorType],
                                                 take: () -> VisionStill?) -> VisionStill? {
        triggered.contains(.vision) ? take() : nil
    }

    /// The capture session's life, as the camera reports it. An
    /// interruption is surfaced while it lasts; its end re-warms the camera per the readiness
    /// policy and takes the one bounded retry; a runtime error — a session killed under the
    /// engine, which used to stay down and unlogged until the next trigger — is recorded as
    /// an audit event, surfaced, and re-warmed; on the first arming screen it is surfaced only. Never on the trigger hot path: a capture that
    /// owns the camera is left alone, and the retry yields to it. Both re-warms come while the
    /// sensors run with no trip answered, the "Calibrated" card included (ADR 0089, amended;
    /// under the card the camera stayed down for the armed session).
    func handleCameraSessionEvent(_ event: CameraSessionEvent) {
        switch event {
        case .interrupted(let reason):
            Log.engine.warning("Camera session interrupted: \(reason.rawValue, privacy: .public)")
            lastInterruption = (reason, Date())   // an attempt in flight may be its casualty
            captureRetry?.interruptionEnded = false   // a newer interruption postpones the same slot
            guard showsInterruption(reason) else { return }
            showInterruption(reason)
        case .interruptionEnded:
            Log.engine.info("Camera session interruption ended")
            lastInterruptionEndedAt = Date()
            captureRetry?.interruptionEnded = true
            scheduleInterruptedCaptureRetry()
            if let shown = interruptionNoticeShown {
                host?.tripClearCameraNotice(matching: shown)   // never another notice that replaced it
                interruptionNoticeShown = nil
            }
            guard sessionPhase.runningAndIdle else { return }   // the card too
            // Not while a trip's capture, or a flood, blackout or retry capture, holds the camera, nor with
            // a retry due: its own capture warms the camera, and its release decides.
            if cameraShouldBeWarm && !isHandlingTrigger && !cadenceCaptureBusy && captureRetry == nil { warmActiveCamera() }
        case .runtimeError(let description):
            Log.engine.error("Camera session runtime error: \(description, privacy: .private)")
            guard sessionPhase.isUnderWay else { return }
            // A report that names another session than the one live now was made in an earlier one and heard late: not
            // this session's error, so no notice, no entry, and none of this session's wait between repeats (ADR 0095's
            // decision 3).
            if let reportedIn = LateReport.cameraReportedIn, reportedIn != Event.noArmedSession,
               reportedIn != host?.tripArmedSessionName { return }
            // On the first arming screen, where the camera runs from the ARM tap on: its line alone, as for an interruption. No entry,
            // which would say "while armed", and no wait between repeats, which would keep the countdown's own failure from its entry.
            // The camera is started again as the armed session begins, or at its next capture.
            guard sessionPhase.countdownHasBegun else {
                host?.tripSetCameraNotice(Self.cameraSessionFailedNotice)
                return
            }
            let now = Date()
            if let last = lastCameraRuntimeErrorAt, now.timeIntervalSince(last) < timing.cameraErrorDebounce {
                return startTheCameraAgain(after: timing.cameraErrorDebounce - now.timeIntervalSince(last))
            }
            lastCameraRuntimeErrorAt = now
            host?.tripSetCameraNotice(Self.cameraSessionFailedNotice)
            host?.tripLogCameraError()
            if sessionPhase.runningAndIdle && cameraShouldBeWarm && !isHandlingTrigger && !cadenceCaptureBusy {
                warmActiveCamera()   // the card too
            }
        }
    }

    /// Whether an interruption for `reason` has its line now: from the countdown on, and since 1.17 on the first arming screen,
    /// whose list would say "Nothing to fix." of a camera iOS holds. Not there for Malinois leaving the
    /// screen, as for iOS Settings, where the first step sends the owner: the return ends it.
    private func showsInterruption(_ reason: CaptureInterruptionReason) -> Bool {
        sessionPhase.countdownHasBegun || (sessionPhase.isUnderWay && reason != .background)
    }

    private func showInterruption(_ reason: CaptureInterruptionReason) {
        let notice = Self.interruptionNotice(reason)
        host?.tripSetCameraNotice(notice)
        interruptionNoticeShown = notice
    }

    /// A warm-up's own answer that iOS has the camera, no line saying anything of it: iOS's notice came before this arm, or was
    /// never sent. The reason is the last interruption's while that one lasts; not the camera's own answer, which keeps the
    /// reason of one that has ended.
    func noteCameraHeldAtAStart() {
        let lasts = lastInterruption.map { last in lastInterruptionEndedAt.map { $0 < last.at } ?? true } ?? false
        let reason = lasts ? lastInterruption?.reason ?? .unknown : .unknown
        if showsInterruption(reason) { showInterruption(reason) }
    }

    /// The camera failed again within `cameraErrorDebounce` of a failure acted on: no second entry, and no start
    /// now, which could feed a storm. Vision's stop counts from here, and when the wait is over the camera is started again if
    /// it should run and does not. That start takes the next wait: a camera that fails after each one is started once a wait,
    /// and the log keeps its one entry.
    private func startTheCameraAgain(after wait: TimeInterval) {
        host?.tripNoteVisionAwaitsTheCamera()
        guard cameraRestart == nil else { return }
        let session = armSession
        cameraRestart = Timer.commonMode(interval: min(wait, timing.cameraErrorDebounce), repeats: false) { [weak self] in
            guard let self, session == self.armSession else { return }
            self.cameraRestart = nil
            // A capture that has the camera decides at its release.
            guard self.sessionPhase.runningAndIdle, self.cameraShouldBeWarm, !self.isHandlingTrigger,
                  !self.cadenceCaptureBusy, !self.camera.isRecordingActive else { return }
            self.lastCameraRuntimeErrorAt = Date()
            self.warmActiveCamera()
        }
    }

    /// Saves one original capture and attaches only files that reached storage. A missing
    /// capture is classified by the pipeline; false specifically means a storage failure.
    private func storeInitialCapture(_ capture: EvidenceCapturePipeline.Capture?, secondary: Bool,
                                     in event: inout Event) async -> Bool {
        guard let capture else { return true }
        guard let stored = await eventStore.store(capture.source, ext: capture.ext,
                attachingTo: event, secondary: secondary, camera: capture.camera.rawValue,
                duration: capture.ext == "mov" ? capture.duration : nil, captureIssue: capture.issue?.rawValue) else {
            report(cameraNotice: "A capture could not be saved - see the event for details.")
            return false
        }
        #if DEBUG
        await captureStoredForTesting?(event.id)
        #endif
        event.recordCaptureIssue(capture.issue, camera: capture.camera.rawValue)
        if secondary {
            event.secondaryMediaFilename = stored.filename
            event.secondaryCamera = capture.camera.rawValue
            if capture.ext == "mov" { event.secondaryDuration = capture.duration }
        } else {
            event.mediaFilename = stored.filename
            event.primaryCamera = capture.camera.rawValue
            event.thumbnailData = stored.thumbnail
            if capture.ext == "mov" { event.primaryDuration = capture.duration }
        }
        return true
    }

    /// The one bounded retry: after an interruption ends, the capture that failed for
    /// it, or the wrong PIN that found the camera busy once it is free, gets a single still — if the session is still armed, the event is recent and still
    /// without media, and no other capture owns the camera. Busy captures preserve the slot
    /// until their release; an expired, disabled or ended watch discards it. The slot is
    /// cleared BEFORE the eligible attempt: one try, whatever happens, never a loop.
    /// The record keeps its reason either way; a photo that lands is labelled as the second
    /// attempt in the detail view. The photo joins the record as it is when the photo lands,
    /// not as it was before the capture: a
    /// flood's anchor gains coalesced trips meanwhile, and writing back the earlier copy walked
    /// them back.
    private func retryInterruptedCapture() async {
        guard let retry = captureRetry else { return }
        if isHandlingTrigger, let answer = retry.typedDuring, answer == lastAnswered { return }   // its time begins as that answer ends
        guard retry.session == armSession, sessionPhase.covert,
              settings.isEnabled(.camera),
              steadyNow - retry.failedAt <= .seconds(timing.captureRetryWindow),
              let before = eventStore.events.first(where: { $0.id == retry.eventID }),
              before.mediaFilename == nil, before.secondaryMediaFilename == nil else {
            captureRetry = nil
            // A release that found this retry due left the camera to it; it takes no capture, so the release's decision
            // is made now.
            decideCameraAtRelease()
            return
        }
        guard retry.interruptionEnded, sessionPhase == .watching, !capturePipeline.isBusy,
              case .taken(let mode, let lens, _) = kept(.anExtraPhotoIsTaken(.late(from: retry.camera))).picture else { return }
        // No suspension between claiming the slot and claiming the camera: duplicate
        // notifications and release callbacks can spend this opportunity only once.
        captureRetry = nil
        cadenceCaptureBusy = true
        beginCapture(for: retry.eventID)
        defer { cadenceCaptureBusy = false; endCapture(for: retry.eventID) }
        // Its release decides the camera, from the state then: a replacement watch's
        // camera is that watch's.
        let outcome = await capturePipeline.capture(from: lens, mode: mode,
                                                    illumination: settings.illumination, preservation: .init(event: before, store: eventStore))
        guard let cap = outcome.capture, let stored = await eventStore.store(cap.source, ext: cap.ext,
                attachingTo: before, camera: cap.camera.rawValue) else {
            Log.engine.warning("Retry capture after the interruption failed too — the record keeps its reason")
            return
        }
        var event = eventStore.events.first { $0.id == retry.eventID } ?? before   // as it is now
        event.mediaFilename = stored.filename
        event.primaryCamera = cap.camera.rawValue
        event.thumbnailData = stored.thumbnail
        // The record was `.synced` without media (its meta had landed, there was nothing else to
        // send); it now carries a photo the cloud copy lacks, so reopen it — or a failed upload
        // here would never be retried — in the same write.
        eventStore.updateAndReopenForReupload(event)
        let merged = eventStore.events.first { $0.id == event.id } ?? event
        sendInFull(merged, .withALatePhoto)
    }

    /// Pure (unit-tested). A shot that failed with no interruption live at
    /// the end of the attempt is still an interruption's casualty when one began during it — a
    /// short "another app took the camera" that ends before the doomed attempt does — and the
    /// record should carry the system's reason, not "the camera failed while capturing".
    nonisolated static func reclassifiedCaptureFailure(_ failure: CaptureFailureReason?,
                                                       attemptStartedAt: Date,
                                                       interruptedAt: Date?,
                                                       reason: CaptureInterruptionReason?) -> CaptureFailureReason? {
        guard failure == .captureFailed, let interruptedAt, let reason,
              interruptedAt >= attemptStartedAt else { return failure }
        return CaptureFailureReason.forCaptureFailure(interruption: reason)
    }

    private func pruneStaleTrips(at now: Date) {
        let cutoff = now.addingTimeInterval(-correlationWindow)
        recentTrips = recentTrips.filter { $0.value >= cutoff }
    }

    func startRefractorySweep() {
        refractoryTimer?.invalidate()
        refractoryTimer = Timer.commonMode(interval: refractorySweepInterval, repeats: true) { [weak self] in
            guard let self, let host = self.host else { return }
            let lifetime = FiniteWorkLifetime(owner: host)
            defer { lifetime.keepAlive() }
            self.refractorySweep()
        }
    }

    /// Re-arms any sensor whose trip has aged past the correlation window without firing, so
    /// a one-shot monitor can't stay latched forever and go silently deaf. A backstop: every
    /// latch path today reaches `resetForTheNextTrip` (a trigger's response, the flood path) and a trip
    /// during a capture never latches, so no current path needs it. It stays against a future
    /// path that forgets (see `latchedSensors`).
    private func refractorySweep() {
        guard sessionPhase == .watching else { return }   // never during capture / until-clear
        let due = Self.refractoryDueSensors(latched: latchedSensors,
                                            trips: recentTrips,
                                            now: Date(),
                                            window: correlationWindow)
        for sensor in due {
            host?.tripRearmSensor(sensor)
            latchedSensors.remove(sensor)
            recentTrips[sensor] = nil
        }
    }

    /// Pure: of the latched sensors, which have aged past `window` since their last
    /// trip (or have no recorded trip at all) and are therefore due to be re-armed.
    /// The single source of truth for the refractory decision (unit-tested).
    static func refractoryDueSensors(latched: Set<SensorType>,
                                     trips: [SensorType: Date],
                                     now: Date,
                                     window: TimeInterval) -> Set<SensorType> {
        Set(latched.filter { sensor in
            let age = trips[sensor].map { now.timeIntervalSince($0) } ?? .greatestFiniteMagnitude
            return age >= window
        })
    }

    private func shouldTrigger() -> Bool {
        settings.triggerMode.shouldFire(for: Set(recentTrips.keys))
    }

    private func fireTrigger() {
        guard !isHandlingTrigger else { return }
        let triggered = Array(recentTrips.keys)
        // Record the trigger BEFORE the flood check, so the aggregate rate reflects every
        // trigger attempt — including the ones already being coalesced. Otherwise the
        // count would stall the moment coalescing began and immediately fall back out.
        recentTriggerTimes.append(steadyNow)
        // A sensor being flooded (a motor on the table leg, a loop of noise) shouldn't
        // spin up a full capture + event + upload for every trip — coalesce instead.
        let counts = tripsInTheLastMinute(of: triggered)
        switch kept(.aTripIsCounted(ofItsTripwire: counts.ofItsTripwire, ofAll: counts.ofAll, inAFlood: sustainedEvent != nil,
                                    hadItsOwn: hadARecordOfItsOwn(triggered))).record {
        case .joinsTheFlood:
            if let sustainedEvent { join(triggered, toTheFlood: sustainedEvent) }
        case .beginsAFlood:
            // Flood onset: full capture for the record, mark it as the sustained event.
            // The idle-clear is scheduled by `respond` when the anchor is installed — not here,
            // before it exists.
            startAnswer(to: triggered, since: earliestTrip, sustained: true)
        default:
            startAnswer(to: triggered, since: earliestTrip)
        }
    }

    /// When what is answered now began: the earliest of the trips not answered yet.
    private var earliestTrip: Date { recentTrips.values.min() ?? Date() }

    /// The one start of an answer: to a trip, a flood's first (`sustained`) or a wrong PIN (ADR 0122). The "Calibrated" card goes first, if
    /// it is up. The answer then takes the session's number, which it brings back when it is done; refused, as with one already under
    /// way, nothing of it starts. What joined an earlier answer of this session is not this one's, another session's stays for its
    /// own. The record is written in this step, so that a right PIN just after it finds it, and marks it; the photo or clip follows (`answer`).
    /// Each keeps its own `startDate`: a trip's is the earliest it answers, a wrong PIN's is its own. `aNoise`: to a noise that persists. Answers whether it
    /// started.
    @discardableResult
    func startAnswer(to sensors: [SensorType], since startDate: Date, sustained: Bool = false, wrongPIN: Bool = false, aNoise: Bool = false) -> Bool {
        if showingCalibrationReview { goCovert() }
        guard let session = host?.tripRespond() else { return false }
        tripsDuringCapture[session] = nil
        host?.tripStampTrigger(at: Date())
        theAnswerIsToANoise = aNoise
        if !wrongPIN && !aNoise { for sensor in sensors { lastOwnRecord[sensor] = steadyNow } }
        if sustained {   // a flood's later photos, and its count's sends, are timed from its first record
            lastFloodCapture = steadyNow
            lastFloodSend = (0, steadyNow)
        }
        let begun = record(sensors, startDate: startDate, session: session, sustained: sustained, wrongPIN: wrongPIN, aNoise: aNoise)
        lastAnswered = begun.event.id
        let lifetime = retainHostForFiniteWork()
        Task {
            defer { lifetime.keepAlive() }
            await answer(begun)
        }
        return true
    }

    /// Row 4 while another trip is answered: the wrong PIN has its record at once, sent quickly and in full as any other's, and no answer of its own, since the camera has
    /// a photo or clip to finish. With Camera on the record says so from its first write, or it would be signed twice; and the one place for a late photo is its own,
    /// whatever becomes of that photo or clip: the front camera shows who types. Of several the last has it.
    func recordAWrongPINDuringAnAnswer() {
        joinTheAnswer(.touch)
        let cameraIsOn = settings.isEnabled(.camera)
        let typed = record([.touch], startDate: Date(), session: armSession, wrongPIN: true, captureFailure: cameraIsOn ? .cameraBusy : nil).event
        if cameraIsOn {
            captureRetry = CaptureRetry(eventID: typed.id, camera: .front, failedAt: steadyNow, session: armSession,
                                        interruptionEnded: lastInterruption == nil || Self.retryIsDueNow(interruptedAt: lastInterruption?.at,
                                                                                                         interruptionEndedAt: lastInterruptionEndedAt),
                                        typedDuring: lastAnswered)
        }
        sendInFull(eventStore.events.first { $0.id == typed.id } ?? typed, .ofATrip(after: alarmsRunOutAtTheLastTrip))
        endCapture(for: typed.id)
    }

    /// The answer under way is to a noise that persists, and to nothing else so far.
    var isAnsweringANoiseAlone: Bool { theAnswerIsToANoise && nothingHasJoined(armSession) }

    private func nothingHasJoined(_ session: Int) -> Bool { (tripsDuringCapture[session] ?? []).isEmpty }

    private func recordFloodTrip(_ sensor: SensorType) {
        let now = steadyNow, cutoff = now - .seconds(floodWindow)
        var times = (sensorTripTimes[sensor] ?? []).filter { $0 >= cutoff }
        times.append(now)
        sensorTripTimes[sensor] = times
    }

    /// The trips of the last minute (`floodWindow`): of the one of `sensors` that has most, and of all. All are counted by the *trigger*:
    /// an attacker can stay under the first limit by alternating sources (a motor AND a speaker at ~8/min each), and a genuine tamper
    /// that fires motion + touch + power together is still ONE trigger, so a real burglary can't be misread as synthetic noise.
    private func tripsInTheLastMinute(of sensors: [SensorType]) -> (ofItsTripwire: Int, ofAll: Int) {
        let cutoff = steadyNow - .seconds(floodWindow)
        recentTriggerTimes = recentTriggerTimes.filter { $0 >= cutoff }
        let most = sensors.map { (sensorTripTimes[$0] ?? []).filter { $0 >= cutoff }.count }.max()
        return (most ?? 0, recentTriggerTimes.count)
    }

    /// Whether one of `sensors` began a record in the last minute (`floodWindow`).
    private func hadARecordOfItsOwn(_ sensors: [SensorType]) -> Bool {
        sensors.contains { sensor in lastOwnRecord[sensor].map { steadyNow - $0 < .seconds(floodWindow) } ?? false }
    }

    /// Row 3b: `held` is the flood's record.
    private func join(_ sensors: [SensorType], toTheFlood held: Event) {
        // With the switch on, abandon stealth — it's an attack — but only once the record exists: here the anchor
        // is the record; at the onset, `respond` asks right after it writes the onset
        // record (evidence precedes response).
        show(.aFloodGoesOn)
        // Coalesce log spam, NOT evidence. Extend the one counter event, and still
        // capture on a bounded cadence so sustained real tampering keeps being shot.
        cloudCoordinator.reopenUntilItsFactLands(held.id)   // before this count is saved
        var ev = storedAnchor(held)   // the record as it is now, never the onset's copy
        ev.endDate = Date()
        ev.sustainedCount = (ev.sustainedCount ?? 1) + 1
        // Fold in any newly-triggered sensors so the record shows every sensor
        // that fired during the flood, not just the first.
        let added = Set(sensors).subtracting(ev.triggeredSensors)
        if !added.isEmpty {
            ev.triggeredSensors = (ev.triggeredSensors + added).sorted { $0.rawValue < $1.rawValue }
        }
        if visionWatches(aMoveAmong: sensors) { ev.visionWatchedTheMove = true }   // on the flood's record alone, not on each of its photos
        sustainedEvent = ev
        // Throttle the DISK write, not the count: every coalesced trip used to
        // rewrite the entire log — ~20 whole-log encodes per second under a 20 Hz motor
        // flood, the one per-trip cost coalescing forgot to remove. Disk lags at most
        // ~2 s; the sustained-clear timer flushes the final count. A tripwire's name that is new waits for neither.
        let now = steadyNow, persistDue = !added.isEmpty || lastFloodPersist.map { now - $0 >= .seconds(2) } ?? true
        if persistDue { lastFloodPersist = now }
        eventStore.update(ev, persistNow: persistDue)
        scheduleSustainedClear()
        // Keep the cloud copy's count/endDate roughly current so a device taken
        // mid-flood doesn't leave iCloud showing only the onset. Every 10th
        // trip at most, not every one — the meta record is a cheap upsert but not free — and since 1.17 every 20 seconds at
        // most: in an unbroken noise the 10th came once a second, all night. Its end sends the rest. A tripwire
        // that joins goes at once: whoever takes the phone out of reach within those seconds would take its name along.
        if !added.isEmpty || Self.isFloodSendDue(count: ev.sustainedCount ?? 1, last: lastFloodSend, now: now, interval: timing.floodSendInterval) {
            sendFloodCount(ev)
        }
        let itsPhotoIsDue = lastFloodCapture.map { now - $0 >= .seconds(floodCaptureInterval) } ?? true
        if kept(.aTripJoinedAFlood(itsPhotoIsDue: itsPhotoIsDue)).picture == .anExtraOne {
            lastFloodCapture = now
            let session = armSession, named = eventStore.armedSessionForNewEvents()
            let lifetime = retainHostForFiniteWork()
            Task {   // photo-only, rate-limited
                defer { lifetime.keepAlive() }
                await captureFloodEvidence(sensors, in: session, armedSession: named)
            }
        }
        resetForTheNextTrip(joined: sensors)
    }

    /// A bounded, photo-only evidence capture taken during a flood. Keeps
    /// sustained real tampering photographed without the per-trip cost that made
    /// coalescing stop capture entirely. Mirrors captureBlackoutEvidence.
    /// Builds the record for a flood-cadence still.
    ///
    /// Extracted as a pure function purely so the flood marker is pinned by a test. Its
    /// absence was a real defect: these stills carried no `sustainedCount`, so the event
    /// limit (`EventStore.pruneToCountCap`, which classifies on
    /// `sustainedCount != nil`) counted them as genuine. One still per `floodCaptureInterval`
    /// then filled `maxEvents` in under three hours and began evicting real events
    /// oldest-first, starting with "Monitoring armed" — precisely the eviction the coalescing
    /// exists to prevent. The marker is invisible in the UI (the detail label only renders
    /// "sustained ×n" for n > 1), so nothing else would catch its removal.
    ///
    /// Flood stills go before this phone's other incidents, and after other devices' copies beyond those that have places of their own (ADR 0133); the
    /// live armed session's first 50 incidents and its newest stay while it is live, so a long handling on a full log
    /// has its start and its latest photo left (ADR 0114).
    nonisolated static func makeFloodEvidenceEvent(sensors: [SensorType],
                                                   motionTrace: [Double],
                                                   audioTrace: [Double],
                                                   visionTrace: [Double]?,
                                                   offline: Bool,
                                                   now: Date = Date()) -> Event {
        Event(startDate: now, endDate: now,
              triggeredSensors: sensors.sorted { $0.rawValue < $1.rawValue },
              motionTrace: motionTrace,
              audioTrace: audioTrace,
              visionTrace: visionTrace,
              cloudSyncState: .pending,
              capturedOffline: offline,
              sustainedCount: 1)
    }

    /// `session`: the one of its trip. Once that is over no photo is taken, and there is no record of one: its trip is on the flood's.
    func captureFloodEvidence(_ sensors: [SensorType], in session: Int, armedSession: String?) async {
        guard settings.isEnabled(.camera), session == armSession else { return }
        // A trigger or blackout capture owns the camera (ADR 0003): this is a
        // rate-limited EXTRA still, and the flood's sustained event already records the
        // activity — skip, don't queue.
        guard case .taken(let mode, let lens, _) = kept(.anExtraPhotoIsTaken(.ofAFlood(touched: sensors.contains(.touch)))).picture else {
            Log.engine.info("Flood-cadence still skipped — another capture owns the camera")
            return
        }
        cadenceCaptureBusy = true
        defer { cadenceCaptureBusy = false }
        var event = Self.makeFloodEvidenceEvent(
            sensors: sensors,
            motionTrace: host?.tripRecentTrace(for: .motion) ?? [],
            audioTrace: host?.tripRecentTrace(for: .audio) ?? [],
            visionTrace: host?.tripRecentTrace(for: .vision),
            offline: !connectivity.isOnline)
        event.armedSession = armedSession   // the session live at its trip, when its caller states it (ADR 0095)
        event.filesStayOnThisPhone = host?.tripFilesStayOnThisPhone(armedSession)   // past the allowance (ADR 0114)
        cloudCoordinator.registerLocalEvent(event)
        beginCapture(for: event.id)   // until the upload has it
        defer { endCapture(for: event.id) }
        eventStore.add(event)
        host?.tripNoteMarkedEvent(event)
        host?.tripPublishEventCount(eventStore.events.count)
        sendNow(event, .ofAFloodsPhoto)
        // The screen's light alone, and only what the host lets it: the rear camera's lamp is as Illumination has it.
        let handled = lastHandled.map { steadyNow - $0 <= .seconds(Self.handledFor) } ?? false
        let light = lens == .front && host?.tripLightsAFloodsPhoto(handled: handled) == false ? .off : settings.illumination
        let outcome = await capturePipeline.capture(from: lens, mode: mode, illumination: light, preservation: .init(event: event, store: eventStore))
        if let cap = outcome.capture, let stored = await eventStore.store(cap.source, ext: cap.ext,
                    attachingTo: event, camera: cap.camera.rawValue) {
            event.mediaFilename = stored.filename
            event.primaryCamera = cap.camera.rawValue   // the lens it was taken on
            event.thumbnailData = stored.thumbnail
        } else {
            event.captureFailure = (outcome.failure ?? .storageFailed).rawValue   // the why, on the record
        }
        event.endDate = Date()
        eventStore.updateAndReopenForReupload(event)   // the same for the flood capture, in one write
        #if DEBUG
        await captureStoredForTesting?(event.id)
        #endif
        // Re-read the stored copy, and push it.
        let ev = eventStore.events.first { $0.id == event.id } ?? event
        sendInFull(ev, .ofAFloodsPhoto)
        // The capture's release decided the camera.
    }

    /// Pure (unit-tested): whether a flood's count goes to iCloud now, while it lasts: ten trips or more after it last did, and `interval` or more.
    nonisolated static func isFloodSendDue(count: Int, last: (count: Int, at: ContinuousClock.Instant)?, now: ContinuousClock.Instant,
                                           interval: TimeInterval) -> Bool {
        guard count - (last?.count ?? 0) >= 10 else { return false }
        return last.map { now - $0.at >= .seconds(interval) } ?? true
    }

    private func sendFloodCount(_ record: Event) {
        lastFloodSend = (record.sustainedCount ?? 1, steadyNow)
        pushFactIfCloud(record)
    }

    /// Malinois leaves the screen in a flood: iOS suspends it within seconds, and nobody knows whether it comes back. What was counted since the last send
    /// goes now, as at the flood's end.
    func sendFloodAtDeparture() {
        guard let held = sustainedEvent else { return }
        let record = storedAnchor(held)
        guard record.sustainedCount ?? 1 > max(lastFloodSend?.count ?? 0, 1) else { return }   // its first record went out by itself
        eventStore.flush()
        sendFloodCount(record)
    }

    /// A disarm's seal of a flood still open: what the quiet window's end does, at once,
    /// so iCloud and the other devices get the final count the log has. Before, the
    /// disarm stopped the window's timer and cleared the anchor unsent: they kept the tenth trip's count, or the onset's.
    /// The anchor itself is cleared after, by `endWhatIsOwed`.
    func sealFloodAtDisarm() {
        sustainedClearTimer?.invalidate(); sustainedClearTimer = nil
        guard let held = sustainedEvent else { return }
        eventStore.flush()   // the final coalesced count on disk
        pushFactIfCloud(storedAnchor(held))   // the stored record, with anything added since
    }

    private func scheduleSustainedClear() {
        sustainedClearTimer?.invalidate()
        sustainedClearTimer = Timer.commonMode(interval: sustainedIdleClear, repeats: false) { [weak self] in
            guard let self, let host = self.host else { return }
            let lifetime = FiniteWorkLifetime(owner: host)
            defer { lifetime.keepAlive() }
            self.eventStore.flush()   // capture the final coalesced count on disk
            // The cloud only heard a count now and then,
            // so without this the record — and every
            // mirror — ended at the last one it heard, or at 1 for a short flood,
            // while this device showed the true ×n (found on two devices). One
            // final push seals the coalesced state; the supersede rule's equal-revision
            // higher-count arm is what lets an already-fetched mirror accept it.
            if let held = self.sustainedEvent {
                let final = self.storedAnchor(held)
                self.pushFactIfCloud(final)   // the stored record, with anything added since
            }
            self.sustainedEvent = nil
            self.lastFloodCapture = nil
            self.lastFloodSend = nil
            self.lastFloodPersist = nil
        }
    }

    /// Pure (unit-tested): what a trip's capture came to, for its alert's record: saved with no
    /// camera missing, the fallback of "Both" to the front camera on a phone without multi-cam excepted, which the arm
    /// says; failed; or none made, the camera off.
    nonisolated static func captureOutcome(cameraOn: Bool, failure: CaptureFailureReason?, missingCameras: [String],
                                           frontOnlyFallback: Bool, hasMedia: Bool) -> AlertCaptures.Outcome {
        guard cameraOn else { return .none }
        let missing = missingCameras.contains { !(frontOnlyFallback && $0 == "rear") }
        return failure == nil && !missing && hasMedia ? .saved : .failed
    }

    /// An answer whose record is in the log.
    private struct Begun {
        var event: Event
        let session: Int
        let sustained: Bool
        let wrongPIN: Bool
        let aNoise: Bool
    }

    /// The record of what an answer is to, in the log and on its way to iCloud: with the name of the armed session live now, and on the PIN pad's
    /// list. `wrongPIN`: a wrong disarm PIN's, which carries the attempt. `captureFailure`: why it has no photo, where that is known already.
    private func record(_ triggeredSensors: [SensorType], startDate: Date, session: Int, sustained: Bool = false, wrongPIN: Bool = false, aNoise: Bool = false,
                        captureFailure: CaptureFailureReason? = nil) -> Begun {
        // 1. Record the event IMMEDIATELY (metadata + traces), before touching the
        //    camera — so a tamper is always logged even if capture is slow or fails.
        var event = Event(
            startDate: startDate,
            endDate: Date(),
            triggeredSensors: triggeredSensors.sorted { $0.rawValue < $1.rawValue },
            motionTrace: host?.tripRecentTrace(for: .motion) ?? [],
            audioTrace: host?.tripRecentTrace(for: .audio) ?? [],
            visionTrace: host?.tripRecentTrace(for: .vision),
            cloudSyncState: .pending,
            capturedOffline: !connectivity.isOnline,
            sustainedCount: sustained ? 1 : nil,
            wrongPINCount: wrongPIN ? 1 : nil,
            thermalState: MonitoringEngine.thermalStateName(thermalState()))
        if aNoise { event.persistentNoise = true }
        event.captureFailure = captureFailure?.rawValue
        if visionWatches(aMoveAmong: triggeredSensors) { event.visionWatchedTheMove = true }
        let armedSession = eventStore.armedSessionForNewEvents()   // ADR 0095's decision 3
        event.armedSession = armedSession
        // Past its session's allowance for iCloud, marked as it is built, so every copy of it carries the mark (ADR 0114). Not a wrong PIN's, whose photo always goes.
        if !wrongPIN { event.filesStayOnThisPhone = host?.tripFilesStayOnThisPhone(armedSession) }
        // A slow Vision trip's record is born naming the still of the view the slow check compared against, and its
        // time, so every copy of the record carries them; the store saves the file once the record is in the log
        // (ADR 0081's decision 3).
        let reference = Self.visionReferenceStill(for: triggeredSensors) { host?.tripTakeVisionReferenceStill() }
        if let reference {
            event.visionReferenceFilename = UUID().uuidString + ".jpg"
            event.visionReferenceTakenAt = reference.takenAt
        }
        cloudCoordinator.registerLocalEvent(event)
        beginCapture(for: event.id)   // until the upload has it: `answer` ends it
        eventStore.add(event)
        host?.tripNoteMarkedEvent(event)
        if let reference { eventStore.saveVisionReference(reference.jpeg, for: event) }
        host?.tripPublishEventCount(eventStore.events.count)
        // Captured during the owner's disarm flow (from the hold press-down through PIN
        // entry): remember it, so a successful PIN can retroactively attribute it to the
        // owner instead of leaving self-disarm spam. Never a wrong PIN's, nor a noise's, which began before anybody came.
        if !wrongPIN && !aNoise { host?.tripNoteCandidateEvent(event.id) }
        // Flood onset: abandon stealth — it's an attack — now that the onset record is in the
        // log (evidence precedes response). Coalesced trips escalate from
        // `join(_:toTheFlood:)`, where the anchor already is the record. Another tripwire's own record in a flood does too: its trip would have joined before
        // it had one.
        if sustained || (sustainedEvent != nil && !wrongPIN && !aNoise) { show(.aFloodBegins) }

        // 1a. Shot 1 — send the FACT to iCloud NOW, before capture even starts, so
        //     that in
        //     EVERY mode it has the best chance to be there before a force-restart (a still still
        //     takes ~1s to capture + write; a clip up to 2 min). The full meta (with thumbnail) +
        //     media follow in step 4.
        sendNow(event, aNoise ? .ofANoise : .ofATrip(after: alarmsRunOutAtTheLastTrip))
        return Begun(event: event, session: session, sustained: sustained, wrongPIN: wrongPIN, aNoise: aNoise)
    }

    /// What follows the record: the photo or clip, the full send, and what shows and sounds. A wrong PIN has one front still whatever the settings
    /// say. What was taken in is always finished: a disarm since then takes the photo from it, and nothing else.
    private func answer(_ begun: Begun) async {
        var event = begun.event
        let session = begun.session, sustained = begun.sustained
        defer { endCapture(for: event.id) }
        let attemptStartedAt = Date()   // interruptions reported after this are this attempt's

        // 2. Capture evidence. Single-camera captures are bounded (see below) so
        //    they can't hang the pipeline. "Both" uses multi-cam when supported.
        var primary: EvidenceCapturePipeline.Capture?
        var secondary: EvidenceCapturePipeline.Capture?
        var bothRequested = false
        var failuresByCamera: [String: CaptureFailureReason] = [:]
        var failure: CaptureFailureReason?          // why there is no media, when there is none
        var captureCamera: CameraChoice = .front    // the lens the one bounded retry would use
        var hadNoRoomForAClip = false               // a photo was to take the clip's place
        let asker: CameraAsker = begun.wrongPIN ? .aWrongPIN : .aTrip(touched: event.triggeredSensors.contains(.touch))
        if session != armSession {   // disarmed since: no photo of whoever has the phone now
            if settings.isEnabled(.camera) { failure = .disarmed }
        } else if case .taken(let mode, let lens, let insteadOfBoth) = kept(.theCameraIsAsked(by: asker)).picture {
            let light = settings.illumination
            bothRequested = lens == .both || insteadOfBoth
            if insteadOfBoth { failuresByCamera["rear"] = .cameraUnavailable }   // the front alone
            if lens == .both {
                let both = await capturePipeline.captureBoth(mode: mode, illumination: light, preservation: .init(event: event, store: eventStore))
                primary = both.front
                secondary = both.rear
                failure = both.failure
                failuresByCamera = both.failuresByCamera
                hadNoRoomForAClip = both.hadNoRoomForAClip
            } else {
                captureCamera = lens
                let outcome = await capturePipeline.capture(from: lens, mode: mode, illumination: light, preservation: .init(event: event, store: eventStore))
                primary = outcome.capture
                failure = outcome.failure
                hadNoRoomForAClip = outcome.hadNoRoomForAClip || outcome.capture?.issue == .storageFull
                if bothRequested, let reason = outcome.failure { failuresByCamera["front"] = reason }
            }
        }

        // 3. Persist captured media (+ thumbnail) OFF the main actor, then attach
        //    the filename/camera/duration to the saved event. If the write fails,
        //    the event keeps its metadata + traces rather than referencing a file
        //    that isn't there — and says so.
        let primarySaved = await storeInitialCapture(primary, secondary: false, in: &event)
        let secondarySaved = await storeInitialCapture(secondary, secondary: true, in: &event)
        if !primarySaved {
            failure = .storageFailed
            if bothRequested { failuresByCamera["front"] = .storageFailed }
        }
        if !secondarySaved {
            failure = .storageFailed
            failuresByCamera["rear"] = .storageFailed
        }
        // All original coverage outcomes are now known. Retain per-camera history, even
        // after a retry, but never label surviving footage as a failed whole capture.
        failuresByCamera = failuresByCamera.mapValues { reason in
            Self.reclassifiedCaptureFailure(reason, attemptStartedAt: attemptStartedAt,
                                            interruptedAt: lastInterruption?.at,
                                            reason: lastInterruption?.reason) ?? reason
        }
        // No room for a clip, and no photo in its place either: the record has both reasons. The lens has the clip's, and the whole has the
        // photo's own; a lens that failed for a reason of its own, such as a rear camera that did not start, keeps it.
        if hadNoRoomForAClip, event.mediaFilename == nil, event.secondaryMediaFilename == nil {
            failuresByCamera = failuresByCamera.mapValues { $0 == failure ? .storageFull : $0 }
            failuresByCamera[captureCamera.rawValue] = .storageFull
        }
        let allIssues = (event.captureFailuresByCamera ?? [:]).merging(failuresByCamera.mapValues(\.rawValue)) { _, new in new }
        event.captureFailuresByCamera = allIssues.isEmpty ? nil : allIssues
        if event.mediaFilename != nil || event.secondaryMediaFilename != nil { failure = nil }
        // A shot that failed with no interruption live at the end of the attempt is still an
        // interruption's casualty when one began during it.
        failure = Self.reclassifiedCaptureFailure(failure, attemptStartedAt: attemptStartedAt,
                                                  interruptedAt: lastInterruption?.at,
                                                  reason: lastInterruption?.reason)
        event.captureFailure = failure?.rawValue
        let captureOutcome = Self.captureOutcome(cameraOn: settings.isEnabled(.camera), failure: failure,
            missingCameras: Array(failuresByCamera.keys), frontOnlyFallback: bothRequested && !camera.supportsMultiCam,
            hasMedia: event.mediaFilename != nil || event.secondaryMediaFilename != nil)   // for its alert
        // An interruption-class failure gets one bounded retry when the interruption ends
        // — a still for this event, if the session is still armed by then. Parked
        // only while the session that failed the capture is still the live one: a retry never
        // crosses a disarm, and a late capture must not re-park what `disarm()` cleared.
        // A noise takes no such place from a trip or a wrong PIN that has it already, and nothing takes it from a wrong PIN typed during this very answer.
        let isANoiseAlone = begun.aNoise && nothingHasJoined(session)
        if captureRetry?.typedDuring == event.id { captureRetry?.failedAt = steadyNow }   // its time begins now: a long clip could have used it up
        if let failure, failure.isInterruption || failure == .cameraBusy, captureRetry?.typedDuring != event.id,
           session == armSession, !isANoiseAlone || captureRetry == nil {
            captureRetry = CaptureRetry(eventID: event.id, camera: captureCamera,
                                        failedAt: steadyNow, session: session,
                                        interruptionEnded: (failure == .cameraBusy && lastInterruption == nil) || Self.retryIsDueNow(interruptedAt: lastInterruption?.at,
                                                                             interruptionEndedAt: lastInterruptionEndedAt))
        }
        // Trips that landed during this capture are on the log's record already (`joinTheAnswer`) — the
        // flood coalescer's precedent: coalesce log spam, never evidence. They go into this copy too,
        // which is written back whole.
        // Only this response's own session's. What joins a noise's is a trip like any other, and the answer to both is a trip's; where Sound
        // itself tripped, the record is Sound's, since its name says no more than the noise's did.
        if let trips = tripsDuringCapture.removeValue(forKey: session), !trips.isEmpty {
            event.triggeredSensors = Self.foldedSensors(event.triggeredSensors, adding: trips)
            if trips.contains(.audio) { event.soundTripsInIt() }
        }
        event.endDate = Date()   // now reflects when capture actually finished
        eventStore.updateAndReopenForReupload(event)   // a sweep's sparse upload during the capture is not the last word, in one write
        // Re-read the stored copy: `update` preserves monotonic fields written while the
        // capture ran (owner attribution at disarm), and the upload below
        // must carry them, or the rich push regresses the cloud record to unattributed.
        let merged = eventStore.events.first { $0.id == event.id } ?? event
        // Flood onset: this becomes the coalescing anchor — subsequent flood trips extend it
        // instead of creating new events — and its idle-clear starts NOW, with the anchor,
        // not at the onset trip: an onset capture longer than the clear interval used to
        // leave an anchor with no timer, and a flood hours later coalesced into it. Only for
        // the live session: a late capture must not re-install an anchor `disarm()` cleared.
        if sustained, session == armSession {
            sustainedEvent = merged
            scheduleSustainedClear()
        }

        // 4. Exfiltrate in the background — ALWAYS, even if the owner disarmed
        //    mid-capture (e.g. they grabbed the phone back from a tamperer). The
        //    evidence must reach iCloud regardless; the media is already on disk,
        //    so this doesn't depend on the (possibly shut-down) camera. Only the
        //    re-arm/alert below are gated on the session still being live.
        sendInFull(merged, isANoiseAlone ? .ofANoise : .ofATrip(after: alarmsRunOutAtTheLastTrip))

        // A replaced watch still saves and uploads its evidence, but no longer owns the
        // camera. Disarm and the pipeline handle the old attempt's shutdown; another shutdown
        // here could stop the new watch while the old response finishes its media write.
        // Asked once, for everything that follows.
        guard host?.tripMayReturn(after: session) == true else { return }

        // 5. Re-arm the sensors NOW so the next tamper is caught immediately.
        resetForTheNextTrip(answered: session, afterANoise: isANoiseAlone)

        // 6. The escalation decision, which may sound the siren, with what this capture came to.
        show(isANoiseAlone ? .aNoisesAnswerEnds : .theAnswerEnds(after: alarmsRunOutAtTheLastTrip), capture: captureOutcome)

        // 7. Then the camera, once, from the state now: after the escalation,
        //    so its use follows the siren's (clips become photos while a siren sounds or is due). Down in Battery saver,
        //    or Auto on battery, this capture being the reason it was up (the warm→cold handoff after an unplug trigger
        //    too); else warm on the armed lens and use, Vision's lens with it.
        decideCameraAtRelease()
    }

    /// After an answered trip, and after each later trip of a flood, which has no answer of its own and never leaves
    /// "watching": the sensors are ready for the next one, and what had to wait is looked at. `answered`: the session whose
    /// answer is done, which watches again between the two. `joined`: the tripwires of a trip that joined a flood. `afterANoise`: the answer was to a noise
    /// alone, which is no trip: the other tripwires stay as they are.
    private func resetForTheNextTrip(answered session: Int? = nil, joined: [SensorType] = [], afterANoise: Bool = false) {
        // Post-TRIGGER re-arm: clear each latch and let motion adopt the new resting
        // pose (a device left in a new spot shouldn't trip forever), without a
        // stop()/start() gap. The refractory sweep uses plain rearm() instead (see
        // `MotionMonitor.rearm`). One of Sound that joined a flood frees Sound alone (ADR 0127).
        if afterANoise || joined == [.audio] { host?.tripRebaselineSensor(.audio) } else { host?.tripRebaselineEnabledSensors() }
        recentTrips.removeAll()
        latchedSensors.removeAll()
        if let session { host?.tripReturnToWatching(after: session) }
        host?.tripRecheckBlackout(afterANoise: afterANoise)   // a path lost during the capture
        // Also wakes a retry whose end notification raced with this trigger, including
        // an until-clear clip. A still-active interruption leaves its slot parked.
        scheduleInterruptedCaptureRetry()
    }

    /// Pure (unit-tested). Whether the one bounded retry should run now
    /// rather than wait for `.interruptionEnded`: the interruption that failed the attempt has
    /// already ended, so no end is coming. A newer interruption still live keeps the wait.
    nonisolated static func retryIsDueNow(interruptedAt: Date?, interruptionEndedAt: Date?) -> Bool {
        guard let interruptedAt, let interruptionEndedAt else { return false }
        return interruptionEndedAt >= interruptedAt
    }

    struct CaptureRetry {
        let eventID: UUID
        let camera: CameraChoice
        /// When its capture failed; for a wrong PIN's, when the capture that had the camera let go of it.
        var failedAt: ContinuousClock.Instant
        let session: Int
        var interruptionEnded: Bool
        /// The record that was being answered as the wrong PIN whose photo it is was typed.
        var typedDuring: UUID?
    }

    /// Queue an opportunity for this slot only. A queued callback from an older incident or
    /// watch must not spend a replacement slot. Eligibility is checked when the task runs.
    func scheduleInterruptedCaptureRetry() {
        guard let retry = captureRetry, retry.interruptionEnded else { return }
        Task { [weak self] in
            guard let self, let host = self.host, self.armSession == retry.session,
                  self.captureRetry?.eventID == retry.eventID else { return }
            let lifetime = FiniteWorkLifetime(owner: host)
            defer { lifetime.keepAlive() }
            await self.retryInterruptedCapture()
        }
    }

    /// The line for a camera session killed under the engine; iOS's description of it goes to the system log alone.
    nonisolated static let cameraSessionFailedNotice = "The camera session failed. Malinois will start it again."
    /// How each interruption's line begins.
    nonisolated static let interruptionOpening = "Camera interrupted - "

    /// Owner-facing wording for a session interruption while armed (pure, unit-tested).
    nonisolated static func interruptionNotice(_ reason: CaptureInterruptionReason) -> String {
        let why: String
        switch reason {
        case .background:     why = "the app is not in the foreground"
        case .anotherApp:     why = "another app is using the camera"
        // A screen shared with other apps on an iPad, named as its record names it.
        case .sharedScreen:   why = "iPadOS made the camera unavailable while other apps share the screen"
        case .audioClient:    why = "another app is using the microphone"
        case .systemPressure: why = "iOS shed it under system pressure (heat or load)"
        case .unknown:        why = "the system took it"
        }
        return interruptionOpening + "\(why). Captures resume when it returns."
    }
}
