//
//  EventLogHeader.swift
//  Malinois
//
//  What stands above the entries of the Event Log, and scrolls with them: when the log was last opened, what came since then, and how
//  many entries it has (ADR 0124). Behind the PIN alone: Malinois puts it neither on Home nor in an alert, in iCloud or in a share.
//

import SwiftUI

struct EventLogHeader: View {
    @ObservedObject var store: EventStore
    @ObservedObject private var openings: LogOpenings
    let iCloud: ICloudRead

    /// This visit's read of iCloud.
    enum ICloudRead {
        /// It runs, has not run to its end, or cannot.
        case notFinished
        case finished
    }

    init(store: EventStore, iCloud: ICloudRead) {
        self.store = store
        self.iCloud = iCloud
        openings = store.openings
    }

    var body: some View {
        if let words = Words(visit: openings.visit, events: store.events, seen: store.seenIDs, iCloud: iCloud) {
            VStack(alignment: .leading, spacing: 8) {
                // By what fits, not by a text size: the total at the right, else below, else each label above its value.
                ViewThatFits(in: .horizontal) {
                    if let opened = words.opened, let since = words.since { sideBySide(opened, since, words.total, words.dropped) }
                    inRows(words)
                    stacked(words)
                }
                .font(.caption2)
                Rectangle().fill(Color(uiColor: .systemGray)).frame(height: 2.5)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(words.spoken)
            .reportedFact(Self.spokenReport(words.spoken))
            .listRowSeparator(.hidden)
            .onAppear { if words.dropped != nil { openings.theDropWasShown() } }
        }
    }

    /// The last opening and what came since, with the total in a column of its own at the right. `fixedSize`, here and in `inRows`: these
    /// are used only where every text fits whole, and a grid may still offer one of them less. The last row's value takes its width too: a
    /// cell over two columns that does not stretch keeps the whole grid as narrow as its texts.
    private func sideBySide(_ opened: Row, _ since: Row, _ total: Row, _ dropped: Row?) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 1) {
            GridRow {
                label(opened).fixedSize()
                value(opened).fixedSize().frame(maxWidth: .infinity, alignment: .leading)
                label(total).fixedSize().gridColumnAlignment(.trailing)
            }
            GridRow {
                label(since).fixedSize()
                value(since).fixedSize().frame(maxWidth: .infinity, alignment: .leading)
                value(total).fixedSize()
            }
            if let dropped {
                GridRow {
                    label(dropped).fixedSize()
                    value(dropped).fixedSize().frame(maxWidth: .infinity, alignment: .leading).gridCellColumns(2)
                }
            }
        }
    }

    private func inRows(_ words: Words) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 1) {
            if let opened = words.opened { gridRow(opened) }
            if let since = words.since { gridRow(since) }
            gridRow(words.total)
            if let dropped = words.dropped { gridRow(dropped) }
        }
    }

    private func gridRow(_ row: Row) -> some View {
        GridRow {
            label(row).fixedSize()
            value(row).fixedSize().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// For the largest text on a small phone, where a value has no room beside its label.
    private func stacked(_ words: Words) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let opened = words.opened { pair(opened) }
            if let since = words.since { pair(since) }
            pair(words.total)
            if let dropped = words.dropped { pair(dropped) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)   // never cut
    }

    private func pair(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            label(row)
            value(row)
        }
    }

    private func label(_ row: Row) -> some View {
        Text(row.label)
            .foregroundStyle(row.warns ? Color.settingsWarning : Color.secondary)
            .reportedFrame(Self.place(row.label))
            .reportedOnScreen(row.label)
    }

    private func value(_ row: Row) -> some View {
        ZStack(alignment: .topLeading) {
            if let room = row.room { Text(room).fontWeight(.semibold).hidden() }   // no row moves under a finger as the read ends
            Text(row.value)
                .fontWeight(.semibold)
                .foregroundStyle(row.warns ? Color.settingsWarning : Color.primary)
                .reportedFrame(Self.place(row.value))
                .reportedOnScreen(row.value)
        }
    }

    /// Where a part is laid out, and what VoiceOver says, for a test. Never drawn.
    static func place(_ text: String) -> String { "Event Log header: " + text }
    static func spokenReport(_ words: String) -> String { "Spoken: " + words }
}

extension EventLogHeader {
    /// One line of the header: its label and its value.
    struct Row: Equatable {
        let label: String
        let value: String
        var warns = false
        /// The longer words that stood here until this visit's read of iCloud had ended.
        var room: String?
    }

