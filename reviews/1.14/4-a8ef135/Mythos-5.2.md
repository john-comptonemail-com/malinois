What became of each finding: see [the page for this release](../README.md). The report below stands as its writer left it.

# Mythos review: attacks on a phone that Malinois 1.14 (92) is guarding

- **Reviewer:** Mythos 5.2, in a Claude Code session, with five Mythos 5.2 forks, one per group of attacks (hands on the phone; restarts, power and time; the network and iCloud; the PIN and settings; backups and the evidence afterwards). I re-read the cited code for every numbered attack before writing it down, and ran two of the proofs again myself.
- **Reviewed:** the folder (the review folder) (commit `a8ef135`, 2026-11-24), on 2026-11-25.
- **How things were proved:** by reading; by rules copied out of the app unchanged, compiled with `swiftc` on the Mac and run (the calibration arithmetic, the alert-burst rule as shipped, the log's count limit, the PIN's wait, the siren's ramp, the restart record's times); and by the Mac verifier built from the folder's sources and fed crafted ZIPs.
- **What could not be done here:**
  - No test ran on a simulator: this sandbox has no pseudo-terminal, so `xcodebuild test` cannot start.
  - macOS's trust service cannot be reached from the sandbox, so the verifier could accept no real certificate chain. Runs past that point used a copy with the chain check switched off; they count as a look, not as proof.
  - Nothing was tried on a real iPhone. Every statement about what iOS does is marked, with a short test.
- **The rules:** nothing in the folder was changed, no git repository was touched, no simulator was created, nothing was sent anywhere, and no key-like text was found in the folder. I opened neither the other prompts nor any other report, nor the working repository's ledger and handoff.

## Summary for the owner

**The short answer.** With the set-up the documents recommend (Guided Access with its Side Button and Volume Buttons options off, Voice Control off), nothing the forks or I tried disarms Malinois or stops its tripwires without the PIN. Touching the screen, picking the phone up or pulling the cable is recorded with a photo, apart from the limits the documents already state (a slow level lift, a cable swapped without losing power). The list of what stood up is at the end. Nothing is rated Critical.

The attacks that work go around the tripwires, in four ways:

1. **Make the phone go quiet first.** Nobody is told when an armed phone stops being heard from. That is known and stated. It is still what an informed person would do first, and three findings here make it quieter than the documents say (attacks 7 and 4, and the first line of section 12).
2. **Use what iOS leaves open beside Malinois:** a computer the phone trusts at the other end of the cable (attack 1), and perhaps Siri, an accessory's volume keys or a call (attack 3). Malinois watches none of these and records none.
3. **Use what Malinois decides once and does not say:** a jolt threshold learned from three seconds (attack 4), wrong PINs typed while disarmed (attack 5), switches someone turned off (attack 6).
4. **Use what the alerts and the evidence do afterwards:** a ZIP that shows more than the owner was told (attack 2), signed evidence that exists only on the phone itself (attack 8), alerts that go silent after three (attack 9).

| # | Attack | Who encounters this | Severity | How sure |
|---|---|---|---|---|
| 0 | Cut the phone off, then restart it or wait: nobody is told | everyday | High in effect; known and stated | the documents say so |
| 1 | A computer the phone trusts reads it over the cable; no tripwire fires | uncommon | High | code read; the iOS part untested |
| 2 | Every evidence ZIP shows when the phone was armed and disarmed, for months back | everyday | High (privacy) | read; a look with the verifier |
| 3 | The siren can be silenced and nothing records it | everyday to uncommon | Medium; High or worse if Siri acts under Guided Access | read; the iOS parts untested |
| 4 | One bump during calibration raises Motion's jolt threshold up to four times | everyday | Medium | ran |
| 5 | Wrong PINs typed while disarmed leave no trace; the owner's next PIN erases the count | everyday | Medium | read; the wait rule ran |
| 6 | The arming list says "Nothing to fix." with tripwires and the camera switched off | uncommon; adversarial as an attack | Medium | read |
| 7 | Wi-Fi up, internet gone: no alarm, no record, a late siren | uncommon | Medium | read; the iOS part untested |
| 8 | Signed evidence can be made only on the phone that recorded it | uncommon | Medium | read |
| 9 | After three alerts in a minute, later ones are silent while something trips every 2½ minutes | uncommon | Medium | ran |
| 10 | Fifty presses of the side button push the armed session's history out of the log | uncommon | Low to Medium | read; the limit rule ran |
| 11 | The clock: the owner's return checks and the Mac check trust the phone's time | adversarial | Medium | read; ran; a look |
| 12 | One line each (about twenty) | mixed | Low, or below High | mostly read |

**What to fix first.**

1. **The alert after a silence** (attack 0; your open decision for 1.15). Everything else here matters less than this.
2. **The ZIP's retention statements** (attack 2). App only, small, and it affects every owner who shares a signed event.
3. **Motion's calibration** (attack 4): a median in place of the plain spread, and the threshold written on the "armed" record.
4. **Wrong PINs while disarmed** (attack 5): one status entry and a line on Home.
5. **The arming list** (attack 6): name what is switched off. In the same round, the sentence about a computer on the cable (attack 1), since it costs only words.
6. **Around the siren** (attack 3): watch the volume while armed and write it on each alarm's record; record the app losing the screen. Run tests 2 to 5 first: if Siri acts under Guided Access, the step that tells owners to turn its voice activation off comes before all of this.
7. **A Wi-Fi with no internet** (attack 7): record heartbeats that fail while the phone reads as online; report the upload's failure before the photos are tried.
8. **The alert burst** (attack 9): one alert with sound every ten minutes.
9. **Lapses counted on one entry** (attack 10).
10. **The documents:** the sentences named under "Promise it breaks" in attacks 1, 2, 3, 4, 6 and 8.

Attacks 8 and 11, and the second half of section 12, can be stated limits; attack 8's sentence should be plain, because a stolen phone is the case owners will have in mind.

## The attacks, one by one

File paths are relative to the review folder. "Proved by reading" means I read the whole path in the code myself; "ran" means a rule was copied out unchanged, compiled with `swiftc` on the Mac and run. Nothing was tried on a real iPhone, so every statement about what iOS does says so and comes with a short test.

### 0. Cut the phone off first, then restart it or wait: nobody is told

**Who encounters this:** everyday. **Severity:** High in effect. **Already known and stated**; it is here because every other attack leans on it and because this review found three things that make it quieter.

