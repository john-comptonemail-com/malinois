// Trip coordination owned by MonitoringTripResponder.
import Foundation
import UIKit
import OSLog

extension MonitoringTripResponder {

    /// The frame grab for a blackout record already in the log, and the record's full upload. `alarm`: its alarm's number, for what its photo came
    /// to; `session`: the armed session it is of. Once that is over no photo is taken, and the record goes out without one.
    func captureBlackoutEvidence(for logged: Event, of alarm: Int?, in session: Int) async {
        var event = logged

        if session != armSession {
            Log.engine.info("Blackout frame skipped — disarmed since")
        } else if case .taken(let mode, let lens, _) = kept(.anExtraPhotoIsTaken(.ofASignalLoss)).picture {
            cadenceCaptureBusy = true
            beginCapture(for: event.id)
            defer { cadenceCaptureBusy = false; endCapture(for: event.id) }
            // A still by construction (ADR 0003): a frame answers this record's purpose, and
            // a still cannot contend for the movie output. In practice the blackout already
            // forces stills via the escalation; this makes it structural, not incidental.
            let outcome = await capturePipeline.capture(from: lens, mode: mode, illumination: settings.illumination, preservation: .init(event: event, store: eventStore))
            if let cap = outcome.capture, let stored = await eventStore.store(cap.source, ext: cap.ext,
                    attachingTo: event, camera: cap.camera.rawValue) {
                event.mediaFilename = stored.filename
                event.primaryCamera = cap.camera.rawValue   // the lens it was taken on
                event.thumbnailData = stored.thumbnail
            } else {
                event.captureFailure = (outcome.failure ?? .storageFailed).rawValue   // the why, on the record
            }
            event.endDate = Date()
            eventStore.updateAndReopenForReupload(event)   // the same for the blackout still, in one write
            host?.tripNoteSignalLossFrame(saved: event.mediaFilename != nil, alarm: alarm)   // for its alert's record
            #if DEBUG
            await captureStoredForTesting?(event.id)
            #endif
            // The capture's release decided the camera, from the state then.
        } else if settings.isEnabled(.camera) {
            // A trigger capture owns the camera — the blackout RECORD above stands
            // either way; only the frame grab yields.
            Log.engine.info("Blackout frame skipped — a trigger capture owns the camera")
        }
        // Re-read the stored copy (monotonic-field preservation) and push it.
        let ev = eventStore.events.first { $0.id == event.id } ?? event
        sendInFull(ev, .ofASignalLoss)   // can't get through while the network is down; sent again once it is back
    }
}
