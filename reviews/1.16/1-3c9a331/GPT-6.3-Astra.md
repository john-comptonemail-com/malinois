What became of each finding: see [the page for this release](../README.md). The report below stands as its writer left it.

GPT-6 (Codex) · Reasoning effort not exposed by this session · 2026-12-20 · astra

# Malinois 1.16 (95) · App Store review

## 1. For the owner

**Hold the App Store release.** The most important problem is what happens when one camera succeeds and the other fails to back up. The app can lose the only copy of one photo without telling you which photo went missing. A green badge on another phone can be wrong even when there's plenty of space.

1. **Keep track of each camera.** If the front photo reaches iCloud and the rear one is refused, the app's 2 GB limit can later remove both local copies. Keep the front photo available for download and warn about the missing rear one. This is the release blocker for me. See astra-1.
2. **Make green mean the files made it.** Your second phone can show green after receiving just the event details. Give it a neutral label until it knows what happened to the photos. Fix the download message that can say a photo arrived when there was no room to save it. See astra-2 and astra-11.
3. **Explain deletion before the last tap.** A clip uploaded yesterday can be deleted today if its event reached iCloud months ago. Say that in the confirmation. See astra-3.
4. **Tell people what the Vision picture shows.** It's taken just after the app learns the scene. Something may already have moved. Describe it as a guide and remove the claim about exactly how much changed since that picture. See astra-4.
5. **Qualify the store promises.** The siren can play through headphones if the phone refuses the speaker. The screen and camera also depend on the battery mode you picked. Say so before people rely on either. See astra-5 and astra-6.
6. **Explain how alerts work across devices.** A second phone can turn iCloud alerts back on. Opening an old Watch alert can make it look as if a new one just arrived. Explain how to keep alerts off, preserve the real arrival time and tell people when the Watch has finished checking. See astra-7 to astra-9.
7. **Make the sensor test trustworthy after moving the phone.** Recalibrating can leave an old reading lit. Check that plugging in still starts the camera afterwards. See astra-10.

**For 1.16** I would fix the loss notice and misleading screens, check recalibration, and correct the publication copy, including the recovery rule and the Mac instructions in astra-12 and astra-13. **Later** I would improve which individual files the phone keeps under pressure and consider sending confirmation for each file to the other devices. Those larger changes needn't delay honest labels. The historical decision note in astra-14 can wait.

## 2. Findings

These are static findings for the supplied snapshot. VERIFIED refers to a deterministic decision in the code or a named suite case. I wrote the proposed checks for the developer. I ran none of them.

### astra-1 · Critical · uncommon · VERIFIED · 1.16
**A receipt for one camera hides the loss of the other camera's only copy.**

Use Both. Both files are saved locally. The event and front photo reach iCloud, then iCloud refuses the rear photo. Leave that upload outstanding while further recording fills the 2 GB budget. Once earlier candidates are exhausted the limit takes this pair. The rear image is gone. The earlier upload warning told the owner it was local, which is no longer true.

- The suite constructs precisely this sequence in `testATwoCameraCaptureWhoseFrontPhotoReachedICloudIsNotMarkedLost` (`MalinoisTests/Item166ReviewTests.swift:422–460`). The test protects the surviving download. Its assertion explains the chosen unit of loss with "the front photo is in iCloud: the capture is not lost" (`MalinoisTests/Item166ReviewTests.swift:453`). Compare the two orders and real refusal handling in `MalinoisTests/Item265RefusedFileTests.swift:296–320`.
- The byte budget selects event IDs (`Malinois/Services/EventStore+FullLog.swift:116–141`). The store clears **both** file names, persists and requests deletion. Its gate for either warning is "if discarded.contains(events[idx].id), (events[idx].uploadedMedia ?? []).isEmpty {" (`Malinois/Services/EventStore.swift:1565`). One receipt bypasses both. A later presence check for an older record applies the same whole-event rule (`Malinois/Services/EventStore.swift:1558–1579,2428–2439`).
- A retry of the trimmed row gets no file URLs (`Malinois/Services/EventStore.swift:2623–2632`). The upload starts with `fullLanded` true, skips both absent URLs and can finish synced when the record and any thumbnail succeed. The previous refusal only overrides a pending result. A matching row becomes synced and drops out of the refusal list (`Malinois/Services/MonitoringCloudCoordinator+Transfers.swift:219–253,725–735`, `Malinois/Services/CloudExfiltrator.swift:793–821`, `Malinois/Services/MonitoringCloudCoordinator.swift:153–167`). Neither loss message appears (`Malinois/Views/EventDetailView.swift:250–267`). The original camera labels can still offer another download, which cannot recover the refused file (`Malinois/Models/Event.swift:424–430,439–477`).

