//
//  SettingsView.swift
//  Malinois
//
//  Settings: the overview and the six pages behind it (`SettingsPage`), with Done on each. It opens and closes the engine's
//  record of its changes, reads what iOS says for its pages, and saves when it closes, not when a page does.
//

import SwiftUI

struct SettingsView: View {
    /// Where Settings' REC row is, for a test.
    static let badgePlace = "Settings"
    /// The overview's Done button, under which a test that opens Settings from Home closes it.
    nonisolated static let doneAction = "Settings: Done"
    nonisolated static let changePINAction = "Settings: Change PIN"

    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var cloud: CloudExfiltrator
    @EnvironmentObject private var engine: MonitoringEngine
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.screenRest) private var rest

    /// The page open over the overview; none on the overview itself.
    @State private var path: [SettingsPage] = []
    @State private var showChangePIN = false
    /// What iOS says, for the pages: one for each opening.
    @StateObject private var readings = SettingsReadings()
    /// The signer, for the signing key's row; nil where the app sets none (a test's screen).
    @Environment(\.evidenceExporter) private var exporter

    var body: some View {
        // What belongs to Settings, and not to one of its pages, is on the stack: the overview goes off screen while a page
        // is open, and its own tasks and sheets with it.
        NavigationStack(path: $path) {
            withDone(.overview, SettingsOverview(path: $path))
                .navigationDestination(for: SettingsPage.self) { page in
                    withDone(page, SettingsPageForm(page: page, changingPIN: $showChangePIN))
                        .reportedAction(SettingsPage.backAction) { withoutAnimation { path = [] } }
                }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIAccessibility.guidedAccessStatusDidChangeNotification)) { _ in
            readings.guidedAccess = UIAccessibility.isGuidedAccessEnabled
        }
        .onReceive(engine.connectivity.$isOnline) { online in
            if readings.online != online { readings.online = online }
        }
        // Another device's first record can arrive while Settings is open: by any pull, which counts the log anew, by the
        // launch's or a verification's on a full log, or while Malinois was not in front.
        .onChange(of: engine.eventCount) { readings.otherDeviceSeen = engine.anotherDeviceSeen }
        .onChange(of: engine.cloudRestoreInProgress) { _, pulling in
            if !pulling { readings.otherDeviceSeen = engine.anotherDeviceSeen }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { readings.otherDeviceSeen = engine.anotherDeviceSeen }
        }
        .sheet(isPresented: $showChangePIN) { ChangePINView().environmentObject(settings) }
        .task {
            await readings.read(for: engine)
            await cloud.refreshAccountState()
            await cloud.nameAnAwaitedAccount()   // whose it is, where only that is awaited
        }
        .task { readings.signingKey = await exporter?.signer.signingKey() }
        .environmentObject(readings)
        // While the camera may still be stopping (a disarm, Test Sensors): its own row, above Done.
        .recordingRowAboveBar(reportedAs: Self.badgePlace, whileLive: engine.camera.isRecordingActivePublisher)
        .onAppear {
            engine.settingsOpened()
            engine.lookForMotionReadingsInSettings()
        }
        .onChange(of: settings.isEnabled(.motion)) { engine.lookForMotionReadingsInSettings() }
        .onReceive(settings.objectWillChange) { _ in rest?.somebodyIsThere() }   // the keyboard's touches are in a window of its own
        .keepsTheScreenOpen(while: !engine.settingsChanges.running.isEmpty)   // what it came to is said here
        // Persist even if the sheet is swiped down instead of tapping Done.
        .onDisappear {
            settings.save()
            engine.settingsClosed()   // the results of its changes that were on screen go
            engine.endTheLookOfSettings()
        }
    }

    /// `screen` as the overview or `page`: its title, and Done, which closes Settings from any of them.
    private func withDone(_ page: SettingsPage, _ screen: some View) -> some View {
        screen
            .reportedSettingsPage(page)
            .navigationTitle(page.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { close() }
                        .reportedAction(page.doneAction) { close() }
                }
            }
    }

    /// Done: Settings saves, and is told to close.
    private func close() {
        settings.save()
        engine.settingsToldToClose()
        dismiss()
    }
}

/// Runs `change` with no animation: a test's press of a row, or of Back, need not wait for the page to slide.
@MainActor
func withoutAnimation(_ change: () -> Void) {
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction, change)
}
