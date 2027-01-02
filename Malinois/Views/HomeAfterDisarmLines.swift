//
//  HomeAfterDisarmLines.swift
//  Malinois
//
//  Home's lines under DISARMED on the armed session before: when it was, and what the event log says of the time before
//  until it has been opened with the PIN (`HomeAfterDisarm`; ADR 0125). And Home's middle part, which keeps ARM on the screen
//  whatever they say.
//

import SwiftUI

struct HomeAfterDisarmLines: View {
    @EnvironmentObject private var engine: MonitoringEngine
    let story: HomeAfterDisarm

    /// Where the lines are laid out, for a test. Never drawn.
    static let frame = "Home's lines after a disarm"

    var body: some View {
        let now = Date()
        VStack(spacing: 6) {
            if let last = Self.lastArmed(engine.lastArmedInterval, story) {
                let words = Self.lastArmedWords(last, asOf: now)
                Label(words, systemImage: "clock.arrow.circlepath")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .reportedOnScreen(words)
            }
            MainActorForEach(story.lines, id: \.self) { line in notice(line, story.words(of: line, asOf: now)) }
        }
        .font(.caption2)
        .reportedFrame(Self.frame)
    }

    private func notice(_ line: HomeAfterDisarm.Line, _ words: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {   // as iOS sets the title of a label with a picture
                Text(words).reportedOnScreen(words)
                if let advice = line.advice { Text(advice).reportedOnScreen(advice) }
            }
        } icon: {
            Image(systemName: line.icon)
        }
        .foregroundStyle(line.warns ? Color.settingsWarning : Color.primary)   // the darker orange, to be read on white
        .fixedSize(horizontal: false, vertical: true)   // never cut
        .padding(.horizontal)
        .read(as: HomeView.spoken([words, line.advice].compactMap { $0 }.joined(separator: " "), warns: line.warns))
        .reportedFact(HomeView.tintReport(words, warns: line.warns))
    }

    /// The first line's armed session: the last that ended in this run (`known`), or the one the log has. None where its disarm is dated before its arm.
    static func lastArmed(_ known: (start: Date, end: Date)?, _ story: HomeAfterDisarm) -> DateInterval? {
        known.flatMap { HomeAfterDisarm.interval(from: $0.start, to: $0.end) } ?? story.lastArmed
    }

    /// "Last armed Mon 10:01 PM – 7:01 AM · 9:00:12": a time has its day when that isn't today.
    static func lastArmedWords(_ last: DateInterval, asOf now: Date, calendar: Calendar = .current) -> String {
        "Last armed \(last.start.clockWithItsDay(asOf: now, calendar: calendar)) – \(last.end.clockWithItsDay(asOf: now, calendar: calendar))"
            + " · \(last.duration.clockString)"
    }
}

extension HomeAfterDisarm {
    /// What `store`'s log says now.
    @MainActor init(of store: EventStore, reArmNotice: Bool) {
        self.init(log: store.events, seen: store.seenIDs, state: store.stateForHome, reArmNotice: reArmNotice,
                  openedSince: { store.openings.mayHaveBeenOpened(since: $0) })
    }
}

extension EventStore {
    /// What Home can take from the log on the armed session before.
    var stateForHome: HomeAfterDisarm.LogState {
        guard acceptsWrites else { return .notRead }
        // What dropped out is told, and its mark taken away, by the log's header, which an empty log has not: asked for there, no opening would end the line.
        let droppedOut = openings.anUnreadEntryIsGone && !events.isEmpty
        return journalNotReadInFull || aLogSetAsideIsUnread || droppedOut ? .lacksSome : .whole
    }
}

// MARK: - Home's middle part

/// ARM's button as it is drawn, in the square it is given: 220 points, or less where the lines above leave less (`HomeMiddleLayout`).
struct HomeARMFace: View {
    var body: some View {
        MainActorGeometryReader { square in
            VStack(spacing: 6) {
                Image("MalinoisEmblem")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 118)
                Text("ARM")
                    .font(.largeTitle.weight(.bold))
                    .tracking(4)
                    .foregroundStyle(Brand.blueDeep)   // matches the logo blue on the dark ground
            }
            .frame(width: HomeMiddleLayout.arm, height: HomeMiddleLayout.arm)
            .background(
                Circle().fill(Brand.emblemGround)
                    .overlay(Circle().strokeBorder(Brand.blue, lineWidth: 3))
            )
            .scaleEffect(square.width / HomeMiddleLayout.arm)
            .frame(width: square.width, height: square.height)
        }
    }
}