**Judgement.** Keeping the download is deliberate and useful (`SECURITY.md:1287–1294`). I disagree with treating any receipt as sufficient to suppress *all* notice. This example requires neither later cloud cleanup nor a stale receipt.

**Smallest fix.** Before clearing names, remember which removed camera files lack receipts. Persist a warning per affected lens, initially unconfirmed, and check those names even if the other camera has a receipt. Report absence only after a conclusive answer. Carry the partial state to other devices and keep the surviving file downloadable. A metadata retry must leave that warning intact. This can use the existing eviction order.

**Regression.** In `Item166ReviewTests` the following checks the gap with today's fields. The last assertion should fail on this candidate. When a per-camera warning exists, assert its rear entry in place of the whole-event check below.

```swift
func testRearRemovalWithOnlyAFrontReceiptNeedsACheck() async throws {
    let (engine, cloud, store, pair) = try await twoCameraCaptureReadyToUpload()
    let rear = Set(CloudExfiltrator.fullMediaRecordNames(
        for: pair.id, manifest: [pair.secondaryMediaToken]))
    cloud.saveAttemptForTesting = { records in
        if records.contains(where: { rear.contains($0.recordID.recordName) }) {
            throw CKError(.limitExceeded)
        }
    }
    defer { cloud.saveAttemptForTesting = nil }
    await engine.uploadSnapshotForTesting(pair, throughSweep: false)
    try await runTheByteLimit(on: store)
    let trimmed = try XCTUnwrap(store.events.first { $0.id == pair.id })
    XCTAssertNil(trimmed.mediaFilename)
    XCTAssertNil(trimmed.secondaryMediaFilename)
    XCTAssertEqual(trimmed.uploadedMedia, [pair.primaryMediaToken])
    XCTAssertTrue(trimmed.fullCaptureMayBeInICloud)
    XCTAssertNotEqual(trimmed.mediaDiscarded, true)
    XCTAssertEqual(trimmed.mediaDiscardUnchecked, true)
}
```

Then let the save stub succeed, call `await engine.uploadSnapshotForTesting(trimmed, throughSweep: false)`, reload the store and fetch the mirror. Return only front from the presence check. Require the rear loss notice on both after the next metadata save and after downloading front. Repeat with the cameras reversed and with an unanswered check. Keep the original test as a control. Its download helper already assumes a pre-retry row (`MalinoisTests/Item166ReviewTests.swift:483–497`).

### astra-2 · High · uncommon · VERIFIED · 1.16
**A second phone can give a full green badge for a photo iCloud refused.**

Take a single photo within the allowance. iCloud accepts the event including its camera name, then rejects the photo. Open the log on another phone. No storage pressure, retry or deletion is needed.

The full upload itself sends metadata first (`Malinois/Services/CloudExfiltrator.swift:774,793–804,817–822`). The list of files includes local names before receipt (`Malinois/Models/Event.swift:472–477,1261–1262`). The reader takes that list and unconditionally sets "cloudSyncState: .synced," (`Malinois/Services/CloudExfiltrator.swift:1585`), leaving the media off the receiving phone (`Malinois/Services/CloudExfiltrator.swift:1564–1567,1576–1604`). No hold applies (`Malinois/Services/CloudEnrollment.swift:59–60`). Both screens use only the session allowance to decide whether to qualify the badge (`Malinois/Views/EventLogView.swift:496–500`, `Malinois/Views/EventDetailView.swift:432–440`). That produces green "iCloud synced" (`Malinois/Models/CoreTypes.swift:230`) under `Malinois/Models/CoreTypes.swift:255–267`. A download button indicates a possibility, not a successful upload.

**Smallest fix.** Keep the internal sync state so the receiver won't upload the copy. Use a common display rule for the two screens. On a mirrored incident without proof of file completion use a neutral record-only label and say that full files are unconfirmed. Distinguish this from the known allowance limit. Also withhold green for explicit local loss or a pending discard check.

**Regression.** Add this beside `testBothScreensReadRecordSyncedOnBothDevices` (`MalinoisTests/Item276FileCopiesTests.swift:226–245`). Only metadata reaches the copied row. Both final checks should fail today.

```swift
func testReceivingOnlyMetadataDoesNotConfirmThePhoto() throws {
    let rig = screenRig()
    let origin = try photoEvent(rig.store, at: Date(), bytes: 12)
    let record = CloudExfiltrator.makeMetaRecord(
        origin, deviceName: UUID().uuidString, thumbnailURL: nil)
    let copy = try XCTUnwrap(CloudExfiltrator.event(from: record))
    XCTAssertTrue(copy.isMirrored)
    XCTAssertNil(copy.mediaFilename)
    XCTAssertEqual(copy.cloudMediaManifest, [origin.primaryMediaToken])
    rig.store.merge([copy])
    let row = try shownOnScreen(EventRow(event: copy)
        .environmentObject(rig.entitlements)).shown
    let screen = try shownOnScreen(detail(copy, rig)).shown
    XCTAssertFalse(row.contains(CloudSyncState.synced.displayName))
    XCTAssertFalse(screen.contains(CloudSyncState.synced.displayName))
}
```