    /// The header's words, from the log and the visit. None for an empty log.
    struct Words: Equatable {
        /// Neither on the first visit, when there is no opening to count from.
        let opened: Row?
        /// Not while it is not known what was seen.
        let since: Row?
        let total: Row
        /// Only while an entry dropped out that nobody had read, this phone's own or another device's: every log is full in time, and that alone is no news.
        let dropped: Row?

        /// In the order they are read, and heard.
        var rows: [Row] { [opened, since, total, dropped].compactMap { $0 } }
        var spoken: String { rows.map { $0.label + ": " + $0.value }.joined(separator: ". ") }

        /// `seen`: the seen mark as it is now, which has all but what came while the log is open.
        init?(visit: LogOpenings.Visit?, events: [Event], seen: Set<UUID>?, iCloud: ICloudRead, now: Date = Date(),
              calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) {
            guard let oldest = events.last else { return nil }
            func day(_ date: Date) -> String { Self.day(date, now: now, calendar: calendar, locale: locale) }
            switch visit?.last {
            case nil, .never?: opened = nil
            case .at(let time, let openFor)?:
                opened = Row(label: "Last opened", value: Self.moment(time, now: now, calendar: calendar, locale: locale) + Self.length(openFor))
            case .notKnown?: opened = Row(label: "Last opened", value: Self.notKnown)
            }
            // Left out, and never "Nothing", while it is not known what was seen.
            let new = events.filter { visit?.unseen.contains($0.id) == true || seen?.contains($0.id) == false }
            // Where a part of the log could not be read, nothing new isn't known. Where a read's entry had no place here, this device's log alone is spoken of.
            let isNotKnown = new.isEmpty && visit?.partIsMissing == true, known: ICloudRead = visit?.copiesDidNotStay == true ? .notFinished : iCloud
            since = opened == nil || seen == nil ? nil : Row(label: "Since then", value: isNotKnown ? Self.notKnown : Self.sinceThen(new, iCloud: known),
                                                             room: new.isEmpty && known == .finished && !isNotKnown ? Self.nothingHere : nil)
            total = Row(label: "Total", value: "\(events.count) since \(day(oldest.startDate))")
            dropped = Self.dropped(visit).map { Row(label: "Log full", value: $0, warns: true) }
        }

        /// With this phone's own among them the row speaks of entries alone; with other devices' alone it says so, or it would read as if this phone's
        /// were gone.
        private static func dropped(_ visit: LogOpenings.Visit?) -> String? {
            if visit?.unreadDropped == true { return "Unread entries dropped out" }
            return visit?.unreadCopiesDropped == true ? "Unread entries from other devices dropped out" : nil
        }

        static let notKnown = "Unknown"
        static let nothingHere = "Nothing on this device"

        /// Events and status entries as the log's limits tell them apart. With none, and iCloud not read in this visit, it speaks of this device alone:
        /// another device's events may be there.
        static func sinceThen(_ entries: [Event], iCloud: ICloudRead) -> String {
            let status = entries.filter(RecordRules.isAnEntry).count, events = entries.count - status
            let entry = events > 0 ? "other entr" : "entr"
            let parts = [events > 0 ? "\(events) event\(events == 1 ? "" : "s")" : nil, status > 0 ? "\(status) \(entry)\(status == 1 ? "y" : "ies")" : nil]
            if entries.isEmpty { return iCloud == .notFinished ? Self.nothingHere : "Nothing" }
            return parts.compactMap { $0 }.joined(separator: ", ")
        }

        /// ", for 14 min", from an hour ", for 1 h 4 min"; nothing under a minute, or where it is not known.
        static func length(_ openFor: TimeInterval?) -> String {
            let minutes = Int((openFor ?? 0) / 60), hours = minutes / 60, rest = minutes % 60
            guard minutes > 0 else { return "" }
            return ", for " + [hours > 0 ? "\(hours) h" : nil, rest > 0 ? "\(rest) min" : nil].compactMap { $0 }.joined(separator: " ")
        }

        /// "Today, 3:14 AM", "Yesterday, …", else the day.
        static func moment(_ date: Date, now: Date, calendar: Calendar, locale: Locale) -> String {
            let time = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).hour().minute().format(date)
            let yesterday = calendar.date(byAdding: .day, value: -1, to: now)
            let name = calendar.isDate(date, inSameDayAs: now) ? "Today"
                : yesterday.map { calendar.isDate(date, inSameDayAs: $0) } == true ? "Yesterday"
                : Self.day(date, now: now, calendar: calendar, locale: locale)
            return name + ", " + time
        }

        /// "Dec 3", with the year when it is not this one.
        static func day(_ date: Date, now: Date, calendar: Calendar, locale: Locale) -> String {
            let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day()
            return (calendar.isDate(date, equalTo: now, toGranularity: .year) ? style : style.year()).format(date)
        }
    }
}