- **Attacker:** anyone near the phone, no PIN. A router they can reach, or a jammer.
- **Steps:** (1) stop the phone's connection without touching it; (2) force a restart (volume up, volume down, hold the side button about ten seconds), or wait for the battery; (3) the phone is locked: open it with the iPhone passcode, or take it.
- **What Malinois does:** if iOS reports the network gone, the signal-loss siren sounds after 30 seconds on a phone lying still, with "Alarm on suspected attack" on (the default) and once the phone has had a network while armed (`Malinois/Services/MonitoringEngine+Jamming.swift:84-102`; 30 s at `Malinois/Services/MonitoringEngine.swift:2227`). It is a local siren only. Trips are recorded on the phone and cannot upload. After the restart nothing runs until someone opens Malinois again.
- **What the owner learns, and when:** nothing while away. No device is alerted by a phone that goes quiet. Home on another device shows "Last heard" standing still, only if the owner opens it and looks.
- **Evidence that survives:** what was recorded before the restart, on the phone only.
- **Where it is stated:** `docs/adr/0107-…md:15-16` ("Cut the network, or force a restart with the buttons, before touching an armed phone, and nobody is told"), `:156` (an alert after a silence is "1.15's open decision"), `SECURITY.md:711`, `README.md:835-841`.
- **New in this review:** a Wi-Fi with no internet behind it raises no alarm and leaves no record at all (attack 7); a jolt threshold raised at calibration lets the button squeeze pass unseen (attack 4); and the siren's default quiet start lasts as long as a forced restart takes (section 12, first line).
- **Fix first:** the alert after a silence. Until it exists, each of the three points above is worth closing by itself.

### 1. A computer the phone already trusts reads it over the cable, and no tripwire fires