Check the grey tint as in `MalinoisTests/Item276FileCopiesTests.swift:250–267`. Keep a fully uploaded first-hand control green. Also cover the first, pre-capture record before any file name arrives.

### astra-3 · High · uncommon · VERIFIED · 1.16
**The final cleanup assurance measures the wrong age.**

An event's record reaches iCloud in January. Its clip fails, then finally uploads in March. The following day the owner uses manual cleanup for events over a month old. The dialog asks about photos and clips and says "Nothing newer than 30 days can be deleted." (`Malinois/Views/SettingsView.swift:785`). The March upload is eligible.

Only metadata is aged against the server cutoff. The code generates every media name for each eligible event and sends the names for deletion without asking the age of each file (`Malinois/Services/CloudExfiltrator.swift:2419–2432,2472–2498,2506–2516`). The rule itself agrees with `store/PRIVACY_POLICY.md:180–185`. It's the reassurance at the point of consent that is wrong, despite the better caption at `Malinois/Views/SettingsView.swift:81`.

**Smallest fix.** Say *Age is measured from when the event reached iCloud. Events less than 30 days old are protected. A newer photo or clip goes with its older event, across all your devices. This cannot be undone.* Retain the list of what stays.

**Regression.** Give the dialog message a shared value and assert its event-age and late-file clauses in `testSettingsFreeUpICloudSpaceLeavesAnEntry` (`MalinoisTests/Item235PurgeEntryTests.swift:41–60`). Give the fake one eligible old event and return success for its newly added file ID. Verify the ID is requested, and the confirmation explains why before the destructive choice.

### astra-4 · High · everyday · VERIFIED · 1.16
**The displayed Vision still can already differ from the scene that triggered the comparison.**

Vision learns a room. A light changes just after calibration, before the still is taken, then changes further. The screen identifies the still as the view "which Vision compared against" (`Malinois/Views/EventDetailView.swift:187`) and says "Vision tripped on a slow change: over a third of the view had changed since then." (`Malinois/Views/EventDetailView.swift:226`).

The slow test uses the average of normalized calibration grids, or an earlier re-anchoring grid (`Malinois/Monitors/VisionDetector.swift:140–172,187–195`). **After** setting that reference, the monitor asks for a still. The camera uses a subsequent frame and can even fail to make its JPEG (`Malinois/Monitors/VisionMonitor.swift:123–125,159–184`, `Malinois/Services/CameraController.swift:2094–2104`). ADR 0081 describes that order (`docs/adr/0081-a-slow-vision-trip-saves-the-view-it-compared-against.md:22–28`). Matching the generation keeps the right request together. It doesn't make those pixels the baseline.

**Regression and counterexample.** Adapt `testOnlyASlowTripKeepsTheStillForItsEvent` (`MalinoisTests/Item239ReferenceStillTests.swift:90–105,294–321`). Calibrate with the existing uniform 100 grid. Use equal halves at 107 and 93 for five watched frames, attaching the requested still to the first. Then feed 113 and 87. With the floor of 12 and adaptation of 0.05, the rolling difference is about 11.42, the original difference is 13 everywhere and the change from the pictured grid is only 6 everywhere (`Malinois/Monitors/VisionDetector.swift:44–57,87–95,107–112,196–199`). Assert one slow trip, the correct still, and zero cells over threshold relative to its grid. Replace the text expectations at `MalinoisTests/Item239ReferenceStillTests.swift:257–267`.

**Smallest fix.** Keep the detector and still. Describe the image as taken just after Vision set its reference. Attribute the percentage to that reference. See section 3 for the publication changes.

### astra-5 · High · uncommon · VERIFIED · 1.16
**The listing promises the siren will sound in the room even with headphones connected.**

Select Siren with headphones connected. If the speaker configuration fails, playback falls back to the current route. Even if configuration works, a refused speaker override is a separate path to the same problem. The app can log the unexpected output after the fact. Someone choosing the response mode needs this qualification beforehand.

`Malinois/Services/SirenPlayer.swift:499–519,524–538` implements both paths. `testARefusedSpeakerRequestIsReported` (`MalinoisTests/Item170ReviewTests.swift:346–355`) supplies wired headphones and checks the exact output reported. `testSirenModesFallbackIsLogged` (`MalinoisTests/Item141SirenRouteTests.swift:210–219`) exercises the other path through the engine with AirPods. This establishes what the app allows, with no estimate of how often hardware does it.