/// Home's middle part from the top: DISARMED and its two rows, the lines on the armed session before, ARM, the notices, and the rest. With lines to
/// tell ARM stays whole on the screen without scrolling: smaller where they leave it less than its size, and above them where they leave it
/// less than `smallestARM`, as at the largest text sizes. By what fits, not by a text size. With none, or where the rest alone leaves ARM no room,
/// its size is as before. No notice takes the lines' place, and where something under ARM would end below the edge, ARM leaves "More below" its room, with lines or
/// without (`HomeMoreBelow`).
struct HomeMiddleLayout: Layout {
    /// The height that is seen without scrolling.
    let room: CGFloat
    let hasLines: Bool

    static let arm: CGFloat = 220, smallestARM: CGFloat = 150
    static let gap: CGFloat = 18, lineGap: CGFloat = 6

    private struct Plan {
        var tops: [CGFloat] = []
        var sizes: [CGSize] = []
        var height: CGFloat = 0
    }

    private func plan(_ parts: Subviews, width: CGFloat) -> Plan {
        guard parts.count == 5 else { return Plan() }   // status, lines, ARM, notices, rest
        var sizes = parts.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
        let lines = sizes[1].height, above = sizes[0].height + Self.gap
        let withLines = above + (lines > 0 ? lines + Self.lineGap : 0)
        let linesAbove = !hasLines || room - withLines >= Self.smallestARM
        let left = room - (linesAbove ? withLines : above), notices = sizes[3].height
        let endsBelow = !linesAbove || (notices > 0 && Self.arm + Self.gap + notices > left + 1), line = endsBelow ? HomeMoreBelow.height : 0
        let side = (hasLines || endsBelow) && left >= Self.smallestARM ? min(Self.arm, left - line) : Self.arm
        sizes[2] = CGSize(width: side, height: side)
        var tops = [CGFloat](repeating: 0, count: 5), y: CGFloat = 0
        for (part, gap) in linesAbove ? [(0, lines > 0 ? Self.lineGap : Self.gap), (1, Self.gap), (2, Self.gap), (3, Self.gap), (4, 0)]
            : [(0, Self.gap), (2, Self.gap), (1, Self.gap), (3, Self.gap), (4, 0)] {
            tops[part] = y
            if sizes[part].height > 0 { y += sizes[part].height + gap }
        }
        return Plan(tops: tops, sizes: sizes, height: y)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        return CGSize(width: width, height: plan(subviews, width: width).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let plan = plan(subviews, width: bounds.width)
        for (index, part) in subviews.enumerated() {   // ARM alone is given a height: a stack given the one it asked for can still cut a text
            part.place(at: CGPoint(x: bounds.midX, y: bounds.minY + plan.tops[index]), anchor: .top,
                       proposal: ProposedViewSize(width: plan.sizes[index].width, height: index == 2 ? plan.sizes[2].height : nil))
        }
    }
}

/// "More below", over Home's two buttons, while what stands under ARM ends below the screen's edge (ADR 0125, decision 7). A tap leads to its end.
struct HomeMoreBelow: View {
    nonisolated static let height: CGFloat = 44
    static let words = "More below"
    let show: @MainActor () -> Void

    /// Whether what stands over `rest`, Test sensors and what follows it, ends below the part that is seen.
    nonisolated static func ends(below rest: GeometryProxy) -> Bool {
        rest.bounds(of: .scrollView).map { $0.maxY + HomeMiddleLayout.gap < -1 } ?? false   // a point of a line's empty foot hides nothing
    }

    var body: some View {
        Button(action: show) {
            Label(Self.words, systemImage: "arrow.down")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .dynamicTypeSize(...DynamicTypeSize.accessibility3)   // one line, whatever the text size
                .frame(maxWidth: .infinity)
                .frame(height: Self.height)
                .background(Color(uiColor: .systemBackground))
                .contentShape(.rect)
        }
        .reportedTap(Self.words)
        .buttonStyle(.plain)
        .reportedOnScreen(Self.words)
    }
}
