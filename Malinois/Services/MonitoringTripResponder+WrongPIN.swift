// Trip coordination owned by MonitoringTripResponder.
import Foundation
import UIKit
import OSLog

extension MonitoringTripResponder {

    /// A wrong PIN on the armed screen's disarm pad: the attempt to defeat the alarm is
    /// itself evidence. `KeychainService.verify` has already counted it for the lockout, which
    /// this never touches. It mints its own record through the trigger response — the fact first,
    /// pushed like any trip, then one front still; while a capture is running, its record without
    /// one (`recordAWrongPINDuringAnAnswer`), or it would be in memory alone until that capture ends.
    /// Armed sessions only (the calibration review included, like `handleTrip`): a wrong PIN on
    /// any other pad is a status entry naming it, with no photo (`MonitoringEngine.noteWrongPIN(on:)`,
    /// ADR 0109). The alarm and the flash keep their rule —
    /// no fresh alarm or flash while the owner is typing; a running alarm is kept up.
    /// The right PIN after it marks nothing up to it as the owner's, this record least of all.
    func noteWrongDisarmPIN() {
        guard !dryRunActive else { return }
        host?.tripNoteWrongPIN()
        guard kept(.aWrongPINArrives).record == .ofAWrongPIN else { return }
        noteThatATripCame()
        if isHandlingTrigger { recordAWrongPINDuringAnAnswer() } else { startAnswer(to: [.touch], since: Date(), wrongPIN: true) }
    }
}