**Smallest fix and check.** Keep the fallback. Qualify the store description and reviewer note as in section 3. Use the two existing cases as the acceptance examples for the copy. Neither example is compatible with an unconditional speaker promise.

### astra-6 · High · everyday · VERIFIED · 1.16
**The store describes the default camera mode as the behavior of every armed phone.**

Enable Camera and choose Instant on battery. In normal idle monitoring with the camera running, the recording indicator stays visible at a nonzero brightness. Conversely, choose Battery saver on a charger. The camera waits for a trigger, so Vision cannot watch continuously. The listing's setup paragraph reverses these expectations for both users.

`Malinois/Models/AppSettings.swift:148–153` and `Malinois/Services/MonitoringEngine.swift:1526–1528,1932` make this a mode choice. The brightness rule sees camera activity, with a 0.33 recording level, and the armed screen draws the indicator (`Malinois/Services/MonitoringEngine+Screen.swift:68–73,88–95`, `Malinois/Services/MonitoringEngine.swift:461`, `Malinois/Views/ArmedView.swift:103–118`).

**Smallest fix and check.** Scope the description to the default and idle period. `testCameraReadinessKeepsWarmDecision` (`MalinoisTests/AppSettingsTests.swift:57–67`) covers the six mode/power combinations. Read them with `testBrightnessNeverFullyDarkWhileRecording` (`MalinoisTests/MonitoringEngineTests.swift:399–428`). Preserve the actual indicator behavior.

### astra-7 · High · uncommon · VERIFIED · 1.16
**Turning alerts off on one device doesn't keep them off across the account. The privacy and support instructions leave out the next step.**

Two phones have alerts enabled. Turn them off successfully on A. Later arm B, still enabled, online, with Pro and backup on. B can recreate the shared subscriptions. Its own direct Watch alerts also follow B's switch. Even an alert A already accepted can still be waiting for its Watch link to start.

The arm reads the local preference and ensures missing subscriptions (`Malinois/Services/MonitoringEngine.swift:2879–2900`, `Malinois/Services/CloudExfiltrator.swift:496–510,3343–3355,3461–3482`). A test alert can do the same (`Malinois/Services/CloudExfiltrator.swift:3926–3933`). The relay checks the switch when accepting an event. Waiting messages are handed on at activation (`Malinois/Services/WatchAlertRelay.swift:113–116,245–251,282–289`). This behavior is intentional and the in-app caption already makes the device distinction (`Malinois/Views/SettingsView.swift:60`).

**Smallest fix and check.** Carry the device distinction and queued-alert qualification into the policy and support page. Check their advice against `testArmingNeverDeletesTheAccountsAlertSubscription` (`MalinoisTests/CloudExfiltratorTests.swift:1035–1039`), `testTheAlertsCaptionSaysEachIPhoneKeepsAlertingItsOwnWatch` (`MalinoisTests/Item166ReviewTests.swift:1731`) and `testAlertsSentWhileTheLinkIsActivatingGoOutAtActivation` (`MalinoisTests/Item57WatchReviewTests.swift:115`). I would leave the recovery behavior in place.

### astra-8 · Medium · uncommon · VERIFIED · 1.16
**Opening an old Watch alert rewrites the time and route of the latest alert.**

At 9 am an alert arrives over the paired phone's direct link. At 9.15 am a different incident arrives via iCloud from a second phone. At 10 am open the earlier alert. The Watch now treats 10 am and the iPhone link as the last arrival. Even opening the only alert an hour later invents a new arrival time.

The response handler extracts only the identifier and calls "Task { @MainActor in self.recordAlert(source: WatchAlertStatus.source(ofNotification: identifier)) }" (`MalinoisWatch/WatchAppDelegate.swift:316`). The default is now. Both fields overwrite the persisted values, then the delivered-list refresh accepts only later dates (`MalinoisWatch/WatchAppDelegate.swift:28–30,191–205,312–317`). The Watch displays those values together (`MalinoisWatch/WatchAlertStatus.swift:97–102,174–179`, `MalinoisWatch/ContentView.swift:15–18,28–30`). This affects receipt history, not the original event time on the phone.

**Smallest fix.** Pass the notification's delivery date along with its identifier. Accept only a newer receipt, comparing and persisting the date and source together. Keep delivery time distinct from both the original incident time and the tap time.