**Who encounters this:** uncommon (the phone is armed while cabled to a computer it has trusted, or is moved to one). **Severity:** High. The result is in the worst class (the phone's contents read with no trip, no record and no alert); it is not rated Critical because it needs that set-up and because the iOS part is not tested.

- **Attacker:** a colleague, partner or family member who can use a computer the phone once trusted: the owner's own Mac or dock, a shared Mac at home, a work laptop. No PIN, no passcode.
- **Steps:**
  1. The phone is armed under Guided Access while charging from that computer. (Or the attacker moves the cable to it: one unplug and one plug-in, two Power events.)
  2. On the computer: import the camera roll (Image Capture or Photos), browse files, or restart the phone with a device tool.
- **What Malinois does:** the Power tripwire sees only a change between powered and on battery (`Malinois/Monitors/PowerMonitor.swift:65-73`, `:91-96`). Guided Access keeps the phone unlocked, which is the state in which iOS serves a computer it trusts. Nothing in the app looks at the port; iOS gives it no way to.
- **What the owner learns:** nothing when the phone was already on that cable. If the cable was moved: "Power / Cable" events with photos of whoever moved it. A restart sent from the computer shows later as "Monitoring interrupted", with no motion event before it.
- **Evidence that survives:** none of the reading itself.
- **How sure:** the code part is proved by reading. The iOS part I am fairly sure of for photos and file browsing, and for a restart sent from the computer; a full backup asks for the passcode on the phone on recent iOS versions. Not tested.
- **Owner's test:** arm under Guided Access while cabled to a Mac the phone trusts. On the Mac, open Image Capture: are the photos listed and importable? In Finder, does the phone appear, and does "Back Up Now" ask for the passcode on the phone?
- **Fix:** Malinois cannot detect this, so the documents and the "Before you arm" screen should say it: charge from a wall charger or a power bank while armed, never from a computer, and clear old trust with Settings → General → Transfer or Reset iPhone → Reset → Reset Location & Privacy. Correct `SECURITY.md:1943-1950`.
- **Promise it breaks:** `SECURITY.md:680` (Tier 1: "nothing they can hide"); `SECURITY.md:662-665` names plugging the phone "into a computer" as part of the threat; `SECURITY.md:1943-1950` says the undetected variant "reaches hardware that can maintain power, not data", which is true only of a computer the phone has never trusted.

### 2. Every evidence ZIP tells its recipient when the phone was armed and disarmed, for months back

**Who encounters this:** everyday (any owner who has used Malinois for a couple of months and shares one signed event). **Severity:** High (privacy). No attacker is needed.

- **Who learns it:** whoever the owner sends one signed event to (police, an insurer, a landlord, building security, or the person the evidence is about), and whoever they pass it on to.
- **Steps:** none beyond unzipping the "Malinois evidence" ZIP, or running the Mac verifier on it.
- **What Malinois does:**
  - The log has room for 100 of this phone's status entries (`Malinois/Services/EventStore.swift:154`), which is about 50 armings and disarmings. After that every new status entry removes the oldest.
  - Each time, the signer signs one "retention" statement with the phone's time to the millisecond and the app's version (`Malinois/Services/EvidenceSigner.swift:789-797`). Only the removed records' signatures are then dropped from the signature file; the statement itself stays for good (`:798-806`).
  - Every ZIP shows every retention statement in full (`Malinois/Services/EvidenceExporter.swift:115-118`), and the verifier prints each with its time (`MalinoisVerifier/MalinoisVerifier.swift:545-547`).
  - Past 500 incidents the same happens at each new incident.
- **What the recipient learns:** the time of every arming, disarming, settings change and interruption since the 100 filled, that is, when the owner leaves the phone unattended and when they come back, for the life of the installation. Between two of those times they can also count the other signatures made.
- **What the owner learns:** nothing. The app says nothing before a share, and the signature file and every ZIP grow by one statement per removal without limit.
- **How sure:** proved by reading the signer, the exporter and the verifier. The evidence fork also ran the count limit's rule (five entries added to a full budget remove five, one per add) and, with a verifier whose certificate check was switched off for the look, saw a bundle in the shape the code writes list one "retention statement, signed …" line per earlier day. Not seen on a ZIP from a real phone.
- **Owner's test:** share any signed event from the 17 Pro to the Mac, unzip it, and count the files in `statements/` that contain `"type":"retention"`. Compare their times with the days you armed.
- **Fix (app only, no format change):** let each new retention statement also name the counters of the earlier retention statements, and drop those lines from the file; the verifier's rule already accepts a key's own statement retiring its own earlier counters (`MalinoisEvidence/EvidenceVerifier.swift:317-335`). One time is then left in a ZIP, not hundreds, and the file stops growing. Until then, say it in SECURITY.md, the privacy policy and the ZIP's README.
- **Promise it breaks:** `SECURITY.md:374-378` (the rest of the log goes "only as fingerprints of what was signed, so its content stays private"); `docs/adr/0067-evidence-signings-export-bundle.md:84-86` lists what a recipient learns (that armed session's arming and disarming, the number of signatures, the versions) and not these times; nor does the ZIP's own README (`MalinoisEvidence/EvidenceBundle.swift:58-76`).

### 3. The siren can be silenced, and nothing records that it was

**Who encounters this:** everyday in Siren mode when Guided Access's Side Button option was left on or the arm ran without Guided Access (certain); for the recommended set-up it depends on what iOS allows (tests below). **Severity:** Medium for the certain parts; High or worse if the owner's test shows Siri acts under Guided Access.

What is certain, by reading:

- **Nothing watches the volume while armed.** The app reads the system volume only while arming (`Malinois/Services/MonitoringEngine.swift:1673-1680`, its only reader; called at the arm and each second of the countdown). The siren plays at that volume (`Malinois/Services/SirenPlayer.swift:10-12`). A volume turned to zero after the countdown, by any route, gives a siren nobody hears.
- **Nothing records it.** No entry says whether a siren sounded or how loud. Home's only siren notice is for an audio output another app or a call was using (`MonitoringEngine.swift:113-125`), it lives in memory only, and a later successful start clears the condition (`SirenPlayer.swift:352`). After a silent siren the Event Log reads exactly as after a loud one.
- **Nothing records the app losing the screen without leaving it.** Only a move to the background is recorded; the "inactive" state (Siri, the Guided Access passcode screen, a call banner, a system alert) is ignored on purpose (`Malinois/Views/RootView.swift:77-83`). While it lasts a cover lies over the window (`Malinois/MalinoisApp.swift:368-381`, `:390-411`), and touches go to iOS, not to the Touch tripwire.
- **One press of the side button silences a sounding siren** when Guided Access's Side Button option is on, or with no Guided Access (a swipe home does the same). The app's only background mode is remote notifications (`Malinois/Support/Info.plist`), so iOS stops its sound the moment it leaves the screen. Malinois writes "Monitoring interrupted" (`MonitoringEngine.swift:862-871`) and does nothing for the alarm; when the app returns, a trip's overdue alert window ends (`MonitoringEngine.swift:1791-1800`, `:1816-1827`). The documents say a press suspends monitoring; none says it stops the siren.

What rests on iOS (not tested):

- **Siri.** `SECURITY.md:1275-1278` records that in the owner's own checks "Siri has appeared without interrupting Malinois", and `Malinois/Models/Event.swift:1064-1068` says a call or Siri can take the app off the screen under Guided Access. If Siri answers to a voice there, then from across the room, with no touch and no movement: "turn the volume all the way down" (silent siren), "turn on Airplane Mode" (no uploads, no alerts), "restart this iPhone", "read my last message". With the default settings (Sound tripwire off) none of it leaves a record.
- **Volume keys that are not the phone's own buttons:** a wired headset's remote, a USB-C or Bluetooth keyboard's volume keys, AssistiveTouch's menu if the owner uses it. Guided Access's Volume Buttons option is about the phone's buttons; whether it stops these is unknown.
- **A call.** While a call rings or is answered, iOS refuses the siren the audio; the player tries again every 5 seconds and fails quietly (`SirenPlayer.swift:211-226`, `:363-373`).

- **What the owner learns:** nothing about the volume or the lost screen. "Monitoring interrupted" for the side-button press, without a word about the siren.
- **Owner's tests** (Guided Access on, Side Button and Volume Buttons off, Siren mode, armed):
  1. Say "Hey Siri, turn the volume all the way down", then "turn on Airplane Mode", then "read my last message". Does Siri appear? Does each act?
  2. Plug in a wired headset or a keyboard and press its volume keys while the siren sounds.
  3. With AssistiveTouch on before arming: is its button on screen while armed, and do its Volume, Lock Screen and Restart items work?
  4. Call the phone while the siren sounds. Does it go quiet while ringing, and can the call be answered?
  5. Press the Action button and Camera Control. Does anything open or change?
- **Fix:**
  - Watch the volume, the audio output, calls and more than a second or two of lost screen during an armed session, and record each as an event (a volume turned down while armed is tampering, worth a photo and an alert).
  - Write the volume and the output on each alarm's record ("Siren sounded at 0% volume").
  - Keep the siren sounding through a lock press: the audio background mode while an alarm sounds. That is an architectural choice (it also lets Motion and Power go on during the lapse), so it is the owner's to rule on.
  - If test 1 shows Siri acts: a step beside the Voice Control one, "turn off Siri's voice activation before you arm".
- **Promises it breaks:** in the app, `Malinois/Views/OnboardingViews.swift:399` ("Calls and Siri are restricted") and `:427` ("With Volume Buttons turned off in its Options, the siren can't be turned down"); `store/support.html:196-199`, `:333-335` ("so nobody can turn it down"); `SECURITY.md:1402` ("The alarm is silenced only by the PIN"); `SECURITY.md:1791` (Voice Control as "the one accessibility feature" Guided Access leaves running: AssistiveTouch, Switch Control and Full Keyboard Access are named nowhere in the documents). `SECURITY.md:1913-1914` does say the volume is not read once monitoring starts.

### 4. One bump during the three seconds of calibration dulls Motion's jolt detection for the whole armed session

**Who encounters this:** everyday to uncommon (the owner's own hand still on the phone or the table, a door, a cup set down, as the countdown ends). **Severity:** Medium. **Ran.**

- **Attacker:** none needed; a bystander at the arm can also do it on purpose with one knock on the desk.
- **What Malinois does:** the resting noise is the plain standard deviation of the 60 samples of the 3-second calibration, capped at 0.05 g (`Malinois/Monitors/MotionMonitor.swift:191`, `:234-241`, `:245-247`). The jolt threshold is that noise times 5 at Medium, never under 0.06 g (`:171-186`, `:337-338`). It is learned once per arm and never corrected.
- **Result of the run** (the same arithmetic):

  | Calibration | Noise learned | Jolt threshold at Medium (High / Low) |
  |---|---|---|
  | Quiet table | 0.005 g | 0.06 g (0.03 / 0.12) |
  | One sample of 0.15 g | 0.019 g | 0.094 g (0.057 / 0.17) |
  | Two samples (a tenth of a second) of 0.30 g | 0.05 g (the cap) | 0.25 g (0.15 / 0.45) |

- **Effect:** a knock on the table, the phone slid, a cable pushed in, or the buttons squeezed for a forced restart on a phone lying flat can stay under 0.25 g. The tilt check (3 degrees at Medium) is not affected, so an ordinary pick-up still trips.
- **What the owner learns:** nothing. The "Calibrated" card shows for 6 seconds after the owner has walked away (`Malinois/Views/ArmingView.swift:448-476`); its label for a high reading is "Unsteady - may false-trip" (`MonitoringEngine.swift:1611-1617`), which points the wrong way: a high reading means misses. Nothing goes on the "armed" record, the arming list or Home. An automatic re-arm after an interruption calibrates with whoever is at the phone.
- **How sure:** proved by reading and by running the arithmetic. What a real knock measures on the owner's table is a 30-second check in Test sensors.
- **Fix:** a robust estimate (the median, as Sound and Vision already use: `Malinois/Monitors/AudioMonitor.swift:214`, `Malinois/Monitors/VisionDetector.swift:156`); write the session's thresholds on the "Monitoring armed" record; show a raised one in the arming list's words; reword the card.
- **Promise it breaks:** `README.md:916` ("a light table bump trips motion"), `README.md:1027` ("Should trip on a light tap").

### 5. Wrong PINs typed while disarmed leave no trace, and the owner's next PIN erases the count

**Who encounters this:** everyday (a housemate, partner or colleague near the phone while it is disarmed and unlocked). **Severity:** Medium.

- **Attacker:** no credentials. Repeated short access to the disarmed phone.
- **Steps:** on Home tap Event Log (or Settings, Test sensors, or ARM after 14 days), type four wrong PINs, cancel, put the phone back. Repeat after the owner has next used their PIN.
- **What Malinois does:**
  - Only the armed screen's pad records a wrong PIN (`Malinois/Views/ArmedView.swift:49`). Every other pad only counts toward the wait: `Malinois/Views/HomeView.swift:220`, `Malinois/Views/SettingsView.swift:882`, `Malinois/Views/ArmingView.swift:671` (the pad that stops an automatic re-arm), `Malinois/Views/PINViews.swift:356`, `Malinois/Views/SetAsideLogView.swift:110`.
  - Four wrong entries cost nothing; the fifth brings 30 seconds, doubling to one hour (`Malinois/Services/KeychainService.swift:50`, `:484-491`).
  - A correct PIN deletes the count and the wait, silently (`KeychainService.swift:391`, `:500-506`).
- **What the owner learns:** nothing: no record, no photo, no alert, no line on Home. The only sign is a wait still running when they next type.
- **Why it matters:** four guesses between each of the owner's own entries, for ever, never seen. A PIN read from four smudges on the glass (24 orders; the pad's scramble is off by default) falls in about a week of daily tries; a PIN partly seen, sooner. And on a phone armed without Guided Access, closing Malinois twice within 90 seconds ends the automatic re-arm (`MonitoringEngine.swift:795-799`) and leaves these silent pads in place of the photographed one.
- **How sure:** proved by reading. The pin fork ran the copied wait rule: eleven guesses fit in about 64 minutes, then one an hour.
- **Owner's test:** type three wrong PINs at Home's Event Log button, cancel, enter the right one later, and look for any sign anywhere.
- **Fix:** store the number and the times of wrong entries since the last correct one. When a correct PIN clears them, write one status entry ("Wrong PIN entered 6 times while disarmed, the last at 02:14"), upload it like the others, count it on Home's button and show a line on Home. No camera is needed.
- **Promise:** none broken in words. `SECURITY.md:175-176` gives the reason "the phone is disarmed and in the owner's hands", which is not true of these people; `docs/adr/0041-…md:21-23` reckons months of guessing on the ground that "every attempt on the armed pad is recorded and photographed"; these attempts are on the other pads, and are neither.

### 6. The arming list says "Nothing to fix." when tripwires and the camera are switched off

**Who encounters this:** adversarial as an attack (it needs the PIN, watched or guessed by attack 5); uncommon as the owner's own forgotten switch. **Severity:** Medium.

- **Attacker:** someone with the PIN and the disarmed phone for a minute.
- **Steps:** Home → Settings → PIN. Switch off Device motion, Power / Cable, Proximity and Camera, set the response to Stealth, tap Done.
- **What Malinois does:**
  - Closing Settings writes quiet status entries, such as "Device motion tripwire switched off in Settings" (`Malinois/Services/MonitoringEngine+SettingsGuard.swift:98-108`). They raise no alert, and Home's "Event Log (N new)" never counts status entries (`Malinois/Services/EventStore.swift:672-678`).
  - At the owner's next arm, the list has no line for a tripwire that is off, for the Camera switch off, or for Stealth (`Malinois/Models/ArmCheck.swift:164-170`, `:245-258`; the camera's line exists only for a refused permission, `MonitoringEngine.swift:1430-1438`, and for Vision, `ArmCheck.swift:280-290`). With nothing else wrong it reads "Nothing to fix." (`ArmCheck.swift:270`; `Malinois/Views/ArmingView.swift:548-553`).
- **Result:** in the next armed sessions only a touch on the screen trips. Lifting, unplugging or carrying the phone records nothing, and a touch records an event with no photo and shows no warning.
- **What the owner learns:** only by opening the Event Log and reading the status lines.
- **How sure:** proved by reading.
- **Owner's test:** switch Device motion and Camera off, close Settings, tap ARM, read the list.
- **Fix:** list what is off ("Device motion tripwire is off", "Camera is off: no photo or clip will be taken") or what changed in Settings since the last armed session (the comparison exists already, `Malinois/Models/ProtectionSettings.swift`); count settings changes on Home's button. This is narrower than the full summary `docs/adr/0101-…md:99` decided against.
- **Promise it breaks:** `README.md:377-381` (the arming screen "lists what won't work in this armed session").

### 7. A Wi-Fi that stays connected but passes nothing: no alarm, no record of the cut, and a late siren

**Who encounters this:** uncommon. It needs no attacker: a hotel Wi-Fi that falls back to its sign-in page, or a router whose internet line fails, on a phone with no cellular data (the spare iPhone without a SIM that `README.md` describes for watching a room). **Severity:** Medium.

- **Attacker version:** unplug the router's internet cable and leave the Wi-Fi up; or bring an access point with the name of a network the phone knows.
- **What Malinois does:**
  - "Online" means iOS reports a usable path (`Malinois/Services/ConnectivityMonitor.swift:61-62`). The signal-loss alarm starts only from an offline report (`Malinois/Services/MonitoringEngine+Jamming.swift:40-48`): here there is none, so no alarm and no "Signal loss" entry.
  - Each five-minute heartbeat is tried, fails, and the failure is dropped (`Malinois/Services/MonitoringCloudCoordinator+Transfers.swift:102-112`; `Malinois/Services/CloudExfiltrator.swift:1916`). The five-minute check finds nothing waiting (`Malinois/Services/MonitoringEngine+ArmedCheck.swift:17-24`). Nothing is written on the phone.
  - At a trip, the response made for an outage needs the path down for 2 seconds (`MonitoringEngine.swift:2367-2371`), so it does not apply. The upload's failure does sound the siren (`MonitoringCloudCoordinator+Transfers.swift:207-222`; `MonitoringEngine.swift:2304`), but only after the record's save and then each photo's save have each failed (`CloudExfiltrator.swift:763-787`). Each save tries three times, 20 seconds each when nothing answers (`CloudExfiltrator.swift:2572`, `:2956`, `:3161`). When the network swallows everything that is two to four minutes after the trip; when it refuses at once, seconds.
  - Once a real outage has started the siren, any Wi-Fi coming back stops it, even one that passes nothing (`MonitoringEngine+Jamming.swift:21-26`, `:174-185`).
- **What the owner learns:** nothing while away. Afterwards the events on the phone read "Local only", and a "Signal loss" entry is timed at the siren, not at the cut. If nobody touched the phone, nothing anywhere says iCloud was out of reach for the night.
- **How sure:** the path is proved by reading; the times are arithmetic from the constants. Rests on iOS: that it reports a path for a Wi-Fi with no internet (`SECURITY.md:1403-1405` describes that state), and how quickly iCloud gives up there.
- **Owner's test:** phone in Airplane Mode with Wi-Fi on, armed in Alert with "Alarm on suspected attack" on. Pull the router's internet cable, leave the Wi-Fi up, wait ten minutes, bump the phone, time the siren. Then read the log for any sign of the ten minutes.
- **Fix:** report the failure when the record's save fails, before the photos' saves; write a status entry when several heartbeats in a row fail while the phone reads as online, and another when they go through again. Whether that should also sound is the owner's decision (ADR 0020 says a gap never does).
- **Promise:** none broken outright: `SECURITY.md:1410-1411` says "a reported path also does not prove CloudKit is reachable". The delay, the missing record and the look-alike Wi-Fi are not stated. The listing's "Detects a total signal blackout" does not cover this case.

### 8. Signed evidence can be made only on the phone that recorded it

**Who encounters this:** uncommon (the phone is stolen, lost, wiped, or Malinois is deleted from it), which is the case signed evidence matters most for. **Severity:** Medium.

- **Attacker:** a thief, or anyone at the unlocked home screen who deletes the app.
- **What Malinois does:** the signatures are in a file beside the event log (`Malinois/Services/EventStore.swift:293`) and are never uploaded: the upload code has nothing for them. A record that comes back from iCloud, on another device or on the same phone after a reinstall, counts as another device's copy, which the signer never signs (`Malinois/Services/EvidenceSigner.swift:549`, `:581`). Share offers no ZIP for it and shows no line saying so (`Malinois/Views/EvidenceBundleItem.swift:268-277`).
- **What the owner learns:** nothing at the time. Later, on the iPad or a new phone, Share sends the photo and no "Malinois evidence" ZIP, without a word.
- **Evidence that survives:** with Pro, the records and photos in iCloud. No checkable ZIP can ever be made for them, from any device.
- **How sure:** proved by reading.
- **Owner's test:** on the iPad mini, share an event the 17 Pro recorded.
- **Fix:** state it plainly in SECURITY.md and the support page ("a signed ZIP can be made only on the iPhone that recorded the event, while Malinois and its log are still on it"), and add a line after a share of another device's copy. Uploading each record's signatures with it would close it; that is a design decision for the owner.
- **Promise:** not broken in words (`store/PRIVACY_POLICY.md:119-120` says the signatures "stay there with the event log"; `SECURITY.md:419`), but the listing offers "Signed evidence you can export for building security or police" (`store/APP_STORE_LISTING.md:169`), and the police are who an owner goes to after a theft.

### 9. After three alerts in a minute, every later alert is silent for as long as something trips at least every 2½ minutes

**Who encounters this:** uncommon. **Severity:** Medium. **Ran.**

- **Attacker:** anyone who can trip a sensor again and again without the PIN, also from outside the room (a noise for the Sound tripwire, the power at the socket). It also happens with nobody intending it: a room that is not still.
- **Steps:** (1) three trips inside a minute, at a time the owner will take for nothing much; (2) one trip at least every 2½ minutes from then on; (3) handle the phone.
- **What Malinois does:** each trip uploads and alerts. On each receiving device the fourth alert and all after it arrive at iOS's passive level, without sound, with the words "one of many alerts arriving at once", while each follows the one before by less than 150 seconds (`MalinoisNotificationService/AlertBurst.swift:20-25`, `:62-68`, `:97-112`; `MalinoisNotificationService/NotificationService.swift:44-48`). Nothing else ends the quiet: the rule says so itself ("however long it runs"). The watch applies the same rule on both its paths.
- **Result of the run** (the shipped `AlertBurst.swift`, unchanged):
  - three trips, then one every 140 s for 8 hours: 208 alerts, 3 with sound, 205 silent;
  - three trips, one every 140 s for 3 hours, then five trips of real handling: all five silent;
  - control, a gap of 150 s: the next alert has sound again.
- **What the owner learns:** three alerts with sound, then a growing pile in Notification Center that makes no sound and does not light the screen. Every event and photo is uploaded and is in the log.
- **How sure:** the rule is proved by running it. How iOS shows a passive alert was not tested here.
- **Owner's test:** three trips in a minute, then one every two minutes for ten minutes, with the iPad and the watch beside you.
- **Fix:** let one alert through with sound every ten minutes while a burst runs, on all three paths. A re-upload of hundreds of records, which the rule was made for, would then sound once more per ten minutes at most.
- **Promise:** the rule is documented (`SECURITY.md:1563-1567`, `README.md:500-504`, `docs/adr/0061-…md:79-82`); that it has no end, and that someone can use it, is not, and it is not in "Limits to understand".

### 10. Fifty presses of the side button push the armed session's own history out of the log

**Who encounters this:** uncommon (Guided Access with its Side Button option left on, which Malinois cannot check, or an arm without Guided Access). **Severity:** Low to Medium.

- **Attacker:** anyone at the armed phone, no PIN.
- **Steps:** press the side button twice (lock, wake), fifty times over; a few minutes. Without Guided Access: swipe home and back.
- **What Malinois does:** each time the app leaves the screen it writes one interruption entry (`Malinois/Services/MonitoringEngine.swift:862-871`, `:888-900`) and each return one "resumed" entry (`Malinois/Services/MonitoringEngine+Screen.swift:103-108`), with no limit per armed session. Both count in this phone's 100 status entries (`Malinois/Services/EventStore.swift:154`, `:797`), oldest out first (`:904-931`). Fifty pairs remove everything older: the armed session's own "Monitoring armed", an earlier disarm, a PIN change, a settings change.
- **What the owner learns:** the 100 entries themselves and an alert for each interruption, so the handling shows. What was pushed out does not: on Pro only removals not yet uploaded are reported (`Malinois/Services/MonitoringEngine+Retention.swift:29-30`), on the free tier nothing.
- **Evidence that survives:** every trip's record and photo (a separate budget of 500); on verified Pro, iCloud's copies of the removed entries.
- **How sure:** proved by reading; the restart fork ran the copied limit rule (100 new entries removed all five older ones).
- **Fix:** count the repeated lapses of one armed session on one entry, as cancelled countdowns already are; never remove the live armed session's "armed" entry.
- **Promise:** the budget is stated (`SECURITY.md:191-197`); that someone without the PIN can fill it in minutes is not.

### 11. The clock: the owner's two return checks, and the Mac check, take the phone's time on trust

**Who encounters this:** adversarial (the first part needs the iPhone passcode, the second the unlocked, disarmed phone). **Severity:** Medium. Below High, so a stated limit would do; both fixes are small.

**(a) The two checks in "When you come back" can be made to pass.**

- **Steps:** forced restart; unlock with the passcode; use the phone; set the clock back by the time that has gone; open Malinois, which re-arms by itself without the PIN; leave Malinois, put the clock right.
- **What Malinois does:** "Armed for" above the pad is now minus the armed session's start, both read from the phone's clock (`Malinois/Views/ArmedView.swift:212-214`; `MonitoringEngine.swift:1649-1650`); "Last armed" on Home the same (`MonitoringEngine.swift:2040-2043`; `Malinois/Views/HomeView.swift:437-440`). The restart's own record loses its true time: the time monitoring last ran, saved before the restart, is cut down to "now" when it lies ahead of the moved clock (`Malinois/Services/MonitoringEngine+ArmedCheck.swift:106-112`). Home's "Recovered an interrupted armed session" line is cleared by the re-arm itself (`MonitoringEngine.swift:639`, `:2421`).
- **What the owner learns:** both quick checks read as expected (the restart fork ran the arithmetic: armed at 09:00, restarted at 12:00, back at 17:00, "Armed for" reads the full eight hours). A careful owner still finds, in the Event Log: the restart's entry with a wrong time, a second "armed", an interrupted and resumed pair, a "clock moved" entry; and, on Pro, the alert.
- **Fix:** measure "Armed for" and the duration on a clock no setting moves; when the saved last-ran time is later than now, keep it and say the clock was set back while Malinois was not running; show "re-armed itself at 12:04 after an interruption" above the pad and on Home until the Event Log has been opened.
- **Promise:** `SECURITY.md:97-107` gives the two checks without saying a changed clock defeats them.

**(b) A backdated event passes the Mac check without a word.**

- **Steps:** on the unlocked, disarmed phone set the date back in iOS Settings, tap ARM, stage an event, then force a restart. No PIN is asked as long as the false time is later than the owner's last correct PIN and within 14 days of it (`Malinois/Services/MonitoringArmingFlow+PIN.swift:13-16`); further back, the PIN is asked. A clock changed while disarmed leaves no entry (`Malinois/Services/MonitoringEngine+ClockWatch.swift:20-22`).
- **What the verifier does:** it prints each signing time and compares none (`MalinoisEvidence/EvidenceVerifier.swift:215-255`; `MalinoisVerifier/MalinoisVerifier.swift:539-559`), though Apple's certificate dates the key (`EvidenceVerifier.swift:75-79`) and the counters give the true order.
- **How sure:** proved by reading. The evidence fork's look, with the certificate check switched off: a key certified on 2026-11-01, a statement at counter 4 signed 2026-11-10, the event at counters 5 to 7 "signed" 2026-06-14: PASS, nothing said.
- **Fix:** in the verifier, report a statement signed before its key's certificate began, and a signing time that goes back as the counters go up.
- **Stated in general:** `SECURITY.md:409` ("every time in the bundle is the phone's").

### 12. One line each

Everyday or uncommon, Low:

- **The siren's default quiet start lasts as long as a forced restart takes.** 15% of the volume for 10 seconds, half by 14, full at 20 (`Malinois/Services/SirenPlayer.swift:237-241`, `:262-267`; the physical fork ran it). Fix: stay quiet only while a disarm is under way (a finger held down, or the pad open with recent keys); otherwise full after about 3 seconds.
- **"You (disarm)" is said of whoever types the right PIN,** and those rows are drawn at half strength (`Malinois/Views/EventLogView.swift:302-305`, `:332`). Fix: "at a disarm with the PIN", not dimmed.
- **The Volume Buttons step shows only in Siren mode** (`Malinois/Views/ArmingView.swift:29-43`, `:302`), though the siren can sound in Alert and Stealth with "Alarm on suspected attack", which is on by default (`Malinois/Models/ArmCheck.swift:274`).
- **A battery that runs flat leaves no warning** (stated, `SECURITY.md:492-493`). Fix: a quiet "battery low" entry at about 10% and 5% while armed and not charging.
- **A phone with 500 incidents of its own shows nothing of another device's incident** (`Malinois/Services/EventStore.swift:623-640`, `:904-931`; the network fork ran it). Known (`docs/adr/0088-…md:45-46`), but `README.md:823-825` promises "Open the Event Log on the phone you carry to see which phone and tripwire".
- **A change of the device's label leaves no record** (`README.md:235-237`), though the label names the device in the log.
- **The Proximity tripwire does nothing on a device without the sensor** (an iPad), and nothing says so (`Malinois/Monitors/ProximityMonitor.swift:46-63`).
- **The verifier prints when a record was signed, not when the event started,** and prints "a App Store build" (`MalinoisVerifier/MalinoisVerifier.swift:539-544`, `:708-712`).
- **Offline, the 2 GB limit removes the oldest waiting clip first** (stated, `SECURITY.md:1119-1127`, `:1145-1150`): in a long handling that is the first capture, the one that shows who came. Consider sparing the first captures of an armed session.
- **Documents:** `SECURITY.md:383-384` and the ZIP's README point to README's "Checking an evidence bundle", which the repository's `README.md` does not have (the public one does, `_PUBLIC_README.md:177-190`); `SECURITY.md:833` says the wait "cannot be skipped by anyone", while a restart clears it for someone with the passcode (`Malinois/Services/KeychainService.swift:568-573`).

Rare compound or adversarial, below High (stated limits, or to be stated):

- **Change PIN needs only the PIN** (`Malinois/Views/SettingsView.swift:869-892`; stated, `SECURITY.md:695`): the owner's only way back is a reinstall, which deletes the phone's own log. Fix: device authentication there too, as for turning backup or alerts off.
- **A crafted ZIP can stall the verifier** for minutes to hours (`MalinoisEvidence/EvidenceCBOR.swift:136-139`, read before any check, `EvidenceVerifier.swift:142`; the evidence fork ran it: about 16 s per 1 MB file, per key the index lists). It never passes. Fix: refuse a map of more than a few dozen entries.
- **Each signature's kind of build is read and never shown** (`MalinoisEvidence/EvidenceVerifier.swift:192-193`; only the key's is printed).
- **The pad left open:** if the owner returns within 150 seconds of someone opening the pad and types the PIN on it, that person's events are marked as the owner's (`Malinois/Services/DisarmEntryCoordinator.swift:164-182`).
- **Several response timers read the phone's clock** (flood photos, the pad's quiet window, two jamming checks: `Malinois/Services/MonitoringTripResponder+Responses.swift:321-342`, `:374-386`; `DisarmEntryCoordinator.swift:98-102`). It needs the clock moved while Malinois stays in front.
- **A phone clock set back more than an hour** turns alerts relayed to its own watch into one tap and then silent counts (`Malinois/Models/WatchAlertMessage.swift:68-70`; the network fork's reading).
- **With the owner's Apple ID:** Find My's Lost Mode locks the armed phone (recorded as a lock, alerted once, then nothing is watched), and Erase removes its log. Not in the documents; rests on iOS.
- **Alerts switched off from another of the owner's devices** are not noticed by an armed phone (stated, `README.md:478-486`).

## Tests on a real phone

Each settles something the code cannot. Unless a test says otherwise: the 17 Pro, armed under Guided Access with its Side Button and Volume Buttons options off.

1. **A trusted computer (attack 1).** Arm while cabled to a Mac the phone trusts. In Image Capture, are the photos listed and importable? In Finder, does the phone appear, and does "Back Up Now" ask for the passcode on the phone?
2. **Siri (attack 3).** Say "Hey Siri, turn the volume all the way down", then "turn on Airplane Mode", then "read my last message". Does Siri appear, and does each act? Afterwards, does the Event Log show anything?
3. **Other volume keys (attack 3).** In Siren mode with the siren sounding, press the volume keys of a wired headset or a keyboard. With AssistiveTouch switched on before arming: is its button on screen while armed, and do its Volume, Lock Screen and Restart items work?
4. **A call (attack 3 and section 12).** Call the phone while the siren sounds: does it go quiet while ringing, and can the call be answered? Armed and quiet, send it a text and call it: does its own ring or buzz produce a "Device motion" or "Sound" event?
5. **The Action button and Camera Control.** Press each while armed. Does anything open or change?
6. **Calibration (attack 4).** Arm, and knock once on the table while "Calibrating sensors…" shows. Read the card. Then bump the table as you would to test Motion: does it trip?
7. **Wrong PINs while disarmed (attack 5).** Type three wrong PINs at Home's Event Log button, cancel, enter the right one later. Look for any sign anywhere.
8. **The arming list (attack 6).** Switch Device motion and Camera off, close Settings, tap ARM, read the list.
9. **A Wi-Fi with no internet (attack 7).** Airplane Mode with Wi-Fi on, Alert mode, "Alarm on suspected attack" on. Pull the router's internet cable, leave the Wi-Fi up, wait ten minutes, bump the phone and time the siren. Read the log for any sign of the ten minutes.
10. **The ZIP (attacks 2 and 8).** Share a signed event from the 17 Pro to the Mac, unzip it, and count the files in `statements/` that contain `"type":"retention"`; compare their times with the days you armed. Then, on the iPad mini, share an event the 17 Pro recorded: does a "Malinois evidence" ZIP go, and does anything say why not?
11. **The alert burst (attack 9).** Three trips in a minute, then one every two minutes for ten minutes, with the iPad and the watch beside you.
12. **The side button (attack 10).** With Guided Access's Side Button option on: lock and wake five times, disarm, count the entries. In the same test: after a lock of half a minute and a wake, does the right PIN still disarm? (The PIN's Keychain items can be read only while the phone is unlocked, `Malinois/Services/KeychainService.swift:728`; if iOS seals them there, the pad refuses every PIN without a word.)
13. **iCloud's data deleted elsewhere.** On the iPad, Settings → iCloud → Manage Account Storage → Malinois → Delete Data from iCloud; then check on the watch app's screen whether the tamper alert still exists. If iOS removes the alert subscriptions too, alerts stop until the next arm, reconnection or test alert. (This deletes iCloud's copies; the phone uploads them again at its next launch, as in your earlier check.)
14. **A launch before the first unlock.** Arm, force a restart, do not unlock, send a test alert from another device, wait a minute, unlock, open Malinois. The settings should be as they were, the restart's entry present, and the re-arm countdown should start. (`docs/adr/0055-…md:41-42` says that whether iOS starts the app before the first unlock could not be confirmed.)

## What was not covered

- Nothing ran on a simulator or a real iPhone (above).
- A real Apple certificate chain through the unchanged verifier: the sandbox cannot reach macOS's trust service.
- The camera code's crash paths: one fork was stopped by a safety check while reading them in connection with the known 1.15 camera item, and another read `CameraController.swift` in outline only.
- The set-aside log's Share and Delete, and the check of downloads against what the phone signed (ADR 0074), were skimmed only.
- The watch app beyond its alert paths, and `tools/release`, were not reviewed.
- The items the brief lists as known and planned for 1.15 are left out on purpose.

## What Malinois stops

Attacks the forks and I tried that fail. The line references here are the forks'; I re-read a sample of nine and each pointed at the code described.

At the armed phone, without the PIN:

- A touch or a hold cannot silence a sounding alarm; more trips only extend it (`Malinois/Services/MonitoringEngine.swift:1756-1761`; `Malinois/Services/MonitoringTripResponder+Responses.swift:27-41`).
- Detection runs all through PIN entry, and an open pad by itself suppresses nothing (`MonitoringTripResponder+Responses.swift:42-48`; `Malinois/Services/DisarmEntryCoordinator.swift:88-102`).
- The pad opens only after a real 5-second press, and the press-down is already a Touch trip with a photo (`Malinois/Views/ArmedView.swift:81-85`, `:155-166`).
- Every wrong PIN on the armed pad is a record first, then a photo from the front camera, uploaded and alerted (`Malinois/Services/MonitoringTripResponder+WrongPIN.swift:16-40`).
- Tilting the phone a little at a time does not get past Motion: only a trip moves its reference, and 15 degrees in total always trips (`Malinois/Monitors/MotionMonitor.swift:264-269`, `:294-299`, `:331-334`).
- A trip during a capture joins that capture's record (`MonitoringTripResponder+Responses.swift:37-41`, `:682-684`), and a flood of trips still takes a photo every 20 seconds (`:327-342`, `:385-390`).
- In Siren mode the siren stays on the phone's own speaker when headphones or Bluetooth connect (`Malinois/Services/SirenPlayer.swift:40-43`, `:429-450`), and returns at full volume after an interruption (`:503-523`).
- A microphone that is down is not read as a quiet room (`Malinois/Monitors/AudioMonitor.swift:286-292`), and a stalled camera cannot stop detection (`Malinois/Services/EvidenceCapturePipeline.swift:233-255`).
- Guided Access ending while armed is recorded at once (`Malinois/Services/MonitoringEngine+AuditRecords.swift:129-135`).
- The sensors already run under the "Calibrated" card (`Malinois/Services/MonitoringArmingFlow+Transitions.swift:174-192`), and a cable or a cover changed during a lapse trips on return (`Malinois/Monitors/PowerMonitor.swift:57-63`; `Malinois/Monitors/ProximityMonitor.swift:76-88`).
- A short jam cannot use up the signal-loss alarm: it is ready again when the network returns (`Malinois/Services/MonitoringEngine+Jamming.swift:174-185`).

Restarts, the app's own life and the clock:

- A restart or a kill is recorded at the next launch, a restart told from the app ending, and dated to within five minutes of the stop (`MonitoringEngine.swift:590-709`; `Malinois/Services/MonitoringEngine+ArmedCheck.swift:17-24`).
- The automatic re-arm shows a countdown, stops only with the PIN, runs only on screen, and never on default settings or behind a PIN recovery (`MonitoringArmingFlow+Transitions.swift:198-210`; `MonitoringEngine.swift:706-708`, `:776-787`).
- A countdown that was killed is recorded and never arms silently (`MonitoringEngine.swift:621-631`).
- A trip's record reaches the journal before anything else happens, and a launch before the first unlock waits: it never sets the log or the settings aside or writes over them (`Malinois/Services/EventStore.swift:387`, `:2010-2091`, `:3489-3497`; `Malinois/Models/AppSettings.swift:479-483`).
- A changed clock cannot shorten the PIN's wait (`Malinois/Services/KeychainService.swift:453-463`, `:568-576`); a clock set back makes the ARM tap ask for the PIN (`Malinois/Services/MonitoringArmingFlow+PIN.swift:13-16`); a jump of a minute or more while armed is recorded (`Malinois/Services/ClockWatch.swift:62-80`).
- The app's code has no crash-on-failure construct outside a test-only check (my search: one `preconditionFailure`, inside `#if DEBUG`, `EventStore.swift:4126-4136`).

The network, iCloud and the alerts:

- An upload counts only when iCloud confirms each record (`Malinois/Services/CloudExfiltrator.swift:3072-3087`), and a save that stalls is cancelled after 20 seconds and counted as a network failure, so it can neither hang the queue nor mute the alarm (`:2946-2994`).
- A full iCloud or any other refusal never sounds the siren (`Malinois/Services/MonitoringCloudCoordinator+Transfers.swift:264-272`).
- A copy from iCloud never replaces this phone's own record and cannot push one out of the log (`EventStore.swift:473-474`, `:904-931`); made-up dates, thumbnails and kinds are bounded or dropped (`CloudExfiltrator.swift:1331`, `:1391`, `:1409-1414`, `:1568-1586`).
- The phone's clock cannot aim the iCloud clean-up at fresh evidence: the cut-off comes from Apple's time, with a 30-day floor (`CloudExfiltrator.swift:2275-2292`).
- Turning alerts off for the account needs device authentication, and nothing automatic removes them (`CloudExfiltrator.swift:3196-3202`).
- Alert texts are fixed sentences and the alert extensions read no record (`CloudExfiltrator.swift:3207-3218`; `MalinoisNotificationService/NotificationService.swift:17-32`); an alert arriving on an armed phone shows nothing on its screen (`Malinois/MalinoisApp.swift:261-271`).
- From Home without the PIN, at most one test alert and one "cancelled" alert a minute (`Malinois/Models/TestAlert.swift:175-180`; `MonitoringEngine.swift:2065-2069`).

The PIN and the settings:

- The PIN is stored as a salted hash of 120,000 rounds, on this device only, and compared in constant time (`KeychainService.swift:48-49`, `:399-414`, `:728`). The wait after wrong entries survives closing the app and a reinstall.
- Face ID never opens the disarm, Settings, Change PIN, the stop of a re-arm or a set-aside log's Delete (`Malinois/Views/HomeView.swift:83-88`), and is tied to the faces enrolled when it was turned on (`Malinois/Models/BiometricBinding.swift:64-83`).
- "Forgot PIN?" exists only after a reinstall, needs device authentication, and refuses under Guided Access (`Malinois/Views/PINViews.swift:448-488`).
- Turning backup or alerts off needs device authentication beyond the PIN (`Malinois/Views/SettingsView.swift:675-691`).
- No screen deletes an event; a set-aside log's Delete asks for the PIN each time and writes an entry (`Malinois/Views/SetAsideLogView.swift:86-115`).
- Screens opened with the PIN close when the app leaves the foreground (`HomeView.swift:250-260`).
- Test sensors cannot swallow an armed session (`MonitoringArmingFlow+Transitions.swift:18`).
- The app has no URL scheme, shortcut, widget or file sharing (`Malinois/Support/Info.plist`).

The evidence ZIP and the Mac verifier:

- A forged or altered record without a Malinois key fails: Apple's chain, the app's identity, the key's first counter, the signature and every byte of the record and its attachments are checked (`MalinoisEvidence/EvidenceVerifier.swift:141-172`, `:176-194`; `MalinoisEvidence/EvidenceBundle.swift:642-665`).
- A statement hidden, cut down or added from another ZIP, a missing export statement, another format and extra files are each reported (`EvidenceBundle.swift:337`, `:372-383`, `:551`, `:674-716`; `MalinoisVerifier/MalinoisVerifier.swift:463-466`).
- ZIP tricks: links and paths outside the folder are refused before unpacking (`MalinoisVerifier.swift:98-108`, `:120-132`); an entry that inflates far past its declared size is refused (ran).
- 320,000 rounds of random damage through the readers of Apple's formats and the statements: no crash, no hang (ran).
- The phone never signs a record that came from iCloud, and only the signer asks App Attest, always over a statement (`Malinois/Services/EvidenceSigner.swift:549`, `:581`, `:679`).
- A backup gives no PIN to guess offline: the PIN items, the key list and the removals' check key are for this device only (`KeychainService.swift:728`, `:817`, `:877`).
