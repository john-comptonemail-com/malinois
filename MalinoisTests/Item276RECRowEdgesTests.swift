//
//  Item276RECRowEdgesTests.swift
//  MalinoisTests
//
//  BACKLOG 276's feature 5, the REC row above a screen's navigation bar (`recordingRowAboveBar`, C′), fixed at the
//  owner's word (2026-12-19: "Fix it, then retake") after feature 7's screenshots showed it: the row's wrapper cut its
//  screen at the safe areas' lines, so Settings' form, the purchase screen's bar and Home's stack stopped about 34 points
//  above the bottom edge, where 1.15 ran them under the home indicator. The wrapper keeps what the screen draws out of the
//  row while the row is up, and cuts nothing else. Each screen is laid out in a window the size of the phone's screen,
//  with its safe areas, on a magenta host, and drawn: magenta is wherever the screen draws nothing. Each edge is read on
//  the whole pixel rows either side of it, the window's first and last rows included; a row an edge falls inside is
//  left out. The checks below the bottom safe area's line run where the phone has one; the rest run on any phone.
//  Written before the fix, red at that commit; the guards pass on both sides. Then the round after GPT-6.3 Astra's look
//  (the owner, 2026-12-19: "Send the round"; astra-r1, r2, r4, r5).
//

import SwiftUI
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item276RECRowEdgesTests: XCTestCase {

    /// The row's place on these tests' own screen of one colour.
    private static let place = "a test screen"
    /// That screen's colour, which neither the row nor the host draws.
    private static let green = Color(red: 0, green: 1, blue: 0)
    private static let shownKey = "the test screen"
    /// The left margin of the real screens, clear of any words, in points.
    private static let margin: ClosedRange<CGFloat> = 2...12

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem276RECEdges")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The wrapper, on a screen of one colour

    /// With the row down (no camera), a screen that fills the safe areas, as a stack or a form's background does, is drawn
    /// on every row of the window, under the status bar and the home indicator, its first and last rows included, as it
    /// is without the wrapper. Red: cut at both safe areas' lines.
    func testWithTheRowDownAScreenReachesEveryEdge() async throws {
        let camera = FakeCamera()
        let screen = try layOut(Self.green.ignoresSafeArea().reportedFact(Self.shownKey)
            .recordingRowAboveBar(reportedAs: Self.place, whileLive: camera.isRecordingActivePublisher))
        defer { screen.close() }
        let up = await settles { screen.recorder.shown.contains(Self.shownKey) }
        XCTAssertTrue(up, "the screen laid out: \(screen.recorder.shown)")
        let picture = try await draw(screen)
        XCTAssertFalse(screen.recorder.shown.contains("REC: " + Self.place), "no row with the camera off")
        XCTAssertGreaterThan(picture.insets.top, 0, "a phone with a status bar")
        let first = picture.share(of: Self.isGreen, rows: 0...0)
        XCTAssertGreaterThan(first, 0.99, "the window's first row, green at \(Self.percent(first))")
        let under = picture.share(of: Self.isGreen, rows: 0...picture.rowAbove(picture.insets.top))
        XCTAssertGreaterThan(under, 0.99, "under the status bar, green at \(Self.percent(under))")
        let all = picture.share(of: Self.isGreen, rows: 0...picture.lastRow)
        XCTAssertGreaterThan(all, 0.999, "the whole window, green at \(Self.percent(all))")
        let last = picture.share(of: Self.isGreen, rows: picture.lastRow...picture.lastRow)
        XCTAssertGreaterThan(last, 0.99, "the window's last row, green at \(Self.percent(last))")
    }

    /// With the row up, the screen laid out below it starts on the first whole pixel row under the row's lower edge and
    /// reaches the window's last row, under the home indicator. Red: cut at the bottom safe area's line.
    func testWithTheRowUpAScreenStillReachesTheBottomEdge() async throws {
        let camera = FakeCamera()
        camera.setRecordingActive(true)
        let screen = try layOut(Self.green.ignoresSafeArea().reportedFact(Self.shownKey)
            .recordingRowAboveBar(reportedAs: Self.place, whileLive: camera.isRecordingActivePublisher))
        defer { screen.close() }
        let row = await settles { screen.recorder.shown.contains("REC: " + Self.place) }
        XCTAssertTrue(row, "the row up: \(screen.recorder.shown)")
        let picture = try await draw(screen)
        let edge = try XCTUnwrap(screen.recorder.frames["REC: " + Self.place], "the row placed").maxY
        assertTheScreenStarts(at: edge, on: picture)
        let below = picture.share(of: Self.isGreen, rows: picture.rowBelow(edge)...picture.lastRow)
        XCTAssertGreaterThan(below, 0.999, "the screen from the row's edge to the last row, green at \(Self.percent(below))")
        let last = picture.share(of: Self.isGreen, rows: picture.lastRow...picture.lastRow)
        XCTAssertGreaterThan(last, 0.99, "the window's last row, green at \(Self.percent(last))")
    }

    /// With the row up, nothing the screen draws above its own top edge reaches the row or anything above it, as the
    /// wrapper was built for (f5r8: a screen's own top inset covered Done and Share), and the screen is drawn from that
    /// edge on. The screen here draws 300 points above its top. A guard: it fails when nothing is cut at all, and when the
    /// cut moves up or down.
    func testWithTheRowUpNothingTheScreenDrawsAboveItsTopReachesTheRow() async throws {
        let camera = FakeCamera()
        camera.setRecordingActive(true)
        let screen = try layOut(Self.green.padding(.top, -300).reportedFact(Self.shownKey)
            .recordingRowAboveBar(reportedAs: Self.place, whileLive: camera.isRecordingActivePublisher))
        defer { screen.close() }
        let row = await settles { screen.recorder.shown.contains("REC: " + Self.place) }
        XCTAssertTrue(row, "the row up: \(screen.recorder.shown)")
        let picture = try await draw(screen)
        let rowFrame = try XCTUnwrap(screen.recorder.frames["REC: " + Self.place], "the row placed")
        let top = try XCTUnwrap(screen.recorder.frames[Self.shownKey], "the screen placed").minY
        XCTAssertEqual(top, rowFrame.maxY, accuracy: 0.5, "the screen begins at the row's lower edge")
        let above = picture.share(of: Self.isGreen, rows: 0...picture.rowAbove(top))
        XCTAssertEqual(above, 0, "green over the row or above it, at \(Self.percent(above))")
        assertTheScreenStarts(at: top, on: picture)
        let inside = picture.share(of: Self.isGreen, rows: picture.rowBelow(top)...picture.rowAbove(top + 40))
        XCTAssertGreaterThan(inside, 0.99, "the screen drawn below the row, green at \(Self.percent(inside))")
    }

    // MARK: - The screens feature 7 photographs

    /// The purchase screen's bar, behind "Support Malinois", runs on under the home indicator to the window's last row,
    /// in the light and the dark appearance, the row down and then up in one window: nothing of the host shows there, and
    /// at its left margin the bar's own colour, measured just above the safe area's line, goes on to the bottom edge,
    /// nearer to it than to the screen behind the bar. Each appearance where the bar and the screen behind it differ
    /// enough to be told apart is checked so (astra-r1: in the light, the bar is 9 from the white behind it), and at least
    /// one must be. Red: cut at the line, the host's magenta below it.
    func testThePurchaseScreensBarRunsToTheBottomEdge() async throws {
        var toldApart: [String] = []
        for style in [UIUserInterfaceStyle.light, .dark] {
            let camera = FakeCamera()
            let entitlements = ProEntitlements(resolvedAs: .earlyAccess)
            let screen = try layOut(PaywallView().environmentObject(entitlements)
                .environment(\.recordingSignal, camera.isRecordingActivePublisher), style: style)
            defer { screen.close() }   // at the end of each turn
            for rowUp in [false, true] {
                camera.setRecordingActive(rowUp)
                let what = "the purchase screen, \(style == .dark ? "dark" : "light"), the row \(rowUp ? "up" : "down")"
                let shown = await settles {
                    screen.recorder.shown.contains("Support Malinois")
                        && screen.recorder.shown.contains("REC: " + PaywallView.badgePlace) == rowUp
                }
                XCTAssertTrue(shown, "\(what): \(screen.recorder.shown)")
                let picture = try await draw(screen)
                let columns = picture.columns(Self.margin)
                let bar = picture.meanColour(rows: picture.rowBelow(picture.line - 6)...picture.rowAbove(picture.line),
                                             columns: columns)
                let middle = picture.height / 2
                let behind = picture.meanColour(rows: picture.rowBelow(middle - 2)...picture.rowAbove(middle + 2),
                                                columns: columns)
                let contrast = Self.distance(bar, behind)
                let tellsApart = contrast >= 5
                if tellsApart { toldApart.append(what) }
                assertRunsOn(picture, reference: bar, within: tellsApart ? (contrast - 1) / 2 : nil,
                             "\(what) (the bar \(bar), the screen behind it \(behind))")
            }
        }
        XCTAssertFalse(toldApart.isEmpty, "in no appearance could the bar be told apart from the screen behind it")
    }

    /// Settings' form runs on under the home indicator to the window's last row, with the row down and up: nothing of the
    /// host shows there, and at its left margin the form's background, measured just above the safe area's line, goes on
    /// to the bottom edge. Red: cut at the line, the host's magenta below it.
    func testSettingsFormRunsToTheBottomEdge() async throws {
        let (screen, camera) = try settingsScreen()
        defer { screen.close() }
        for rowUp in [false, true] {
            camera.setRecordingActive(rowUp)
            let what = rowUp ? "Settings, the row up" : "Settings"
            let shown = await settles {
                screen.recorder.actions[SettingsView.doneAction] != nil
                    && screen.recorder.shown.contains("REC: " + SettingsView.badgePlace) == rowUp
            }
            XCTAssertTrue(shown, "\(what): \(screen.recorder.shown)")
            let picture = try await draw(screen)
            let form = picture.meanColour(rows: picture.rowBelow(picture.line - 6)...picture.rowAbove(picture.line),
                                          columns: picture.columns(Self.margin))
            assertRunsOn(picture, reference: form, within: 4, "\(what) (the form's background \(form))")
        }
    }

    /// While the row comes and goes, Settings keeps the same list, scrolled where the owner left it (astra-r5: a screen
    /// made again lost its place). Scrolled 420 points in, the row up: the same list, not sent back to its top (whether
    /// iOS keeps the place exactly while the screen moves is iOS's own; on iOS 26.5 it did); the row down again: the same
    /// list, back where it was. A guard of what the wrapper promises.
    func testSettingsKeepsItsListAndItsPlaceWhileTheRowComesAndGoes() async throws {
        let (screen, camera) = try settingsScreen()
        defer { screen.close() }
        let up = await settles { screen.recorder.actions[SettingsView.doneAction] != nil }
        XCTAssertTrue(up, "Settings laid out: \(screen.recorder.actions.keys.sorted())")
        try await Task.sleep(for: .milliseconds(500))
        let list = try XCTUnwrap(Self.largestScrollView(in: screen.window), "Settings' list")
        XCTAssertGreaterThan(list.contentSize.height, list.bounds.height + 420, "Settings scrolls 420 points")
        list.setContentOffset(CGPoint(x: list.contentOffset.x, y: 420), animated: false)
        screen.host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        let place = list.contentOffset.y + list.adjustedContentInset.top
        XCTAssertGreaterThan(place, 100, "scrolled into the form")
        for rowUp in [true, false] {
            camera.setRecordingActive(rowUp)
            let what = rowUp ? "the row up" : "the row down again"
            let changed = await settles { screen.recorder.shown.contains("REC: " + SettingsView.badgePlace) == rowUp }
            XCTAssertTrue(changed, "\(what): \(screen.recorder.shown)")
            try await Task.sleep(for: .milliseconds(500))
            screen.host.view.layoutIfNeeded()
            let now = try XCTUnwrap(Self.largestScrollView(in: screen.window), "\(what): Settings' list")
            XCTAssertTrue(now === list, "\(what): the same list, not one made again")
            let nowPlace = now.contentOffset.y + now.adjustedContentInset.top
            if rowUp {
                XCTAssertGreaterThan(nowPlace, 1, "\(what): not sent back to its top (at \(nowPlace); it was at \(place))")
            } else {
                XCTAssertEqual(nowPlace, place, accuracy: 1, "\(what): back where it was")
            }
        }
    }

    // MARK: - Checks

    /// On `picture`: none of the host's magenta under the home indicator (where the phone has one), on the first whole
    /// row under the safe area's line nor on the window's last row, and at the left margin the colour there within
    /// `tolerance` of `reference` (nil: not compared). Also that the picture is not of one colour, as a drawing that
    /// failed would be.
    private func assertRunsOn(_ picture: Picture, reference: [Int], within tolerance: Int?, _ what: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThan(picture.spread, 30, "\(what): the picture is of one colour, \(picture.spread)", file: file,
                             line: line)
        let columns = picture.columns(Self.margin)
        var regions: [(String, ClosedRange<Int>)] = [("the window's last row", picture.lastRow...picture.lastRow)]
        if picture.insets.bottom > 0 {
            let first = picture.rowBelow(picture.line)
            regions += [("under the home indicator", first...picture.lastRow), ("the first row under the line", first...first)]
        }
        for (name, rows) in regions {
            let host = picture.share(of: Self.isMagenta, rows: rows)
            XCTAssertLessThan(host, 0.01, "\(what), \(name): the host's magenta at \(Self.percent(host))", file: file,
                              line: line)
            guard let tolerance else { continue }
            let colour = picture.meanColour(rows: rows, columns: columns)
            XCTAssertLessThanOrEqual(Self.distance(colour, reference), tolerance,
                                     "\(what), \(name): \(colour) at the margin, not within \(tolerance)", file: file,
                                     line: line)
        }
    }

    /// At `edge` (points from the top), the whole pixel row just above it holds nothing of the green screen and the whole
    /// row just below it is green across the window, each read alone. A row the edge falls inside is neither, and is not
    /// read.
    private func assertTheScreenStarts(at edge: CGFloat, on picture: Picture, file: StaticString = #filePath,
                                       line: UInt = #line) {
        let upper = picture.rowAbove(edge), lower = picture.rowBelow(edge)
        let above = picture.share(of: Self.isGreen, rows: upper...upper)
        XCTAssertEqual(above, 0, "row \(upper), just above the edge at \(edge): green at \(Self.percent(above))",
                       file: file, line: line)
        let below = picture.share(of: Self.isGreen, rows: lower...lower)
        XCTAssertGreaterThan(below, 0.99, "row \(lower), just below the edge at \(edge): green at \(Self.percent(below))",
                             file: file, line: line)
    }

    nonisolated private static func isGreen(_ red: Int, _ green: Int, _ blue: Int) -> Bool {
        green > 180 && red < 90 && blue < 90
    }

    nonisolated private static func isMagenta(_ red: Int, _ green: Int, _ blue: Int) -> Bool {
        red > 200 && green < 90 && blue > 200
    }

    /// The largest difference between two colours in any of red, green and blue.
    private static func distance(_ one: [Int], _ other: [Int]) -> Int {
        zip(one, other).map { abs($0 - $1) }.max() ?? 0
    }

    private static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded())) %" }

    // MARK: - Drawing

    /// A window as drawn, read by pixel row from its top, with the window's safe areas.
    private struct Picture {
        let pixels: [UInt8]
        let width: Int
        let rows: Int
        let scale: CGFloat
        let insets: UIEdgeInsets
        /// The window's height, in points.
        let height: CGFloat

        /// The bottom safe area's line, in points from the top: the window's bottom edge where there is none.
        var line: CGFloat { height - insets.bottom }
        var lastRow: Int { rows - 1 }

        /// The last whole pixel row above `y` points: a row `y` falls inside is not whole.
        func rowAbove(_ y: CGFloat) -> Int { max(0, Int((y * scale + 0.01).rounded(.down)) - 1) }
        /// The first whole pixel row below `y` points.
        func rowBelow(_ y: CGFloat) -> Int { min(lastRow, Int((y * scale - 0.01).rounded(.up))) }
        /// The pixel columns of `xs` points.
        func columns(_ xs: ClosedRange<CGFloat>) -> ClosedRange<Int> {
            Int((xs.lowerBound * scale).rounded(.up))...Int((xs.upperBound * scale).rounded(.down))
        }

        /// The share of the pixels on `rows`, across the window, that `test` holds for.
        func share(of test: (Int, Int, Int) -> Bool, rows: ClosedRange<Int>) -> Double {
            var hits = 0, total = 0
            for row in rows {
                for column in 0..<width {
                    let index = (row * width + column) * 4
                    if test(Int(pixels[index]), Int(pixels[index + 1]), Int(pixels[index + 2])) { hits += 1 }
                    total += 1
                }
            }
            return total == 0 ? 0 : Double(hits) / Double(total)
        }

        /// The mean red, green and blue on `rows` across `columns`.
        func meanColour(rows: ClosedRange<Int>, columns: ClosedRange<Int>) -> [Int] {
            var sums = [0, 0, 0], count = 0
            for row in rows {
                for column in columns {
                    let index = (row * width + column) * 4
                    for channel in 0..<3 { sums[channel] += Int(pixels[index + channel]) }
                    count += 1
                }
            }
            return sums.map { count == 0 ? 0 : $0 / count }
        }

        /// The largest range of any of red, green and blue over every seventh pixel: 0 for a picture of one colour.
        var spread: Int {
            var low = [255, 255, 255], high = [0, 0, 0]
            for index in stride(from: 0, to: pixels.count, by: 4 * 7) {
                for channel in 0..<3 {
                    low[channel] = min(low[channel], Int(pixels[index + channel]))
                    high[channel] = max(high[channel], Int(pixels[index + channel]))
                }
            }
            return (0..<3).map { high[$0] - low[$0] }.max() ?? 0
        }
    }

    /// `screen`'s window as drawn, once its animations have settled; the drawing itself must report that it drew.
    private func draw(_ screen: Screen) async throws -> Picture {
        try await Task.sleep(for: .milliseconds(500))
        screen.host.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(1, screen.window.traitCollection.displayScale)
        format.opaque = true
        format.preferredRange = .standard
        let bounds = screen.window.bounds
        var drewAll = false
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            drewAll = screen.window.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
        XCTAssertTrue(drewAll, "the window drawn")
        let cg = try XCTUnwrap(image.cgImage, "nothing drawn")
        let width = cg.width, rows = cg.height
        var pixels = [UInt8](repeating: 0, count: width * rows * 4)
        let read: Bool = pixels.withUnsafeMutableBytes { bytes in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: bytes.baseAddress, width: width, height: rows, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: rows))
            return true
        }
        XCTAssertTrue(read, "the picture read")
        return Picture(pixels: pixels, width: width, rows: rows, scale: format.scale,
                       insets: screen.window.safeAreaInsets, height: bounds.height)
    }

    // MARK: - Helpers

    /// Settings in a window, with an engine whose fake camera drives its row.
    private func settingsScreen() throws -> (Screen, FakeCamera) {
        let settings = AppSettings()
        settings.requireGuidedAccess = false
        let camera = FakeCamera()
        let store = EventStore()
        let cloud = CloudExfiltrator()
        let entitlements = ProEntitlements(resolvedAs: .trial)
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: camera, entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming))
        let screen = try layOut(SettingsView()
            .environmentObject(settings).environmentObject(cloud).environmentObject(entitlements)
            .environmentObject(engine).environmentObject(store).environmentObject(CameraController()))
        return (screen, camera)
    }

    /// The tallest scroll view in `window`: a screen's list.
    private static func largestScrollView(in window: UIWindow) -> UIScrollView? {
        var found: [UIScrollView] = []
        var pending: [UIView] = [window]
        while let next = pending.popLast() {
            pending.append(contentsOf: next.subviews)
            if let scroll = next as? UIScrollView, !scroll.isHidden { found.append(scroll) }
        }
        return found.max { $0.bounds.height < $1.bounds.height }
    }

    /// Waits, releasing the main actor for SwiftUI, until `condition` holds or `seconds` pass.
    private func settles(within seconds: Int = 5, _ condition: () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(seconds))
        while !condition(), clock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        return condition()
    }

    /// A screen laid out in a window that stays up until `close()`, with what it reports.
    private struct Screen {
        let recorder: OnScreenRecorder
        let host: UIViewController
        let window: UIWindow

        @MainActor func close() {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    /// `view` in a window the size of the phone's screen, with the screen's safe areas, in `style`, on a magenta host that
    /// shows wherever the screen draws nothing.
    private func layOut<V: View>(_ view: V, style: UIUserInterfaceStyle = .light) throws -> Screen {
        let recorder = OnScreenRecorder()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = scene.screen.bounds
        window.overrideUserInterfaceStyle = style
        let host = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
        host.view.backgroundColor = .magenta
        window.rootViewController = host
        window.isHidden = false
        return Screen(recorder: recorder, host: host, window: window)
    }
}