**Regression.** Factor that choice into `WatchAlertStatus`. Extend `testTheScreenSaysWhichPathBroughtTheLastAlert` (`MalinoisTests/Item57WatchDeliveryTests.swift:64–81`) with both callback orders, a duplicate and the older tap above. Assert 9.15 am and iCloud survive a reload. Also open a lone older alert with no previously stored receipt and require 9 am. The neighboring source-text check cannot catch this ordering error.

### astra-9 · Medium · uncommon · VERIFIED · 1.16
**The Watch can say it is still checking after both checks finished.**

Open the Watch app with registration and notification permission in order. Let the account read time out or return an ordinary network error, then let the subscription listing succeed. The screen stays at "Checking…" (`MalinoisWatch/WatchAlertStatus.swift:141`) for the rest of that visit. Waiting on the screen cannot finish this check.

An inconclusive account result becomes `.unknown`, the same value used at startup. The listing still runs, the timed-out answer is dropped, and the completed pair is published (`MalinoisWatch/WatchAlertStatus.swift:197–207,227–241,252–267`, `MalinoisWatch/WatchAppDelegate.swift:234–257`). The combination with `.found` falls through to the pending headline and account line (`MalinoisWatch/WatchAlertStatus.swift:116–153`). The next activation starts another refresh (`MalinoisWatch/WatchAppDelegate.swift:159–167`).

**Smallest fix and regression.** Give a finished, inconclusive account check its own state and prompt to reopen later. Preserve the special handling of error 36. In `MalinoisTests/Item274AccountPauseTests.swift:70–89` pass `account: { .unknown }` and `subscriptions: { .found }` to `WatchCloudCheck.run`. Feed the result to `describe` with registration confirmed and notifications allowed. Assert a terminal failure line and retry instruction. A fresh check still in progress should keep its pending label.

### astra-10 · Medium · uncommon · SUSPECTED · 1.16
**Recalibrating Test Sensors can leave Vision following the old charger state.**

Turn Power off, leave Camera and Vision on, choose Auto and open Test Sensors on battery. Wait for readings, tap Recalibrate, stay on that screen and plug in after the second calibration. The camera may remain cold until the app returns to the foreground. In the opposite direction the test may continue to show a working camera on battery. This concerns placement testing. A new arm samples power again.

The first test enables device battery monitoring. Recalibration stops **every** monitor, including the disabled Power instance, whose stop turns off that shared flag. Only enabled monitors start or receive sample requests afterwards (`Malinois/Services/MonitoringEngine.swift:1160–1168,1381–1384,1966–1976,2853`, `Malinois/Services/MonitoringEngine+TestSensors.swift:37–46,60–67,90–113`, `Malinois/Monitors/PowerMonitor.swift:34–52,98–100`). The Auto transition relies on notifications. The return to foreground explicitly repairs this condition (`Malinois/Services/MonitoringEngine.swift:1337–1375`, `Malinois/Services/MonitoringEngine+Screen.swift:158–167`). Actual notification delivery on device needs checking. Separately, the same restart leaves `dryRunReadings` populated during the countdown. The view still reads the old hot flag (`Malinois/Views/DryRunView.swift:38–74,93–94,108–113`).

**Developer test.** Add this method inside `EngineCharacterizationTests` using its existing rig and timer helper (`MalinoisTests/EngineCharacterizationTests.swift:63–84,149–159`).

```swift
func testRecalibrationKeepsAutoListeningWithoutPower() {
    let rig = makeRig {
        $0.cameraReadiness = .auto
        $0.enabledSensors.insert(.camera)
        $0.enabledSensors.insert(.vision)
        $0.enabledSensors.remove(.power)
    }
    let device = UIDevice.current
    let wasEnabled = device.isBatteryMonitoringEnabled
    defer {
        rig.engine.stopDryRun()
        device.isBatteryMonitoringEnabled = wasEnabled
    }
    rig.engine.startDryRun()
    XCTAssertTrue(pump(until: { rig.engine.dryRunReadings[.vision] != nil }, timeout: 8))
    XCTAssertTrue(device.isBatteryMonitoringEnabled)
    rig.engine.recalibrateDryRun()
    XCTAssertNil(rig.engine.dryRunReadings[.vision])
    XCTAssertTrue(device.isBatteryMonitoringEnabled)
    XCTAssertTrue(pump(until: {
        rig.engine.dryRunCountdown == nil && rig.engine.lastCalibration != nil
    }, timeout: 8))
    XCTAssertTrue(device.isBatteryMonitoringEnabled)
}
```

For the physical consequence repeat the sequence on a phone in both directions. Observe the recording indicator and fresh Vision readings without switching apps or calling the engine's charger handler by hand. The direct calls in `MalinoisTests/EngineCharacterizationTests.swift:125–133` skip the dependency at issue.

**Smallest fix.** Keep battery monitoring enabled for the lifetime of the test, resample charging after stopping the monitors and clear the displayed readings while keeping the trip counts. Repeat the test with Power enabled and a cable change during the countdown.

### astra-11 · Medium · uncommon · VERIFIED · 1.16
**The download screen can claim a file arrived when none was saved.**

On a receiving phone near the cap, ask for both photos. iCloud returns front and cannot answer for rear. Front doesn't fit. The screen can show the no-room warning alongside "A capture downloaded, but not everything could be checked - try again for the rest." (`Malinois/Views/EventDetailView.swift:353`).

A partial fetch carries both usable media and an incomplete result (`Malinois/Services/CloudExfiltrator.swift:1972–1992`). The join can return `landed == false`, `noRoom == true` and `complete == false` together (`Malinois/Services/MonitoringCloudCoordinator+Transfers.swift:820–845,930–935`). No room suppresses the empty-result branch, leaving the positive incomplete message enabled independently of whether anything landed (`Malinois/Views/EventDetailView.swift:339–356,372–378`).

**Smallest fix.** Keep retry availability separate from the success sentence. Require `landed` for that sentence. When nothing fitted, retain the reason and use a neutral line for the unchecked camera.

**Regression.** Duplicate `testTheEventsScreenSaysThereIsNoRoomAndNotThatNothingCameBack` (`MalinoisTests/Item233DownloadRoomTests.swift:150–168`). Keep 12 bytes used, 16 allowed, 8 returned. Name both cameras and return front alone with `complete: false` in a local copy of the stub at `MalinoisTests/Item233DownloadRoomTests.swift:221–226`. Keep the negative assertion on the positive message at line 167. Check no filenames were added and retry remains. With enough space, require the positive partial message.

### astra-12 · Medium · uncommon · VERIFIED · 1.16
**The recovery instructions overpromise when a sample contains just one record.**

A phone has eleven eligible uploads. The newest ten are present. The only older record is missing, so the entire older group is gone. Nothing is requeued on this evidence alone. The decision requires "missing >= 2 && missing * 2 > sampled" (`Malinois/Services/MonitoringCloudCoordinator+CloudCopies.swift:50`), separately for each group (`Malinois/Services/MonitoringCloudCoordinator+CloudCopies.swift:86–99`).

**Smallest fix and check.** Keep the safeguard against treating one gap as wholesale deletion. State the minimum in both forms of the policy and in support. `testEachGroupsLimits` reproduces exactly this case (`MalinoisTests/Item265CopiesCheckTests.swift:81–96`). `testOneMissingRecordIsNotAWipe` also covers one missing out of one (`MalinoisTests/Item87CloudWipeTests.swift:111–117`).

### astra-13 · Medium · everyday · VERIFIED · 1.16
**The planned public instructions tie the verifier's exit status to where the certificate came from.**

A reader checks an otherwise valid export using a separate copy of the same Apple certificate the verifier includes. The reader might have received that copy with the ZIP. The verifier has no input for who supplied the certificate. It compares the certificate it read with the built-in one and, only when the report has no problems, chooses status 0 for a match and 3 for a different certificate. A problem still returns 1 and a read failure can return 2 (`MalinoisVerifier/MalinoisVerifier.swift:86–107,398–406,434–444`). The advice to rely on the built-in certificate is sound. The stated prediction of the program's output needs correcting.

**Smallest fix and check.** Change the publication edit and guide in section 3. Compare `testUnderAnotherRootTheResultIsNotCheckedAgainstAppleWithStatusThree`, `testOnlyTheBuiltInRootByteForByteCountsAsApples` and `testAPassUnderTheRootCountedAsApplesNamesAppleWithNoLineUnderPass` (`MalinoisTests/Item90VerifierTests.swift:1383,1427,1479`). Keep those results unchanged.

### astra-14 · Low · uncommon · VERIFIED · later
**ADR 0117 still describes the old handling of sustained activity.** With no receipt, an unsynced sustained-activity photo removed for space can now leave a pending check. See `Malinois/Services/EventStore+FullLog.swift:133–141`, `Malinois/Services/EventStore.swift:1565–1570` and `testAnUnsyncedFloodPhotoTheLimitRemovesIsMarkedOnItsEvent` (`MalinoisTests/Item281CapMarkTests.swift:42–61`), including the reload. Add a superseding note as in section 3. Keep the original decision history.

## 3. Wrong claims in the documents

The proposed wording below is mine. I treated the 1.16 store copy as proposed for publication (`store/APP_STORE_LISTING.md:98–104`), the live snapshot as 1.15 (`_LIVE_APP_STORE.md:7`), and the long reviewer notes as source material for a possible reply (`store/APP_REVIEW_NOTES.md:24–27`). The listing has little spare space, so the two store replacements shorten the copy.

**Backup badge · astra-1 and astra-2.** The guide says "the uploads this event needed completed at the last check" (`README.md:1156`), explicitly including "the photo or clip when there was one" (`README.md:1157`). The receiving phone can have only a record. Even the sending phone can complete a record-only retry after removal. For the current behavior use *Green means this phone has a synced event record. On another device it does not confirm that the original photos or clips arrived. On the recording phone, files removed before upload may also be missing.* After fixing the badges, reserve green for confirmed completion and explain the neutral label separately from the allowance case.

**Vision · astra-4.** The policy says "the frame it was comparing against is saved" (`store/PRIVACY_POLICY.md:38`), repeated as "the frame it was comparing against is saved" (`store/privacy-policy.html:90`). The same identification appears at `README.md:191,1442`, `SECURITY.md:409,1294–1295,1524–1525` and `store/APP_REVIEW_NOTES.md:77–79`. The reviewer explanation also says "No frames are stored while" (`store/APP_REVIEW_NOTES.md:169`), although the app holds a JPEG in memory. Make the distinction with disk storage explicit.

Use *Vision keeps a picture in memory from just after it set its reference. When a slow change triggers an event, the app can save that picture with the event to help explain the change. It can be much older than the event and stays on this phone unless you share the evidence.* For the screen use *View near the start of this comparison* with the picture's time, then *Vision detected a slow change affecting over a third of its reference grid.* Update the matching release check at `tools/release/checks/release-checks.json:154–155`.

The guide also says "so it can show *why* it fired" (`SECURITY.md:1523`). Only the rolling change is appended (`Malinois/Monitors/VisionDetector.swift:188–195`). In astra-4's example the entire trace is zero. See also `docs/adr/0081-a-slow-vision-trip-saves-the-view-it-compared-against.md:14–18`. Use *The trace measures short-term changes. A slow change can trigger Vision even with a flat trace.*

**Siren · astra-5.** The draft promises "a loud alarm from the iPhone's speaker, even with headphones connected" (`store/APP_STORE_LISTING.md:245`). See also `store/APP_REVIEW_NOTES.md:283–285` and the unqualified route in `store/PRIVACY_POLICY.md:50–53` and `store/privacy-policy.html:102–104`. The speaker request can fail. Use *Siren — tries to sound the alarm through the iPhone speaker. If that fails, sound may go to headphones.* Keep the explanation of the microphone indicator in the policy. The description of the recording setting should apply when that setting starts. If the older reply template is ever refreshed, correct the same promise at `store/APP_REVIEW_NOTES_FIELD.md:60`.

**Camera and screen · astra-6.** The draft says "fully black on battery, so the phone looks off" (`store/APP_STORE_LISTING.md:222`) and "dimmed on a charger, where the camera stays ready" (`store/APP_STORE_LISTING.md:222`). That's Auto with an available camera. Replace the sentence about the grace period with *After a short delay the sensors calibrate. By default, the idle screen goes black on battery and dims on a charger with the camera ready. A live camera shows REC.* The reviewer's fuller account at `store/APP_REVIEW_NOTES.md:152–162` already distinguishes modes.

**Turning alerts off · astra-7.** The policy says the switch "turns off the alerts to your other devices" (`store/PRIVACY_POLICY.md:114`) and "Turning off *Cross-device alerts* stops this." (`store/PRIVACY_POLICY.md:129`). See `store/privacy-policy.html:163–164,179` and "stops the alerts, not the uploads." (`store/support.html:308`). This skips automatic restoration and queued alerts. Use *Turning off Cross-device alerts removes iCloud alerts for this account. A device where it's still on can restore them. To keep alerts off, turn the switch off on every device. Each iPhone controls its own Watch link. Alerts already queued may still arrive. Backup has a separate switch.* Compare `README.md:514–520`.

**Checking deleted copies · astra-12.** The threshold is described as "if most of either are gone" (`store/PRIVACY_POLICY.md:173`), "if most of either are gone" (`store/privacy-policy.html:224`) and "if most of either are gone" (`store/support.html:321`). One out of one is insufficient. Use *If more than half the records in either group are missing, with at least two missing in that group, the app checks the rest. It reports missing copies and queues eligible records for the same verified account.* Preserve the backup-off qualification. `SECURITY.md:802` gives the numerical rule correctly.

**Mac verdict · astra-13.** The planned edit says "the verifier then checks against that file instead of Apple's root, and reports NOT CHECKED AGAINST APPLE in place of PASS, with exit status 3." (`tools/release/readme-edits/1.16.json:8`). The same overstatement is in `SECURITY.md:525–528`. The distinction depends on the certificate and the check's result. Use *Use the built-in root. Never rely on a certificate supplied with the bundle or by its sender. If the check otherwise succeeds under a different root, the verifier reports that it did not check against Apple and exits with status 3. A matching copy of the built-in certificate gives the usual verdict.*

**Sustained activity · astra-14.** The note says "Removing a sustained-activity file that never uploaded marks nothing" (`docs/adr/0117-a-record-past-its-allowance-reads-record-synced-the-still-stays-with-its-record-and-the-clean-ups-count.md:56`). Add *Amended for 1.16. The byte limit now applies the ordinary capture loss and pending-check rules to unsynced sustained activity too. The removal order is unchanged.*

## 4. Where I went

I followed ordinary owner actions from setup through arming, recording, interruption, recovery, backup, another device's view, a Watch notification, sharing and cleanup. I concentrated on handoffs where one part of the app can honestly report success while the next part still has work to do.

- **Starting and stopping.** I reviewed the welcome and Test Sensors routes, permission decisions, Guided Access guidance, the PIN pad's lifecycle, the recording signal and interruption handling. The pad ends its visit and checks the outstanding request before accepting a delayed answer (`Malinois/Views/PINViews.swift:915–921,962–972`). The countdown records the first five departures, writes the cap notice on the sixth and bounds the running count (`Malinois/Services/MonitoringEngine+Screen.swift:35–55`, `MalinoisTests/Item276CountdownLapseCapTests.swift:94,339`).
- **Sensors and response.** I followed motion, sound, power, proximity, touch and Vision through calibration, capture, repeat handling, alarm routing and the charger policy. Armed records filter disabled sensors and empty monitor traces at calibration (`Malinois/Services/MonitoringEngine.swift:2672–2680,2931`, `MalinoisTests/Item276ReadingsTests.swift:122,153,174,215`). The responder adds the event and requests the early upload before awaiting capture (`Malinois/Services/MonitoringTripResponder+Responses.swift:580–601,618–634`). The upload is asynchronous, so this order alone cannot promise a server receipt before the shot.
- **Storage and iCloud.** I read the journal, set-aside flow, limits, merge rules, retries, account answers, backup switch, launch and Home pulls, heartbeat and cleanup paths. The identity generation check precedes application of a lookup answer. The displayed account status has a separate freshness rule (`Malinois/Services/CloudExfiltrator.swift:1094–1120`, `Malinois/Services/CloudExfiltrator+AccountState.swift:39–75,105–110`). A later mirrored revision cannot simply supersede a first-hand record (`Malinois/Services/EventStore.swift:394–405,439–443`). The cleanup walk uses the record name and rechecks whether the chosen period still applies before sending a batch (`Malinois/Services/CloudExfiltrator.swift:2506–2515,2530–2555`, `MalinoisTests/Item280PurgeIdentityTests.swift:62–84`).
- **Alerts and evidence.** I read the notification extensions, burst handling, direct Watch relay, duplicate handling, Watch status, event sharing, bundle assembly and the Mac command's verdicts. The shared burst decision reads, decides and commits under one process lock (`MalinoisNotificationService/AlertBurst.swift:112–117`). The exporter compares current facts and attachment descriptions with the selected revision and checks the copies after writing (`Malinois/Services/EvidenceExporter.swift:63–75,130–153`). The Mac result branches match ADR 0119. The documentation issue is narrower.
- **Release.** I compared the Early-Access decision (`Malinois/Services/ProEntitlements.swift:263–267`), target versions, store text, support and policy copies, review material, decision records, the public README snapshot and its planned edits. I read the release checks and archive gate, including the separate Mac lane (`tools/release/archive-gate.zsh:56–67,98–113`). I did not treat the forthcoming screenshots, device checks, publication date or generated README as missing work in this snapshot.

**Testing blind spot.** Item 166 keeps a surviving download working. Item 265 retries a refused file while it is still on disk. Item 276 checks both screens with the allowance flag already set. The gap is the sequence connecting them. For 1.16, keep one test that takes a real two-camera row through a one-file refusal, receipt, byte trim, successful metadata retry, reload, mirror merge and one-file download. At each step compare the two screens with the actual set of local files and acknowledged cloud files.

**Limits.** I read only this folder. I used no repository, external source, build, simulator, device, test run, probe or mutation. The suite results in `_REVIEW_PROMPT_OPEN.md:103–108` are the developer's baseline. I cannot verify actual delivery, physical camera or audio behavior, production account transitions, the eventual archive, live publication or Apple's decision from this snapshot. This was a functional and documentation review. I did not conduct offensive vulnerability discovery, develop bypasses or attempt evidence forgery or cryptanalysis. The review gives no assurance against those attacks.
