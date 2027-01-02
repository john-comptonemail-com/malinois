//
//  MalinoisVerifier.swift
//  MalinoisVerifier
//
//  The Mac verifier of a Malinois evidence bundle (ADR 0068). It checks the ZIP that Share
//  sent, or the folder it unzips to, with the evidence core the phone signs with (`MalinoisEvidence/`), against Apple's
//  App Attestation root, and reports what it checked: each key Apple certified, every signature in the phone's order,
//  each key's counters (those a key's own unkept statement names said to be made by App Attest and not kept by the
//  phone, as information), the export, the shared record's revisions and its attachments, and any other file,
//  in the bundle or beside its folder, which is a problem; then the verdict, or the problems.
//  It knows a key is Malinois's by the SHA-256 of Malinois's App ID, as every Malinois attestation carries it, so the
//  team ID is never in this source; Apple's root is built in, and a reader may give a copy of their own.
//  Under a root that is not, byte for byte, the one built in, a bundle that checks out says
//  nothing of Apple and gets no PASS: its verdict is NOT CHECKED AGAINST APPLE, with exit status 3. A bundle with a
//  key or signature of a build of another kind on Apple's list than the App Store's or TestFlight's gets none either:
//  MADE WITH A DEVELOPMENT COPY, with exit status 4 (ADR 0130). A ZIP's listing is read before it is unpacked, and a
//  link, a path outside it or more bytes than a phone keeps of media is refused. A check ends by itself after 30 minutes
//  at most, and leaves nothing behind, at Control-C either, or says which folder it couldn't remove (ADR 0131). What a
//  bundle, a ZIP or a path says reaches the report only as text (`shown`, `displayed`). Needs macOS's trust service: run
//  it as an ordinary program.
//

import Foundation
import Security

enum MalinoisVerifier {
    /// The SHA-256 of Malinois's App ID (its developer's team ID and its bundle ID), as Apple writes it into every
    /// Malinois attestation: a key certified for any other app is refused.
    static let appIDHash = EvidenceHash.bytes(hex: "d7c30790792071e204e7f0d71a674ff9268cffc327fc89a5a5a238329def69e7") ?? Data()

    /// Apple's App Attestation Root CA (valid to 2045-03-15), as Apple publishes it at
    /// https://www.apple.com/certificateauthority/Apple_App_Attestation_Root_CA.pem (DER).
    static let appleRoot = der(pem: """
        -----BEGIN CERTIFICATE-----
        MIICITCCAaegAwIBAgIQC/O+DvHN0uD7jG5yH2IXmDAKBggqhkjOPQQDAzBSMSYw
        JAYDVQQDDB1BcHBsZSBBcHAgQXR0ZXN0YXRpb24gUm9vdCBDQTETMBEGA1UECgwK
        QXBwbGUgSW5jLjETMBEGA1UECAwKQ2FsaWZvcm5pYTAeFw0yMDAzMTgxODMyNTNa
        Fw00NTAzMTUwMDAwMDBaMFIxJjAkBgNVBAMMHUFwcGxlIEFwcCBBdHRlc3RhdGlv
        biBSb290IENBMRMwEQYDVQQKDApBcHBsZSBJbmMuMRMwEQYDVQQIDApDYWxpZm9y
        bmlhMHYwEAYHKoZIzj0CAQYFK4EEACIDYgAERTHhmLW07ATaFQIEVwTtT4dyctdh
        NbJhFs/Ii2FdCgAHGbpphY3+d8qjuDngIN3WVhQUBHAoMeQ/cLiP1sOUtgjqK9au
        Yen1mMEvRq9Sk3Jm5X8U62H+xTD3FE9TgS41o0IwQDAPBgNVHRMBAf8EBTADAQH/
        MB0GA1UdDgQWBBSskRBTM72+aEH/pwyp5frq5eWKoTAOBgNVHQ8BAf8EBAMCAQYw
        CgYIKoZIzj0EAwMDaAAwZQIwQgFGnByvsiVbpTKwSga0kP0e8EeDS4+sQmTvb7vn
        53O5+FRXgeLhpJ06ysC5PrOyAjEAp5U4xDgEgllF7En3VcE3iexZZtKeYnpqtijV
        oyFraWVIyd/dganmrduC1bmTBGwD
        -----END CERTIFICATE-----
        """) ?? Data()

    /// The most a bundle's ZIP may unpack to: the phone keeps about 2 GB of media in all.
    static let largestUnpacked: Int64 = 4 << 30

    static let usage = """
        usage: malinois-verify BUNDLE [--root ROOT]
          BUNDLE  the ZIP that Malinois's Share sent, or the folder it unzips to
          --root  a copy of Apple's App Attestation Root CA (PEM or DER) to check against instead of the built-in one

        """

    /// What a run printed, and its exit status: 0 the bundle checks out against Apple's root as built in (PASS), 1 the
    /// report names problems, 2 nothing was checked (the arguments, the root or the bundle could not be read, macOS
    /// judges no certificate here, or the check took longer than `timeLimit`), 3 the bundle checks out only against a root certificate given that is not Apple's as
    /// built in (NOT CHECKED AGAINST APPLE), 4 it checks out against Apple's, with a development copy's key or signature in
    /// it (MADE WITH A DEVELOPMENT COPY).
    struct Outcome: Equatable, Sendable {
        let text: String
        let status: Int32
        /// Whether the report counted the root it checked against as Apple's, nil when nothing was checked: the
        /// decision itself, which a test reads where only a genuine Apple-certified pass would show it in words.
        var rootCountedAsApples: Bool? = nil
        /// What the reader is told beside the report (`leftThere`), when the folder a ZIP was unpacked into couldn't be removed.
        var besideTheReport: String? = nil
    }

    /// Checks the bundle the command line names (`arguments`, without the program's name) for the app whose App ID has
    /// the SHA-256 `appIDHash` (Malinois's; a test's own in the tests). The text it returns holds no control character but
    /// its own line breaks (`displayed`), and each value a sender supplies is `shown`, so no line in it is the sender's.
    /// `check` does the checking, which a test may stand in for.
    static func run(_ arguments: [String], appIDHash: Data = appIDHash,
                    check: ([String], Data) -> Outcome = checked) -> Outcome {
        let outcome = check(arguments, appIDHash)
        return Outcome(text: displayed(outcome.text), status: outcome.status, rootCountedAsApples: outcome.rootCountedAsApples)
    }

    static func checked(_ arguments: [String], appIDHash: Data) -> Outcome {
        checked(arguments, appIDHash: appIDHash, applesRoot: appleRoot)
    }

    /// As `checked(_:appIDHash:)`, with the root the report counts as Apple's given: the built-in one, or in a test the
    /// tests' own, so that the words under Apple's root are checked end to end; with who is asked whether macOS judges
    /// certificates here, before anything of the bundle is read; and with what the check has going (`Running`). What it unpacked
    /// is gone when it answers.
    static func checked(_ arguments: [String], appIDHash: Data, applesRoot: Data,
                        asking holds: Judge = macOSJudges, running: Running = Running()) -> Outcome {
        defer { running.removeFolder() }
        return answer(to: arguments, appIDHash: appIDHash, applesRoot: applesRoot, asking: holds, running: running)
    }

    /// What `checked` answers, with what it unpacked still there: `program` takes the answer first and cleans up after it, so
    /// that a slow removal can't cost the reader a finished report.
    private static func answer(to arguments: [String], appIDHash: Data, applesRoot: Data, asking holds: Judge = macOSJudges,
                               running: Running) -> Outcome {
        guard let (path, rootPath) = parse(arguments) else { return Outcome(text: usage, status: 2) }
        var root = (der: appleRoot, name: "Apple's App Attestation Root CA, built in")
        if let rootPath {
            guard let der = rootCertificate(at: URL(fileURLWithPath: rootPath)) else {
                return Outcome(text: "No root certificate could be read from \(shownPath(rootPath)): nothing was checked.\n", status: 2)
            }
            root = (der, "the root certificate in \(shownPath(rootPath))")
        }
        let target = URL(fileURLWithPath: path)
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isFolder) else {
            return Outcome(text: "There is no file or folder at \(shownPath(path)): nothing was checked.\n", status: 2)
        }
        guard macOSJudgesCertificates(asking: holds) else { return Outcome(text: noAnswer, status: 2) }
        if isFolder.boolValue {
            // A ZIP may be given by a link: its bytes are what is checked. A folder is named by where it stands.
            guard kind(of: target) != .typeSymbolicLink else { return Outcome(text: isALink(path, upTo: longestPath), status: 2) }
            return check(target, given: target, root: root, appIDHash: appIDHash, apple: applesRoot)
        }
        switch unpack(target, running: running) {
        case .refused(let reason):
            return Outcome(text: "\(shownPath(path)) was not unpacked: \(shown(reason)). Nothing was checked.\n", status: 2)
        case .unpacked(let folder):
            return check(folder, given: target, root: root, appIDHash: appIDHash, apple: applesRoot)
        }
    }

    /// Why a ZIP must not be unpacked, from its listing by `zipinfo -l`: an entry that is a link, that names a path from
    /// the root or outside the ZIP, more bytes than `largestUnpacked`, or a listing this cannot read; nil when it may be.
    static func refusal(ofListing listing: String) -> String? {
        guard let listed = entries(inListing: listing) else { return "its listing could not be read" }
        for (mode, name) in listed.entries {
            if mode.hasPrefix("l") { return "it contains a link (\(name))" }
            if name.hasPrefix("/") || name.split(separator: "/").contains("..") { return "it names a path outside itself (\(name))" }
        }
        if listed.unpackedBytes > largestUnpacked {
            return "it would unpack to \(listed.unpackedBytes) bytes, more than a phone keeps of media"
        }
        return nil
    }

    /// Why a ZIP must not be read unless it is laid out as one plain ZIP: one
    /// unbroken run of files from its first byte, each file's own header naming it as the index does (its position, name,
    /// flags, method, checksum and sizes, or zero sizes and a data descriptor that does), a stored file's two sizes the
    /// same, and after its data only when both are 0, a folder's entry holding nothing, each file's extra fields, in its
    /// header and in the index, of the kinds genuine ZIPs carry, the index right after the last file and the end record
    /// right after the index, nothing after that but a comment that holds no end record's signature; no ZIP64, split,
    /// encrypted or otherwise compressed file. Readers that go by the index and readers that read a ZIP front to back then
    /// take the same bytes for each file under the same name; in a ZIP that holds a second archive, or whose index or
    /// headers name a file otherwise, they do not. It interprets the headers only: whether a compressed file's stream
    /// fills the bytes it is given, `bsdtar` checks as it unpacks it. Nil when the layout holds.
    static func refusal(ofLayout file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return "it could not be read" }
        defer { try? handle.close() }
        do {
            try ZIPLayout(handle: handle).check()
            return nil
        } catch let problem as ZIPLayout.Problem {
            return problem.text == ZIPLayout.Problem.noEnd.text ? "it is not a ZIP that macOS can read"
                : "it is not laid out as one plain ZIP (\(problem.text))"
        } catch {
            return "it could not be read"
        }
    }

    /// Why a ZIP must not be unpacked when its readings disagree: its listing by `zipinfo
    /// -l` (the ZIP's index), `bsdtar -tv` reading it as it unpacks it (`unpacking`), and `bsdtar -tv` reading it front
    /// to back from each entry's own header (`streaming`) must name the same entries, each of the same kind, in any
    /// order; nil when they do. A ZIP's index and an entry's header can name it differently, and macOS's unzip tool
    /// writes the header's name: an entry the index names as a folder would be unpacked as a file past the count, and an
    /// entry the index leaves out shows only to a reader that reads a ZIP front to back.
    static func refusal(ofListing listing: String, unpacking: String, streaming: String) -> String? {
        guard let index = entries(inListing: listing)?.entries.map({ named($0.mode, $0.name) }),
              let read = readerEntries(inListing: unpacking), let stream = readerEntries(inListing: streaming) else {
            return "its listing could not be read"
        }
        let indexed = index.sorted()
        return read.sorted() == indexed && stream.sorted() == indexed ? nil : "its index and its entries name different files"
    }

    /// The number of file entries a ZIP's listing by `zipinfo -l` names: every entry but a folder (its mode "d", or its
    /// name ending in "/"), an entry of no stated type ("?", as Python's zipfile writes one) included; nil when the
    /// listing cannot be read. What the ZIP unpacks to must hold as many plain files.
    static func fileEntries(inListing listing: String) -> Int? {
        entries(inListing: listing)?.entries.filter { !$0.mode.hasPrefix("d") && !$0.name.hasSuffix("/") }.count
    }

    /// Why what a ZIP unpacked to must not be read, checked after the listing it gave of itself:
    /// anything but plain files and folders (a link, a device, a pipe), more bytes than `largestUnpacked`, or
    /// a number of plain files other than `listedFiles`, the file entries of its listing:
    /// two entries for one file (the same name twice, or names a Mac takes as one), the first written over by the last; a
    /// "._" entry that macOS's unzip tool folds into the file before it as metadata, which it does whatever its options;
    /// or an entry not unpacked. Every name is walked, those beginning "._" too (`EvidenceBundle.names(in:)`). Nil when it
    /// may be read; nil for `listedFiles` leaves the count unchecked.
    static func refusal(ofUnpacked folder: URL, listedFiles: Int? = nil) -> String? {
        let manager = FileManager.default
        var bytes: Int64 = 0
        var files = 0
        var folders = [folder]
        while let current = folders.popLast() {
            guard let names = EvidenceBundle.names(in: current) else { return "what it unpacked to could not be read" }
            for name in names {
                // The attributes of a link are its own, never those of what it points to.
                guard let attributes = try? manager.attributesOfItem(atPath: current.appendingPathComponent(name).path) else {
                    return "what it unpacked to could not be read"
                }
                switch attributes[.type] as? FileAttributeType {
                case .typeDirectory?:
                    folders.append(current.appendingPathComponent(name, isDirectory: true))
                case .typeRegular?:
                    files += 1
                    bytes += (attributes[.size] as? NSNumber)?.int64Value ?? 0
                    if bytes > largestUnpacked { return "it unpacked to more than \(largestUnpacked) bytes, more than a phone keeps of media" }
                default:
                    return "it unpacked to something that is not a plain file (\(name))"
                }
            }
        }
        if let listedFiles, files != listedFiles {
            return files < listedFiles
                ? "it unpacked to fewer files than it lists (\(files) of \(listedFiles)): two entries for one file, or an entry "
                    + "macOS took as another file's metadata"
                : "it unpacked to more files than it lists (\(files) of \(listedFiles))"
        }
        return nil
    }

    /// The entries of a ZIP's listing by `zipinfo -l`, each its mode and its name, and the bytes the listing says they
    /// unpack to; nil when the listing cannot be read.
    private static func entries(inListing listing: String) -> (entries: [(mode: String, name: String)], unpackedBytes: Int64)? {
        let lines = listing.split(separator: "\n").map(String.init)
        guard let headerIndex = lines.firstIndex(where: { $0.hasPrefix("Zip file size:") }),
              let declared = lines[headerIndex].split(separator: " ").last.flatMap({ Int($0) }),
              let totalsIndex = lines.lastIndex(where: { $0.range(of: #"^\d+ files?, \d+ bytes uncompressed"#, options: .regularExpression) != nil }),
              totalsIndex > headerIndex else {
            return nil
        }
        let entryLines = lines[(headerIndex + 1)..<totalsIndex]
        guard entryLines.count == declared else { return nil }
        var entries: [(mode: String, name: String)] = []
        for line in entryLines {
            let fields = line.split(separator: " ", maxSplits: 9, omittingEmptySubsequences: true)
            guard fields.count == 10 else { return nil }
            entries.append((String(fields[0]), String(fields[9])))
        }
        let totals = lines[totalsIndex].split(separator: " ")
        guard totals.count > 3, let unpackedBytes = Int64(totals[2]) else { return nil }
        return (entries, unpackedBytes)
    }

    /// The entries of a ZIP as `bsdtar -tv` lists them (its mode, links, owner, group, size, three fields of date, then
    /// the name), each as `named(_:_:)` gives it; nil when a line cannot be read.
    private static func readerEntries(inListing listing: String) -> [String]? {
        var entries: [String] = []
        for line in listing.split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: true)
            guard fields.count == 9 else { return nil }
            entries.append(named(String(fields[0]), String(fields[8])))
        }
        return entries
    }

    /// An entry as its kind and its name, the way the three readings of a ZIP are compared: a folder (its mode "d", or its
    /// name ending in "/"), a link ("l"), a file ("-", or "?" for no stated type), or another kind.
    private static func named(_ mode: String, _ name: String) -> String {
        let kind = mode.hasPrefix("d") || name.hasSuffix("/") ? "folder"
            : mode.hasPrefix("l") ? "link" : mode.hasPrefix("-") || mode.hasPrefix("?") ? "file" : "other"
        return kind + " " + name
    }

    // MARK: - Reading what is given

    /// The bundle's path and the root's, or nil when the arguments are not one bundle and at most one `--root FILE`.
    private static func parse(_ arguments: [String]) -> (String, String?)? {
        var bundle: String?
        var root: String?
        var rest = arguments[...]
        while let argument = rest.popFirst() {
            if argument == "--root" {
                guard root == nil, let file = rest.popFirst(), !file.hasPrefix("-") else { return nil }
                root = file
            } else if argument.hasPrefix("-") || bundle != nil {
                return nil
            } else {
                bundle = argument
            }
        }
        return bundle.map { ($0, root) }
    }

    /// A certificate's DER from a PEM or DER file; nil when it is neither, or not a certificate. Not private: its tests
    /// read a root as the verifier reads it.
    static func rootCertificate(at file: URL) -> Data? {
        guard let bytes = try? Data(contentsOf: file) else { return nil }
        let text = String(bytes: bytes, encoding: .utf8) ?? ""   // DER is not text
        let der = text.contains("-----BEGIN CERTIFICATE-----") ? Self.der(pem: text) : bytes
        guard let der, SecCertificateCreateWithData(nil, der as CFData) != nil else { return nil }
        return der
    }

    private static func der(pem: String) -> Data? {
        let body = pem.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("-----") }.joined()
        return Data(base64Encoded: body)
    }

    /// The ZIP `file`'s listing by `zipinfo -l`, its index read; nil when macOS cannot read it as a ZIP.
    static func listing(of file: URL, running: Running = Running()) -> String? {
        guard let listing = output(of: [("/usr/bin/zipinfo", ["-l", file.path])], running: running), listing.status == 0 else { return nil }
        return listing.output
    }

    /// How macOS's `bsdtar -tv` reads the ZIP `file`: as it reads it to unpack it
    /// (`unpacking`), and front to back from each entry's own header (`streaming`), through a pipe, since given a file,
    /// even on its standard input, bsdtar reads the index; its ZIP reader's macOS extension off in both. Nil when either
    /// could not read it. No shell runs them, so each can be ended by itself.
    static func readings(of file: URL, running: Running = Running()) -> (unpacking: String, streaming: String)? {
        let list = ["-t", "-v", "--options", "zip:!mac-ext", "-f"]
        guard let unpacking = output(of: [("/usr/bin/bsdtar", list + [file.path])], running: running), unpacking.status == 0,
              let streaming = output(of: [("/bin/cat", ["--", file.path]), ("/usr/bin/bsdtar", list + ["-"])], running: running),
              streaming.status == 0 else {
            return nil
        }
        return (unpacking.output, streaming.output)
    }

    /// The folder a ZIP was unpacked into, or why it was not.
    private enum Unpacking {
        case unpacked(URL)
        case refused(String)
    }

    /// Unpacks the ZIP `file` into a new folder of the check's (`Running.makeFolder`), after checking its layout,
    /// reading its listing and checking that its three readings name the same entries, with macOS's `bsdtar`, which refuses a
    /// path from the root or outside the folder and never writes through a link, then
    /// checks what it unpacked to against the listing; the reason it was not unpacked,
    /// or nil. Its ZIP reader's macOS extension is off: on, it would take a `__MACOSX/._` entry as a file's metadata and
    /// write no file for it, so what the entry holds would reach no check; off, it is a
    /// file the check reports. A "._" entry after the file it names, `bsdtar` folds into that file whatever its options:
    /// the count refuses that ZIP. A file that holds more than the size its headers give it, `bsdtar` writes no further than
    /// that size, and fails: what is written is never more than the listing's bytes, which are within the limit.
    private static func unpack(_ file: URL, running: Running) -> Unpacking {
        // Its layout first, from its headers: one plain run of files, the same to every reader.
        if let reason = refusal(ofLayout: file) { return .refused(reason) }
        guard let listing = Self.listing(of: file, running: running) else { return .refused("it is not a ZIP that macOS can read") }
        if let reason = refusal(ofListing: listing) { return .refused(reason) }
        guard let read = readings(of: file, running: running) else { return .refused("macOS could not read it") }
        if let reason = refusal(ofListing: listing, unpacking: read.unpacking, streaming: read.streaming) { return .refused(reason) }
        guard let listedFiles = fileEntries(inListing: listing) else { return .refused("its listing could not be read") }
        guard let folder = running.makeFolder(),
              output(of: [("/usr/bin/bsdtar", ["-x", "--options", "zip:!mac-ext", "-f", file.path, "-C", folder.path])],
                     running: running)?.status == 0 else {
            return .refused("macOS could not unpack it")
        }
        return refusal(ofUnpacked: folder, listedFiles: listedFiles).map(Unpacking.refused) ?? .unpacked(folder)
    }

    /// Runs `commands`, each reading what the one before it prints: the last one's exit status and what it printed, what is
    /// not text read as nothing; nil when one could not be run. None is still running on return.
    private static func output(of commands: [(path: String, arguments: [String])], running: Running) -> (status: Int32, output: String)? {
        var started: [Process] = []
        defer { started.forEach(running.end) }
        var printed: Pipe?
        for command in commands {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: command.path)
            process.arguments = command.arguments
            if let printed { process.standardInput = printed }
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            guard running.start(process) else { return nil }
            started.append(process)
            printed = output
        }
        guard let last = started.last, let text = printed?.fileHandleForReading.readDataToEndOfFile() else { return nil }
        return (running.finish(last), String(bytes: text, encoding: .utf8) ?? "")
    }

    // MARK: - A check's end (ADR 0131)

    /// How long a check may take. A bundle can be made to keep one busy in more ways than a limit for each could cover, so
    /// one limit ends them all, meant to be far more than a genuine bundle needs.
    static let timeLimit: TimeInterval = 30 * 60

    /// In place of a report when the time is up (`timeLimit`), with exit status 2.
    static let tookTooLong = "The check was stopped after 30 minutes, so nothing was checked. Until a check runs to its end, this bundle shows nothing.\n"

    /// How long the clean-up after a check may take before the program ends without it: far more than the largest ZIP needs,
    /// and there so that a disk that doesn't answer can't keep the program, or Control-C, waiting for ever. Where macOS doesn't
    /// answer while the check makes its folder or starts a tool, `Running` can't be asked either, and the end waits for that; the
    /// signals are given back by then, so that the next Control-C ends the program.
    static let cleanUpLimit: TimeInterval = 60

    /// What a reader is told where the folder `folder`, into which the check unpacked a ZIP, couldn't be removed, or not within
    /// `cleanUpLimit`: photos may be in it. The path is the check's own, never a sender's text.
    static func leftThere(_ folder: URL) -> String {
        "Delete this folder yourself: \(shownPath(folder.path)). The check unpacked the ZIP there and couldn't remove it.\n"
    }

    /// The verifier's program, without its printing: the one place that decides how it ends. The check runs on a thread of its
    /// own, and the first of three things is the end: its answer, a stop from outside (`stops`) or the time that is up
    /// (`limit`). Then what the check had going is ended and what it unpacked removed (`Running.end`), and the outcome is
    /// returned, for `main` to print and end with. A stop counts for as long as it can be heard, also when it comes after
    /// another end, or reached a program of the check's first: Control-C goes to them all, and what the check makes of a
    /// program that ended at it is no word on the ZIP. It says nothing: its status is the one a shell gives such an end, 128 and
    /// the signal's number. What couldn't be removed is said beside any outcome. `check` does the checking, which a test may
    /// stand in for.
    static func program(_ arguments: [String], running: Running = Running(), stops: Stops = Stops(), limit: TimeInterval = timeLimit,
                        cleanUpLimit: TimeInterval = cleanUpLimit,
                        check: @escaping @Sendable ([String], Running) -> Outcome = checkedWhileRunning) -> Outcome {
        let first = FirstEnd()
        stops.tell { _ in first.give(.stopped) }
        let thread = Thread { first.give(.answered(check(arguments, running))) }
        thread.stackSize = 8 << 20   // as the main thread's
        thread.start()
        let end = first.wait(limit)   // time the Mac sleeps does not count
        let cleaned = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            running.end()
            cleaned.signal()
        }
        _ = cleaned.wait(timeout: .now() + cleanUpLimit)
        var outcome: Outcome
        if let stop = stops.done() ?? running.stoppedBy {
            outcome = Outcome(text: "", status: 128 + stop)
        } else if case .answered(let answer) = end {
            outcome = answer
        } else {
            outcome = Outcome(text: tookTooLong, status: 2)
        }
        outcome.besideTheReport = running.left.map(leftThere)
        return outcome
    }

    /// The check that `program` runs: it leaves what it unpacked to the program's own end.
    @Sendable static func checkedWhileRunning(_ arguments: [String], _ running: Running) -> Outcome {
        run(arguments) { answer(to: $0, appIDHash: $1, applesRoot: appleRoot, running: running) }
    }

    /// What ends the wait for a check. Which stop it was, `Stops` keeps.
    private enum End: Sendable {
        case answered(Outcome)
        case stopped
        case timeUp
    }

    /// The first end given, handed to the one thread that waits for it.
    private final class FirstEnd: @unchecked Sendable {   // `end` only under `lock`
        private let lock = NSLock()
        private let given = DispatchSemaphore(value: 0)
        private var end: End?

        func give(_ end: End) {
            lock.lock()
            defer { lock.unlock() }
            guard self.end == nil else { return }
            self.end = end
            given.signal()
        }

        /// The first end, `timeUp` when none was given in `seconds`; from then on none counts.
        func wait(_ seconds: TimeInterval) -> End {
            _ = given.wait(timeout: .now() + seconds)
            lock.lock()
            defer { lock.unlock() }
            let first = end ?? .timeUp
            end = first
            return first
        }
    }

    /// The stops from outside: Control-C, an order to end, and the closing of the Terminal's window. The program listens for
    /// them (`listening`) so that it ends by its own hand, once it has cleaned up; a test gives them itself (`stop`).
    final class Stops: @unchecked Sendable {   // its state only under `lock`
        static let numbers: [Int32] = [SIGINT, SIGTERM, SIGHUP]
        private let lock = NSLock()
        private var told: (@Sendable (Int32) -> Void)?
        private var heard: Int32?
        private var listened: [(number: Int32, before: sig_t?, source: any DispatchSourceSignal)] = []

        /// Listens from here on, until `done`. One that is ignored already, as under `nohup`, stays so.
        static func listening() -> Stops {
            let stops = Stops()
            stops.listened = numbers.compactMap { number in
                let before = signal(number, SIG_IGN)   // or it would end the program before the source hears it
                if unsafeBitCast(before, to: Int.self) == unsafeBitCast(SIG_IGN, to: Int.self) { return nil }
                let source = DispatchSource.makeSignalSource(signal: number, queue: .global(qos: .userInteractive))
                source.setEventHandler { [weak stops] in stops?.stop(number) }
                source.resume()
                return (number, before, source)
            }
            return stops
        }

        /// Whom to tell of a stop; at once of one that has come already.
        func tell(_ told: @escaping @Sendable (Int32) -> Void) {
            lock.lock()
            self.told = told
            let already = heard
            lock.unlock()
            if let already { told(already) }
        }

        func stop(_ number: Int32) {
            lock.lock()
            heard = heard ?? number
            let told = told
            lock.unlock()
            told?(number)
        }

        /// Gives the signals back as they were: the check is over and its end is decided, so a stop may now end the program at
        /// once, however long its report takes to print. The first stop heard until then, nil when there was none.
        @discardableResult func done() -> Int32? {
            lock.lock()
            let listened = listened
            self.listened = []
            lock.unlock()
            for each in listened {
                signal(each.number, each.before)
                each.source.cancel()
            }
            return lock.withLock { heard }
        }
    }

    /// What a check has going outside its own memory: the programs it started and the folder it unpacks into. The check
    /// starts and makes them through this, so that whoever ends it from another thread leaves neither behind.
    final class Running: @unchecked Sendable {   // its state only under `state`
        private let state = NSCondition()
        private let parent: URL
        private let removing: @Sendable (URL) -> Void
        private var ended = false
        private var programs: [Process] = []
        private var folder: URL?
        private var removes = false
        private var stop: Int32?

        /// Unpacks into a folder of its own in `parent`, removed by `removing`: the Mac's temporary folder, or a test's.
        init(in parent: URL = FileManager.default.temporaryDirectory, removing: @escaping @Sendable (URL) -> Void = MalinoisVerifier.remove) {
            self.parent = parent
            self.removing = removing
        }

        /// The stop that ended one of the check's programs, when it was one and not the check itself.
        var stoppedBy: Int32? { state.withLock { stop } }

        /// The folder made, unless it is known to be gone: also while its removal still goes on. Asks no disk.
        var left: URL? { state.withLock { folder } }

        /// Starts `process`; false when it could not be, or the check has been ended.
        func start(_ process: Process) -> Bool {
            state.withLock {
                guard !ended, (try? process.run()) != nil else { return false }
                programs.append(process)
                return true
            }
        }

        /// Waits until `process` has ended by itself; its exit status.
        func finish(_ process: Process) -> Int32 {
            process.waitUntilExit()
            state.withLock {
                programs.removeAll { $0 === process }
                if process.terminationReason == .uncaughtSignal, Stops.numbers.contains(process.terminationStatus) {
                    stop = stop ?? process.terminationStatus
                }
            }
            return process.terminationStatus
        }

        /// Ends `process`, if it still runs, and waits until it has.
        func end(_ process: Process) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            _ = finish(process)
        }

        /// Makes the check's folder and gives it; nil when it could not be made, or the check has been ended.
        func makeFolder() -> URL? {
            let made = parent.appendingPathComponent("malinois-verify-\(UUID().uuidString)", isDirectory: true)
            return state.withLock {
                guard !ended, folder == nil, (try? FileManager.default.createDirectory(at: made, withIntermediateDirectories: false)) != nil else {
                    return nil
                }
                folder = made
                return made
            }
        }

        /// Removes the folder made, if one was, and returns once that is done, whichever thread removes it: an end that only
        /// found it taken would let the program end in the middle of a removal. Only one that is gone is forgotten (`left`).
        func removeFolder() {
            state.lock()
            while removes { state.wait() }
            guard let made = folder else { return state.unlock() }
            removes = true
            state.unlock()
            removing(made)
            let gone = MalinoisVerifier.isGone(made)
            state.lock()
            if gone { folder = nil }
            removes = false
            state.broadcast()
            state.unlock()
        }

        /// Ends the check for good: no program starts and no folder is made from here on, those running are ended, and then
        /// the folder goes, so that nothing writes into it again.
        func end() {
            let going = state.withLock {
                ended = true
                return programs
            }
            going.forEach(end)
            removeFolder()
        }
    }

    /// Removes the folder `folder` and all it holds. A ZIP gives its folders' permissions too: one that nobody may write in
    /// or open would keep its files, so each folder is made its owner's again first. No link is followed.
    @Sendable static func remove(_ folder: URL) {
        if (try? FileManager.default.removeItem(at: folder)) != nil { return }
        var folders = [folder]
        while let current = folders.popLast() {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: current.path)
            folders += (EvidenceBundle.names(in: current) ?? []).map { current.appendingPathComponent($0) }.filter { kind(of: $0) == .typeDirectory }
        }
        try? FileManager.default.removeItem(at: folder)
    }

    /// Whether nothing is at `url` any more; where that can't be told, it isn't gone.
    private static func isGone(_ url: URL) -> Bool {
        var status = stat()
        return lstat(url.path, &status) != 0 && errno == ENOENT
    }

    // MARK: - The bundle's folder

    /// The bundle's folder: `folder` itself when it holds the index, or its one folder that does, every name looked at; or
    /// why there is no such one, in words: none, more than one, or a link where a folder should be. What a name is, is asked
    /// before anything in it, so nothing behind a link is looked for: whether a link leads to a bundle isn't known.
    private static func bundleFolder(in folder: URL, given: URL) -> (folder: URL?, problem: String) {
        func holdsTheIndex(_ folder: URL) -> Bool { kind(of: folder.appendingPathComponent(EvidenceBundle.indexName)) != nil }
        if holdsTheIndex(folder) { return (folder, "") }
        let inside = (EvidenceBundle.names(in: folder) ?? []).sorted().map { folder.appendingPathComponent($0, isDirectory: true) }
        let folders = inside.filter { kind(of: $0) == .typeDirectory && holdsTheIndex($0) }
        if folders.count == 1 { return (folders[0], "") }
        if folders.count > 1 {
            return (nil, "\(shownPath(given.path)) contains \(folders.count) Malinois evidence bundles "
                + "(\(folders.map { shown($0.lastPathComponent) }.joined(separator: ", "))): nothing was checked. Check each by itself.\n")
        }
        if let link = inside.first(where: { kind(of: $0) == .typeSymbolicLink }) { return (nil, isALink(link.lastPathComponent)) }
        return (nil, "\(shownPath(given.path)) contains no Malinois evidence bundle (no \(EvidenceBundle.indexName)): nothing was checked.\n")
    }

    /// What is said of a link in place of a folder: what it leads to can lie anywhere, and is not what was handed over.
    private static func isALink(_ name: String, upTo longest: Int = longestValue) -> String {
        "\(shown(name, upTo: longest)) is a link, which this verifier does not follow: nothing was checked. Give it the folder itself.\n"
    }

    /// What is at `url`; a link is a link, never what it points to. nil when there is nothing.
    private static func kind(of url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
    }

    // MARK: - The check and its report

    /// What a pass shows and what it cannot, printed under PASS and only there:
    /// SECURITY.md's "Evidence
    /// someone else can check", in short. `passParagraph(applesRoot:development:)` gives it under each verdict.
    static let passWords = passParagraph(applesRoot: true)

    /// The paragraph under the verdict: `passWords` under PASS, Apple's root as built in; under another root, under NOT
    /// CHECKED AGAINST APPLE, it begins "This result shows:", its keys are certified under the root given, and the KEYS
    /// line's environment is not called Apple's. Under MADE WITH A DEVELOPMENT COPY (`development`, Apple's root) it begins
    /// so too, and what it cannot show names the copy that recorded the event.
    static func passParagraph(applesRoot: Bool, development: Bool = false) -> String {
        let development = applesRoot && development
        let key = applesRoot ? "Apple certified for Malinois" : "certified under the root certificate given"
        let app = development ? "that a copy from the App Store or TestFlight recorded the event" : "that the app that signed was the App Store's"
        let shows = (applesRoot && !development ? "A pass shows:" : "This result shows:")
            + " each signature was made by a key \(key); the record, and each photo, clip "
            + "and trace in this ZIP, is byte for byte what was signed; and the ZIP accounts for every counter of the export's "
            + "key up to the export. The ZIP shows in full the record and the status entries the phone included with it, and "
            + "the other records in it only as fingerprints.\n"
        // The most important first: SECURITY.md has each in full.
        let cannotShow = "It cannot show: that the phone itself recorded everything it signed; what else the phone recorded, or "
            + "signed with another key, for example before a restore from a backup; that a record or signature the phone names as "
            + "gone was lost in the way it says; which iPhone made the ZIP or whose (any Malinois on any iPhone signs the same "
            + "way); that the phone's clock was right; what the event means; whether a record ever left the phone; whether the "
            + "status entries included are all of its armed session's; that the phone was not compromised; \(app) (the KEYS line "
            + "names each key's \(applesRoot ? "Apple environment" : "environment"), and from iOS 27 its kind of build); or "
            + "that every signature at a counter the phone's count went back over is here: a check sees the counters, not how "
            + "many times each was given out.\n"
        return shows + cannotShow + "Read both lists in full before you rely on this result: SECURITY.md in Malinois's repository, "
            + "\"Evidence someone else can check\".\n"
    }

    /// How the KEYS line names a key that checks out: Apple's certification only under Apple's root as built in.
    static func certifiedWords(applesRoot: Bool) -> String {
        applesRoot ? "certified by Apple for Malinois" : "certified under the root certificate given"
    }

    /// The verdict in place of PASS when the bundle checks out against a root certificate given that is not, byte for
    /// byte, Apple's as built in (`isApplesRoot`), with exit status `notCheckedStatus`.
    static let notCheckedVerdict = "NOT CHECKED AGAINST APPLE"

    /// Printed directly under `notCheckedVerdict`.
    static let notCheckedAgainstApple = "The bundle checks out only against the root certificate given, which is not Apple's App Attestation Root CA as built into this verifier. Trust this result only if you downloaded that file from apple.com yourself, never if it came with the bundle or from its sender."

    /// The exit status of a bundle that checks out only against such a root: neither a pass (0) nor problems (1).
    static let notCheckedStatus: Int32 = 3

    /// The verdict in place of PASS when a bundle checks out against Apple's root and a copy of Malinois that isn't the App
    /// Store's or TestFlight's made a key or a signature in it (`EvidenceBundle.Report.developmentKeys`), one being enough,
    /// with exit status `developmentStatus` (ADR 0130).
    static let developmentVerdict = "MADE WITH A DEVELOPMENT COPY"

    /// Printed directly under `developmentVerdict`.
    static let developmentExplanation = "The record and its files are as they were signed, but a development copy of Malinois made at least one key or signature in this bundle; the KEYS part says which. Malinois's developer makes such copies for testing, and they can be changed to sign anything: do not rely on this bundle as evidence. A copy from the App Store or TestFlight makes no such key or signature."

    /// The exit status of such a bundle: a number of its own, so that nothing takes it for a pass, or for a bundle that
    /// Apple vouches nothing for.
    static let developmentStatus: Int32 = 4

    /// The end of a report that found no problem, the one place that picks it: the verdict with the line under it, and the
    /// exit status. A root that is not Apple's comes first: under it the word "development" is that root's owner's.
    static func verdict(applesRoot: Bool, development: Bool) -> (text: String, status: Int32) {
        guard applesRoot else { return (notCheckedVerdict + "\n" + notCheckedAgainstApple + "\n", notCheckedStatus) }
        return development ? (developmentVerdict + "\n" + developmentExplanation + "\n", developmentStatus) : ("PASS\n", 0)
    }

    /// The last line of a report that names problems.
    static let notAPass = "This is not a pass. The problems are listed above."

    /// In place of a report where macOS judges no certificate (`macOSJudgesCertificates`), with exit status 2.
    static let noAnswer = "macOS gave no answer about certificates, so nothing was checked. This says nothing about the bundle. Run the verifier again from the Terminal app.\n"

    /// Whether macOS judges certificates here at all: asked, as a key's chain is, about Apple's own root as built in, at a
    /// moment inside its life whatever this Mac's clock says. A program in a restricted shell gets no answer, and every
    /// genuine key would read as not certified. Nothing in a bundle changes what is asked, so a forged chain is still named
    /// as one. `holds` is who is asked: macOS (`macOSJudges`), or a test's own in a test.
    static func macOSJudgesCertificates(asking holds: Judge) -> Bool {
        holds([appleRoot], [appleRoot], Date(timeIntervalSince1970: 1_767_225_600))   // 2026-01-01
    }

    /// Whether certificates hold to one of the roots at a moment.
    typealias Judge = (_ chain: [Data], _ roots: [Data], _ moment: Date) -> Bool

    /// macOS's own answer, by the way a key's chain is judged.
    static func macOSJudges(_ chain: [Data], _ roots: [Data], _ moment: Date) -> Bool {
        EvidenceVerifier.chainHolds(chain, roots: roots, at: moment)
    }

    /// Whether the certificate macOS anchors the check on, the first in `der`, is byte for byte the Apple root built
    /// into this verifier (`apple`; the tests' own in a test): only then does a report name Apple's certification.
    /// A file of Apple's root followed by more bytes is Apple's; one whose first certificate is
    /// another root is not.
    static func isApplesRoot(_ der: Data, apple: Data = appleRoot) -> Bool {
        guard let anchor = SecCertificateCreateWithData(nil, der as CFData) else { return false }
        return SecCertificateCopyData(anchor) as Data == apple
    }

    /// Checks the bundle in `folder`, the folder given or the one a ZIP unpacked to, naming what was given (`given`)
    /// wherever the report names it: the bundle by its folder's name or, when its index lies at the root of a ZIP, by
    /// the ZIP's own name, never by the folder the ZIP unpacked to. Under a root other than
    /// Apple's as built in, the keys and the words name the root given, and a bundle that checks out gets NOT CHECKED
    /// AGAINST APPLE, the line saying why and status 3 in place of PASS and status 0; `verdict(applesRoot:development:)`
    /// picks the end.
    private static func check(_ folder: URL, given: URL, root: (der: Data, name: String), appIDHash: Data,
                              apple: Data) -> Outcome {
        let found = bundleFolder(in: folder, given: given)
        guard let bundle = found.folder else { return Outcome(text: found.problem, status: 2) }
        let name = shown(bundle.standardizedFileURL == folder.standardizedFileURL ? given.lastPathComponent : bundle.lastPathComponent)
        let report: EvidenceBundle.Report
        do {
            report = try EvidenceBundle.check(bundle, appIDHash: appIDHash, roots: [root.der])
        } catch {
            return Outcome(text: "\(name) is not a bundle this verifier reads (\(describe(error))): nothing was checked.\n",
                           status: 2)
        }
        // What lies beside the bundle's folder in what was given: a bundle accounts for every file.
        guard let beside = beside(bundle, in: folder) else {
            return Outcome(text: "\(shownPath(given.path)) could not be listed: nothing was checked.\n", status: 2)
        }
        return outcome(of: report, named: name, beside: beside, rootName: root.name, applesRoot: isApplesRoot(root.der, apple: apple))
    }

    /// The report on what a bundle's check found, and how it ends: in its problems, where there is one, or else in a verdict.
    static func outcome(of report: EvidenceBundle.Report, named name: String, beside: (unlisted: [String], ignored: [String]),
                        rootName: String, applesRoot: Bool) -> Outcome {
        var text = "Malinois evidence check of \(name) (this name is not signed)\n"
        text += "Checked against \(rootName). Times are this Mac's, with their offset from UTC.\n"
        let problems = describe(report, beside: beside, applesRoot: applesRoot, into: &text)
        if problems.isEmpty {
            // The verdict, then what a check shows and what it cannot.
            let development = !report.developmentKeys.isEmpty
            let end = verdict(applesRoot: applesRoot, development: development)
            text += "\n" + end.text + "\n" + passParagraph(applesRoot: applesRoot, development: development)
            return Outcome(text: text, status: end.status, rootCountedAsApples: applesRoot)
        }
        // The last line is the check's own: a problem can end with a word of the sender's.
        text += "\nPROBLEMS (\(problems.count)):\n" + problems.map { "  - \($0)\n" }.joined() + "\n" + notAPass + "\n"
        return Outcome(text: text, status: 1, rootCountedAsApples: applesRoot)
    }

    /// What lies beside the bundle's folder in the folder given (`folder`, or the folder a ZIP unpacked to), each by its
    /// name, in order: nothing when that folder is the bundle's own; otherwise every other entry, those beginning "._"
    /// too, macOS's `.DS_Store` files apart. nil when the folder cannot be listed.
    private static func beside(_ bundle: URL, in folder: URL) -> (unlisted: [String], ignored: [String])? {
        guard bundle.standardizedFileURL != folder.standardizedFileURL else { return ([], []) }
        guard let names = EvidenceBundle.names(in: folder) else { return nil }
        var unlisted: [String] = []
        var ignored: [String] = []
        for name in names where name != bundle.lastPathComponent {
            let isPlainFile = kind(of: folder.appendingPathComponent(name)) == .typeRegular
            if name == ".DS_Store", isPlainFile { ignored.append(name) } else { unlisted.append(name) }
        }
        return (unlisted.sorted(), ignored.sorted())
    }

    /// Writes the report into `text`, with what lies `beside` the bundle's folder, and returns what it found other than
    /// what a whole bundle shows. The record's block follows the line naming it, labelled once the whole check is known.
    private static func describe(_ report: EvidenceBundle.Report, beside: (unlisted: [String], ignored: [String]),
                                 applesRoot: Bool, into text: inout String) -> [String] {
        text += "The record shared: \(report.record.uuidString)\n"
        var rest = ""
        let problems = describeChecks(report, beside: beside, applesRoot: applesRoot, into: &rest)
        text += recordBlock(report, passed: problems.isEmpty) + rest
        return problems
    }

    /// Everything the report says after the record's block: its keys, signatures, counters, export, revisions,
    /// attachments, the phone's notes and any other file, and the problems found there. A key that checks out is named
    /// in `certifiedWords(applesRoot:)`'s words.
    private static func describeChecks(_ report: EvidenceBundle.Report, beside: (unlisted: [String], ignored: [String]),
                                       applesRoot: Bool, into text: inout String) -> [String] {
        var problems: [String] = []
        text += "\nKEYS\n"
        let builds = buildsThatSigned(report)
        for check in report.keys {
            guard let key = check.key else {
                problems.append("key \(short(check.keyID)) is not certified: \(check.problem.map(describe) ?? "no reason given")")
                text += "  key \(short(check.keyID)): NOT certified\n"
                continue
            }
            text += "  key \(short(key.keyID)): \(certifiedWords(applesRoot: applesRoot)), as of \(time(key.judgedAt)); "
                + "\(key.environment.rawValue) environment\(channel(key.category, key.bundleVersion)); "
                + "its statement made \(time(ms: key.statement.signedAt)) by Malinois \(shown(key.statement.app))"
                + (key.statement.follows.map { ", following key \(short($0))" } ?? "") + "\n"
            // The line above names the build the key was certified under, which need not be the one that signed.
            text += "    whole ID: \(EvidenceHash.hex(key.keyID))\n    its signatures here, by kind of build: "
                + kindsOfBuild(builds[key.keyID, default: []]) + "\n"
        }

        // Every key the export's or one it follows: another phone's key, or one no restore led from;
        // where the export's chain stops at a key the bundle does not hold certified, in words true of any key it cannot
        // reach.
        for keyID in report.unrelatedKeys {
            let why = report.chainBreak.map {
                "cannot be tied to the export's key; the export's chain stops at key \(short($0)), "
                    + "which this bundle does not certify"
            } ?? "neither the export's key nor a key it follows"
            problems.append("key \(short(keyID)): \(why)")
        }

        problems += describeSignatures(report, into: &text)

        text += "\nCOUNTERS\n"
        for sequence in report.sequences {
            let missing = sequence.missing.isEmpty ? "none missing" : "missing: \(ranges(sequence.missing))"
            // Named by the key's own unkept statement: information, not a problem (ADR 0073).
            let unkept = sequence.unkept.isEmpty ? "" : "made by App Attest and not kept by the phone: \(ranges(sequence.unkept)); "
            // Another key's word is named as that key's: any iPhone can make a key that follows this one.
            let later = sequence.retiredByLaterKeys.map { "retired by a later key, \(short($0.keyID)): \(ranges($0.counters)); " }.joined()
            let own = sequence.retiredByItself.isEmpty && !later.isEmpty ? "" : "retired: \(ranges(sequence.retiredByItself)); "
            text += "  key \(short(sequence.keyID)): \(ranges(EvidenceForm.counterRanges(sequence.counters))); \(own)\(later)\(unkept)\(missing)\n"
            if !sequence.missing.isEmpty { problems.append("key \(short(sequence.keyID)): counters missing: \(ranges(sequence.missing))") }
            // Two genuine signatures on one counter: App Attest's count went back (a forced restart; ADR
            // 0077). Only the key can make either, so neither is forged, which says nothing of what else the bundle held at that
            // counter: information, with what it costs a check.
            if !sequence.repeated.isEmpty {
                text += "  key \(short(sequence.keyID)): \(sequence.mostAtOneCounter > 2 ? "two or more" : "two") signatures each "
                    + "at \(ranges(EvidenceForm.counterRanges(sequence.repeated))): the "
                    + "phone's count went back, as after a forced restart. At these counters a statement taken out, or cut down to its "
                    + "fingerprint, leaves no gap, even one the export names or one saying a record left the phone's log\n"
            }
            if !sequence.signedAgain.isEmpty { problems.append("key \(short(sequence.keyID)): signed again: \(sequence.signedAgain)") }
        }
        text += followedNotes(report)

        text += "\nTHE EXPORT\n"
        if let export = report.export {
            // Its key is the newest of the chain that begins with it, and the only one to compare with the sender's: a backup
            // restored onto another iPhone brings the sender's old keys into its bundles, whole and certified.
            if let keyID = report.keyOrder.last {
                text += "  signed by key \(EvidenceHash.hex(keyID))\n    compare this ID with the one the sender gave you. A match with "
                    + "another key in this report doesn't count.\n"
            }
            text += "  the record at revision \(export.revision), exported \(time(ms: export.signedAt)) by Malinois \(shown(export.app))\n"
            text += "  the statements it names as shown: \(namedAsShown(report))\n"
            text += "  the statements shown in full: " + (report.unnamed.isEmpty ? "all named by it\n" : "NOT all named by it\n")
        } else {
            text += "  none\n"
            problems.append("no export statement: where the bundle ends is not accounted for")
        }
        if !report.afterExport.isEmpty { problems.append("counters of the export's key after it: \(report.afterExport)") }
        if !report.unshown.isEmpty {
            problems.append("the export names statements the bundle does not show: "
                + report.unshown.map { "key \(short($0.keyID)) \(ranges($0.counters))" }.joined(separator: "; "))
        }
        if !report.unnamed.isEmpty {
            problems.append("statements shown in full that the export does not name: "
                + report.unnamed.map { "key \(short($0.keyID)) \(ranges($0.counters))" }.joined(separator: "; "))
        }

        text += "\nTHE RECORD'S REVISIONS: \(report.revisions.map { String($0.revision) }.joined(separator: ", "))\n"
        if let missing = missingRevisions(report.missingRevisions, count: report.missingRevisionCount) { problems.append(missing) }
        if !report.revisionsInOrder { problems.append("the record's revisions are not in order") }
        // The other records shown in full: from 1.11 on no phone's counters can cross (ADR 0077).
        for record in report.recordsOutOfOrder { problems.append("the revisions of another record, \(record.uuidString.prefix(8))…, are not in order") }

        text += "\nATTACHMENTS, against the last revision\n"
        for attachment in report.attachments {
            text += "  \(shown(attachment.name)): \(describe(attachment.outcome))\n"
            if attachment.outcome != .matches { problems.append("attachment \(shown(attachment.name)): \(describe(attachment.outcome))") }
        }
        text += earlierAttachments(report)

        for absence in report.absences {
            let records = absence.records.map(\.id.uuidString).joined(separator: ", ")
            problems.append("the phone signed that \(absence.records.count == 1 ? "a record" : "\(absence.records.count) records") "
                + "left its log other than by its limit: \(records)")
        }

        text += "\nTHE PHONE'S NOTES (written beside the signatures, not signed)\n"
            + (report.notes.isEmpty ? "  none\n" : report.notes.map { "  \(describe($0))\n" }.joined())
        problems += otherFiles(report, beside: beside, into: &text)
        problems += report.problems.map(describe)
        return problems
    }

    /// What the report says of the shared record's revisions that are missing: the ones listed, and how many more lie past
    /// where the list ends (`EvidenceVerifier.revisionsListed`); nil when none is missing.
    static func missingRevisions(_ listed: [Int64], count: Int64) -> String? {
        guard count > 0 else { return nil }
        let more = count - Int64(listed.count)
        let past = "past revision \(EvidenceVerifier.revisionsListed)"
        if listed.isEmpty { return "revisions missing: \(more) \(past)" }
        return "revisions missing: \(listed)" + (more > 0 ? " and \(more) more \(past)" : "")
    }

    /// What the report says under THE EXPORT of the statements the export names: whether the bundle holds them all, and, at a
    /// counter where a fingerprint lies beside a statement shown in full, that the export names by counter and so does not
    /// say which of the two it means. Each key is named when more than one holds such a counter.
    private static func namedAsShown(_ report: EvidenceBundle.Report) -> String {
        let whole = report.unshown.isEmpty ? "all in the bundle" : "NOT all in the bundle"
        guard let first = report.ambiguous.first else { return whole }
        let places = report.ambiguous.count == 1 ? ranges(first.counters)
            : report.ambiguous.map { "\(ranges($0.counters)) of key \(short($0.keyID))" }.joined(separator: " and ")
        let ambiguous = Set(report.ambiguous.map(\.keyID))
        let more = report.sequences.contains { ambiguous.contains($0.keyID) && $0.mostAtOneCounter > 2 }
        return whole + (report.unshown.isEmpty ? " by counter" : "") + "; at \(places) \(more ? "another" : "a second") signature is only a "
            + "fingerprint, and the export does not say which of \(more ? "them" : "the two") it names"
    }

    /// What the report says under SIGNATURES, and the problems it finds there: the signatures in the order the keys and
    /// counters prove, the oldest key first, whatever order the bundle's file gives its lines, each
    /// line naming its key when there is more than one, since each key counts from 1. Keys outside the export's chain,
    /// problems of their own, come after it, as the heading then says.
    private static func describeSignatures(_ report: EvidenceBundle.Report, into text: inout String) -> [String] {
        var problems: [String] = []
        text += report.unrelatedKeys.isEmpty ? "\nSIGNATURES, in the phone's order\n"
            : "\nSIGNATURES, in the phone's order, then those of keys outside the export's chain\n"
        for line in report.signatures where line.entry == nil {
            problems.append("signature line \(line.line): \(line.problem.map(describe) ?? "no reason given")")
        }
        // The export's chain first, then the keys outside it, each in the order signed.
        let chain = Set(report.keyOrder)
        let inChain = report.counted.filter { $0.entry.map { chain.contains($0.keyID) } ?? false }
        let outside = report.counted.filter { $0.entry.map { !chain.contains($0.keyID) } ?? false }
        let repeats = Dictionary(grouping: report.repeatedLines.sorted { $0.key < $1.key }, by: \.value).mapValues { $0.map(\.key) }
        let lines = Dictionary(report.signatures.map { ($0.line, $0) }, uniquingKeysWith: { first, _ in first })
        var fingerprints = 0
        for line in inChain + outside {
            guard let entry = line.entry else { continue }
            let counter = (report.keys.count > 1 ? "key \(short(entry.keyID)) " : "") + "counter \(entry.counter)"
            for each in [line.line] + repeats[line.line, default: []] {
                if let problem = lines[each]?.problem { problems.append("\(counter): its statement \(describe(problem))") }
            }
            switch entry.statement {
            case .record(let revision)?:
                var kind = "a record"
                if case .string(let change)? = revision.facts.first(where: { $0.key == "stateChange" })?.value {
                    kind = "status \(shown(change))"
                } else if revision.facts.contains(where: { $0.key == "interrupted" && $0.value == .bool(true) }) {
                    kind = "interruption"
                }
                text += "  \(counter): \(revision.id == report.record ? "THE RECORD SHARED" : kind), revision "
                    + "\(revision.revision), signed \(time(ms: revision.signedAt)) by Malinois \(shown(revision.app)); attachments "
                    + (revision.attachments.isEmpty ? "none" : revision.attachments.map { shown($0.name) }.joined(separator: ", ")) + "\n"
            case .retention(let retention)?:
                let retired = retention.retired.map { "key \(short($0.keyID)) \(ranges($0.counters))" }.joined(separator: "; ")
                text += "  \(counter): retention statement, signed \(time(ms: retention.signedAt)), retiring \(retired)\n"
            case .export(let export)?:
                text += "  \(counter): EXPORT of the record at revision \(export.revision), signed "
                    + "\(time(ms: export.signedAt)) by Malinois \(shown(export.app))\n"
            case .absence(let absence)?:
                let named = absence.records.map { gone in
                    "\(gone.id.uuidString) (revision \(gone.revision)" + (gone.startDate.map { ", recorded \(time(ms: $0))" } ?? "") + ")"
                }
                text += "  \(counter): SIGNED RECORDS NO LONGER IN THE PHONE'S LOG, signed \(time(ms: absence.signedAt)) "
                    + "by Malinois \(shown(absence.app)): \(named.joined(separator: "; "))\n"
            case .unkept(let unkept)?:
                let count = unkept.counters.reduce(UInt64(0)) { $0 + UInt64($1.upperBound - $1.lowerBound) + 1 }
                text += "  \(counter): unkept statement, signed \(time(ms: unkept.signedAt)) by Malinois \(shown(unkept.app)): "
                    + (count == 1 ? "counter \(ranges(unkept.counters)) was" : "counters \(ranges(unkept.counters)) were")
                    + " made by App Attest and not kept by the phone\n"
            case .key?:
                problems.append("\(counter): a key's statement among the signatures")
            case nil:
                fingerprints += 1
            }
            for repeated in repeats[line.line, default: []] { text += "  line \(repeated) repeats line \(line.line): counted once\n" }
        }
        text += "  and \(fingerprints) more signature\(fingerprints == 1 ? "" : "s"), each shown only as the fingerprint of what it signed\n"
        return problems
    }

    /// What the report says under OTHER FILES, and the problems it finds there: what no signature covers, in every report;
    /// and any other file, in the bundle or beside its folder, a problem, since a bundle is only what its layout names; macOS's own
    /// `.DS_Store` files, which Finder leaves in a folder it shows, are named and not checked.
    private static func otherFiles(_ report: EvidenceBundle.Report, beside: (unlisted: [String], ignored: [String]),
                                   into text: inout String) -> [String] {
        text += "\nOTHER FILES\n"
        let other = report.unlisted.map { shown($0) } + beside.unlisted.map { "\(shown($0)), beside its folder" }
        let finders = report.ignored.map { shown($0) } + beside.ignored.map { "\(shown($0)), beside its folder" }
        text += "  \(EvidenceBundle.readmeName), and any comment in the ZIP: not signed, not checked\n"
        text += other.map { "  \($0): NOT part of the bundle\n" }.joined()
        text += finders.map { "  \($0): a file macOS's Finder keeps, not checked\n" }.joined()
        return other.map { "not part of the bundle: \($0)" }
    }

    /// What the report says under ATTACHMENTS after the last revision's: each attachment an earlier revision of the
    /// shared record signed that the last does not (the phone's storage limit removed a photo or clip, and the record was
    /// signed again without it), so a recipient learns it was there; and each the last signed under
    /// a name an earlier revision signed with other bytes, at the first such revision (a photo replaced under its name in
    /// iCloud, downloaded and signed again), so a recipient learns the bytes changed. Neither is a
    /// problem: a thumbnail may change honestly. "none" when there is nothing at all.
    private static func earlierAttachments(_ report: EvidenceBundle.Report) -> String {
        let lastAttachments = report.revisions.last?.attachments ?? []
        let last = Set(lastAttachments.map(\.name))
        var signedIn: [String: Int64] = [:]
        var changedIn: [String: Int64] = [:]
        for revision in report.revisions.dropLast() {
            for attachment in revision.attachments {
                if !last.contains(attachment.name) {
                    signedIn[attachment.name] = revision.revision
                } else if changedIn[attachment.name] == nil,
                          lastAttachments.contains(where: { $0.name == attachment.name && $0.digest != attachment.digest }) {
                    changedIn[attachment.name] = revision.revision
                }
            }
        }
        // An attachment changed under its name is one the last revision signed, so among `report.attachments`.
        if report.attachments.isEmpty, signedIn.isEmpty { return "  none\n" }
        return signedIn.sorted { $0.key < $1.key }.map { name, revision in
            "  \(shown(name)): signed in revision \(revision) but not in the last revision, so not in the bundle\n"
        }.joined() + changedIn.sorted { $0.key < $1.key }.map { name, revision in
            "  \(shown(name)): signed with other bytes in revision \(revision); the bundle contains the last revision's\n"
        }.joined()
    }

    /// What the report says under COUNTERS of each key a later certified key says it follows (as after a restore from a
    /// backup): it may have signed after its last signature here, and nothing in a bundle can show it did not, so it is
    /// said, as a limit of the check rather than a problem; for a key the bundle's index leaves out
    /// too, since a certified key names it. It says only what the later key says: another iPhone can
    /// make a key that follows this one, so nothing here shows both were on one iPhone.
    private static func followedNotes(_ report: EvidenceBundle.Report) -> String {
        let followed = Set(report.keys.compactMap { $0.key?.statement.follows })
        let last = Dictionary(report.sequences.map { ($0.keyID, $0.counters.max()) }, uniquingKeysWith: { first, _ in first })
        return followed.sorted { $0.lexicographicallyPrecedes($1) }.map { keyID in
            let made = last[keyID].flatMap { $0 }.map { "any signatures it made after counter \($0), its last here," }
                ?? "any signatures it made"
            return "  key \(short(keyID)): a later key says it follows it (as after a restore from a backup, though nothing "
                + "here shows both were on one iPhone), so \(made) cannot be accounted for\n"
        }.joined()
    }

    // MARK: - A sender's text

    /// The most of a value of the sender's that a report shows, in characters as written; and of a path, which is the
    /// reader's own: any path macOS takes.
    static let longestValue = 200
    static let longestPath = 1_024

    /// A value from a bundle or a ZIP as the report shows it: what it says, and nothing it could do. A sender
    /// chooses these, so a control character, a line break or a character that reorders a line shows as its escape
    /// (`\u{1B}`): it cannot act on the reader's terminal, or start a line of the report such as a PASS of its own. So does
    /// blank space, but for one space between two signs that show something, and a mark that sits on no such sign; and a value
    /// longer than `longest` is cut, with how much is left out: a long blank would fill the window's lines and put a word of
    /// the sender's at the start of one. A mark counts with the sign it sits on, a letter or a heart, and is written with it.
    static func shown(_ value: String, upTo longest: Int = longestValue) -> String {
        let scalars = Array(value.unicodeScalars)
        var result = ""
        var written = 0
        var followsASign = false   // the last sign that is no mark shows something, in itself or as its code
        for (index, scalar) in scalars.enumerated() {
            guard written < longest else {
                let left = scalars.count - index
                return result + "… (\(left) more character\(left == 1 ? "" : "s"))"
            }
            let staysAsItIs: Bool
            if isMark(scalar) {
                staysAsItIs = followsASign
            } else if isBlank(scalar) {
                staysAsItIs = scalar == " " && followsASign && index < scalars.count - 1 && !isBlank(scalars[index + 1]) && !isMark(scalars[index + 1])
                followsASign = false
            } else {
                staysAsItIs = !isActive(scalar)
                followsASign = true
            }
            let text = staysAsItIs ? String(scalar) : code(scalar)
            result += text
            written += text.unicodeScalars.count
        }
        return result
    }

    /// A path the reader gave, or found in it, as a report shows it.
    static func shownPath(_ path: String) -> String { shown(path, upTo: longestPath) }

    /// The whole report as it leaves: the same, but for its own line breaks, so whatever a value's escaping missed can
    /// only be text.
    static func displayed(_ report: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in report.unicodeScalars {
            if isActive(scalar), scalar != "\n" { result.append(contentsOf: code(scalar).unicodeScalars) } else { result.append(scalar) }
        }
        return String(result)
    }

    private static func code(_ scalar: Unicode.Scalar) -> String { "\\u{\(String(scalar.value, radix: 16, uppercase: true))}" }

    /// Whether a character does something rather than show: a control, a line break, or one that reorders a line.
    private static func isActive(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator: true
        default: false
        }
    }

    /// Whether a character sits on the sign before it, taking no room of its own: an accent, a vowel sign, a variation selector.
    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .enclosingMark: true
        default: false
        }
    }

    /// Whether a character shows nothing and is no mark: every space, the fillers of the Korean script and whatever else
    /// Unicode says is not to be seen, and what macOS draws as nothing all the same: the empty signs of Braille and of music,
    /// the place of an object, Apple's own signs for converting text, and a place among the first 65,536 that has no sign
    /// yet. One with a code in any case (`isActive`) is none, unless it is a line break or a tab: its code shows.
    private static func isBlank(_ scalar: Unicode.Scalar) -> Bool {
        let properties = scalar.properties
        return properties.isWhitespace || (properties.isDefaultIgnorableCodePoint && !isMark(scalar) && !isActive(scalar))
            || (properties.generalCategory == .unassigned && scalar.value < 0x10000)
            || ["\u{2800}", "\u{FFFC}", "\u{1D159}"].contains(scalar) || (0xF850...0xF87F).contains(scalar.value)
    }

    // MARK: - Words

    static func describe(_ error: Error) -> String {
        (error as? EvidenceProblem).map(describe) ?? shown("\(error)")
    }

    static func describe(_ problem: EvidenceProblem) -> String {
        switch problem {
        case .unreadable(let why): "cannot be read: \(shown(why))"
        case .unknownFormat(let format): "is in another format (\(shown(format)))"
        case .formNotFixed: "is not in its fixed form"
        case .notAppAttest: "is not an Apple App Attest certification"
        case .chainNotTrusted: "Apple's certificate chain does not check out to the root"
        case .notForThisStatement: "Apple's certificate is for another statement"
        case .keyMismatch: "its parts do not name one key"
        case .otherApp: "the key belongs to another app than Malinois"
        case .counterNotZero: "its certification has a counter above zero"
        case .unknownEnvironment: "it names an environment Apple does not"
        case .formHashMismatch: "is not the one signed"
        case .signatureMismatch: "the signature is not the key's"
        case .notCertified: "signed by a key the bundle does not certify"
        case .fileMissing(let path): "\(shown(path)) is not in the bundle"
        case .formatNotAsHeld(let named):
            "the bundle names the format \(shown(named)), but what it contains is in "
                + (named == EvidenceBundle.format ? "\(EvidenceBundle.formatWithUnkept) (it contains an unkept statement)"
                   : "\(EvidenceBundle.format) (it contains no unkept statement)")
        }
    }

    private static func describe(_ outcome: EvidenceBundle.AttachmentOutcome) -> String {
        switch outcome {
        case .matches: "as signed"
        case .differs: "DIFFERENT from what was signed"
        case .notInBundle: "signed, but not in the bundle (gone from the phone, or left out)"
        case .notSigned: "in the bundle, but not signed"
        case .unreadable(let problem): describe(problem)
        }
    }

    private static func describe(_ note: EvidenceBundle.Note) -> String {
        switch note {
        case .keyLost(let key, let at):
            "App Attest no longer had key \(short(key)), as after a restore from a backup" + (at.map { ", noted \(time(ms: $0))" } ?? "")
        }
    }

    // MARK: - The record, as a revision signed it

    /// Pure (unit-tested): which revision the record's block names. The export's only when the check passed and the
    /// number shown is the export's own revision number, compared, never inferred from the pass. A label only.
    static func recordLabel(passed: Bool, shown: Int64, exported: Int64?) -> String {
        passed && exported == shown ? "the revision the export names" : "the last this ZIP shows"
    }

    /// The facts the block's own lines read; every other fact the revision sets follows them, by its name.
    private static let blockFacts: Set<String> = ["startDate", "endDate", "triggeredSensors", "stateChange", "interrupted",
                                                  "interruptionCause", "wrongPINCount", "ownerAttributed"]

    /// The record as the last revision this ZIP shows signed it: its times, what tripped or what kind of entry it
    /// is, a wrong PIN's count, the "Right PIN entered" mark and the other facts it sets. A fact the revision lacks (absent, or
    /// null) reads "not in the record", one of another type "unreadable", never filled in; every name and value quoted.
    private static func recordBlock(_ report: EvidenceBundle.Report, passed: Bool) -> String {
        guard let revision = report.revisions.last else { return "\nTHE RECORD: no signed revision of it could be read\n" }
        let label = recordLabel(passed: passed, shown: revision.revision, exported: report.export?.revision)
        var facts: [String: EvidenceJSON] = [:]
        for member in revision.facts where facts[member.key] == nil { facts[member.key] = member.value }
        var text = "\nTHE RECORD, as revision \(revision.revision) signed it (\(label); times are the phone's, shown in "
            + "this Mac's zone)\n"
        text += "  began \(blockTime(facts["startDate"])), ended \(blockTime(facts["endDate"]))\n"
        if report.beganBeforeItsKey {
            text += "  it began more than a day before the key that first signed it was certified: after a restore, a move to a new iPhone "
                + "or the loss of its key, Malinois signs once it has a new one. A wrong clock on the iPhone or an edited record can explain "
                + "it too.\n"
        }
        text += "  " + kindLine(facts) + "\n"
        switch facts["wrongPINCount"] ?? .null {
        case .null: break
        case .int(let count): if count != 0 { text += "  wrong PINs entered: \(count)\n" }
        default: text += "  wrong PINs entered: unreadable\n"
        }
        let mark: String
        switch facts["ownerAttributed"] ?? .null {
        case .null: mark = "not in the record"
        case .bool(true): mark = "yes (recorded while the phone was being disarmed)"
        case .bool(false): mark = "no"
        default: mark = "unreadable"
        }
        // An older iPhone still shows the mark's old name.
        text += "  Right PIN entered mark, called You (disarm) before 1.18: \(mark)\n"
        let others = revision.facts.filter { !blockFacts.contains($0.key) && $0.value.isSet }
        text += "  other facts: " + (others.isEmpty ? "none"
            : others.map { "\(shown($0.key)) \(blockValue($0.value))" }.joined(separator: "; ")) + "\n"
        return text + earlierFacts(report.revisions)
    }

    /// Whether the app itself goes from `earlier` to `later`, as two revisions sign the fact `name` (`EvidenceFactRule`). A
    /// fact no rule names, a newer app's, counts as added when it was not there, and as changed otherwise.
    private static func goesOn(_ name: String, from earlier: EvidenceJSON, to later: EvidenceJSON) -> Bool {
        EvidenceFactRule.ofFacts[name]?.allows(from: earlier, to: later) ?? (!earlier.isSet || earlier == later)
    }

    /// What the record's earlier revisions signed otherwise than the app goes on with a fact, each compared with the next, so
    /// that what was taken back in between is said though the last has it again; and, on a line of its own, what the app added
    /// or updated since. Somebody who changed a record can have done that too, so it is said, and accuses nobody. Each fact
    /// once, at the first revision it holds for. Information: a pass says that a key signed what is shown, not that it never
    /// signed anything else. Empty when nothing differs. Attachments have their own lines (`earlierAttachments`).
    private static func earlierFacts(_ revisions: [EvidenceForm.Record]) -> String {
        guard revisions.count > 1 else { return "" }
        let facts = revisions.map { Dictionary($0.facts.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first }) }
        var otherwise: [String] = []
        var added: [String] = []
        var named = Set<String>()
        for name in revisions.reversed().flatMap({ $0.facts.map(\.key) }) where named.insert(name).inserted {
            let values = facts.map { $0[name] ?? .null }
            let present = values[values.count - 1]
            // `later` is said too when it is not the last, which the block shows, or would read the same.
            func words(_ earlier: Int, _ later: Int) -> String {
                let alike = factValue(name, values[earlier]) == factValue(name, values[later])
                func said(_ at: Int) -> String {
                    "revision \(revisions[at].revision): “\(factValue(name, values[at], exact: alike))”"
                }
                let both = alike || later < values.count - 1
                return "\(factName(name)) (\(said(earlier))\(both ? "; " + said(later) : ""))"
            }
            if let earlier = values.indices.dropLast().first(where: { !goesOn(name, from: values[$0], to: values[$0 + 1]) }) {
                otherwise.append(words(earlier, earlier + 1))
            } else if let earlier = values.firstIndex(where: { $0 != present && ($0.isSet || present.isSet) }) {
                added.append(words(earlier, values.count - 1))
            }
        }
        return (otherwise.isEmpty ? "" : "  an earlier signed revision said otherwise: \(otherwise.joined(separator: ", "))\n"
                + "  Ask the sender about each of these changes. A corrected clock on the iPhone can move the end back.\n")
            + (added.isEmpty ? "" : "  added or updated since an earlier signed revision: \(added.joined(separator: ", "))\n")
    }

    /// A fact's name in the block's words, or its own where the block has none.
    private static func factName(_ name: String) -> String {
        ["startDate": "began", "endDate": "ended", "triggeredSensors": "tripwires", "stateChange": "status entry",
         "interrupted": "interruption", "interruptionCause": "interruption's cause", "wrongPINCount": "wrong PINs entered",
         "ownerAttributed": "Right PIN entered mark"][name] ?? shown(name)
    }

    /// A fact's value as the block prints it; `exact`, a time to the millisecond, where two would read the same.
    private static func factValue(_ name: String, _ value: EvidenceJSON, exact: Bool = false) -> String {
        switch name {
        case "startDate", "endDate": blockTime(value, exact: exact)
        case "triggeredSensors": tripwires(value)
        default: blockValue(value)
        }
    }

    /// The record's kind line: a status entry's kind, an interruption's cause, or the tripwires as signed. The app signs what makes
    /// a record one of the three alone. One that carries another's too has all of it said here, since the block's other facts
    /// leave these out.
    private static func kindLine(_ facts: [String: EvidenceJSON]) -> String {
        let interrupted = facts["interrupted"] ?? .null, cause = facts["interruptionCause"] ?? .null, tripped = facts["triggeredSensors"] ?? .null
        var parts: [String] = []
        if let kind = facts["stateChange"], kind != .null { parts.append("status entry: \(blockText(kind))") }
        if interrupted == .bool(true) { parts.append(cause == .null ? "interruption, with no cause in the record" : "interruption: \(blockText(cause))") }
        let isAnEvent = parts.isEmpty
        if isAnEvent || (tripped != .null && tripped != .array([])) { parts.append("tripwires: " + tripwires(tripped)) }
        if interrupted != .bool(true) {
            if interrupted.isSet { parts.append("interruption: unreadable") }
            if cause != .null { parts.append("interruption's cause: \(blockText(cause))") }
        }
        return parts.joined(separator: "; ")
    }

    /// The tripwires as signed, in one line.
    private static func tripwires(_ value: EvidenceJSON) -> String {
        switch value {
        case .null: return "not in the record"
        case .array(let names):
            if names.isEmpty { return "none" }
            let read = names.compactMap { name -> String? in if case .string(let text) = name { return shown(text) } else { return nil } }
            return read.count == names.count ? read.joined(separator: ", ") : "unreadable"
        default: return "unreadable"
        }
    }

    /// A time fact, in this Mac's zone; "not in the record" or "unreadable" otherwise.
    private static func blockTime(_ value: EvidenceJSON?, exact: Bool = false) -> String {
        switch value ?? .null {
        case .null: return "not in the record"
        case .int(let ms): return exact ? time(ms: ms, format: "yyyy-MM-dd HH:mm:ss.SSS xxx") : time(ms: ms)
        default: return "unreadable"
        }
    }

    /// A text fact, quoted; "not in the record" or "unreadable" otherwise.
    private static func blockText(_ value: EvidenceJSON?) -> String {
        switch value ?? .null {
        case .null: return "not in the record"
        case .string(let text): return shown(text)
        default: return "unreadable"
        }
    }

    /// Any fact's value as the block prints it, names and text quoted at every depth.
    private static func blockValue(_ value: EvidenceJSON) -> String {
        switch value {
        case .null: return "not in the record"
        case .bool(let flag): return flag ? "yes" : "no"
        case .int(let number): return String(number)
        case .string(let text): return shown(text)
        case .array(let items): return "[" + items.map(blockValue).joined(separator: ", ") + "]"
        case .object(let members): return "{" + members.map { "\(shown($0.key)): \(blockValue($0.value))" }.joined(separator: ", ") + "}"
        }
    }

    /// The kinds of build Apple's launch categories name, in the order a report counts them.
    private static let buildNames: [(category: UInt32, name: String)] =
        [(EvidenceAuthenticatorData.appStoreCategory, "App Store"), (EvidenceAuthenticatorData.testFlightCategory, "TestFlight"), (3, "development")]

    /// The kinds of build that signed with each key, one for each signature: a signature once however many lines give it,
    /// but once for each kind of build that made it, so that none the verdict counts goes unnamed.
    private static func buildsThatSigned(_ report: EvidenceBundle.Report) -> [Data: [UInt32?]] {
        struct Made: Hashable {
            let keyID: Data
            let counter: UInt32
            let formHash: Data
            let category: UInt32?
        }
        var seen = Set<Made>()
        var builds: [Data: [UInt32?]] = [:]
        for entry in report.signatures.compactMap(\.entry)
        where seen.insert(Made(keyID: entry.keyID, counter: entry.counter, formHash: entry.formHash, category: entry.category)).inserted {
            builds[entry.keyID, default: []].append(entry.category)
        }
        return builds
    }

    /// How many signatures each kind of build made, given each signature's: "App Store 2, TestFlight 26, not stated 5", a
    /// kind without a name by Apple's number for it, and those from before iOS 27, which state none, last.
    static func kindsOfBuild(_ kinds: [UInt32?]) -> String {
        var counts: [UInt32: Int] = [:]
        for case let kind? in kinds { counts[kind, default: 0] += 1 }
        let named = buildNames.compactMap { kind in counts.removeValue(forKey: kind.category).map { "\(kind.name) \($0)" } }
        let others = counts.sorted { $0.key < $1.key }.map { "category \($0.key): \($0.value)" }
        let unstated = kinds.filter { $0 == nil }.count
        let parts = named + others + (unstated > 0 ? ["not stated \(unstated)"] : [])
        return parts.isEmpty ? "none" : parts.joined(separator: ", ")
    }

    /// Apple's launch category for how the build was signed (iOS 27 and later), and its build number.
    static func channel(_ category: UInt32?, _ build: String?) -> String {
        guard let category else { return "" }
        let name = buildNames.first { $0.category == category }?.name ?? "category \(category)"
        let article = name.first.map { "AEIOU".contains($0) } == true ? "an" : "a"   // "an App Store build"
        return "; \(article) \(name) build" + (build.map { ", build \(shown($0))" } ?? "")
    }

    private static let toTheSecond = "yyyy-MM-dd HH:mm:ss xxx"

    private static func time(_ date: Date, format: String = toTheSecond) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    private static func time(ms: Int64, format: String = toTheSecond) -> String {
        time(Date(timeIntervalSince1970: Double(ms) / 1_000), format: format)
    }

    private static func short(_ id: Data) -> String { String(EvidenceHash.hex(id).prefix(8)) + "…" }

    private static func ranges(_ ranges: [ClosedRange<UInt32>]) -> String {
        ranges.isEmpty ? "none" : ranges.map { $0.lowerBound == $0.upperBound ? "\($0.lowerBound)" : "\($0.lowerBound)…\($0.upperBound)" }
            .joined(separator: ", ")
    }
}

/// A ZIP's headers, read for `MalinoisVerifier.refusal(ofLayout:)`: its end record, its index and each file's own
/// header and data descriptor; its files' bytes are never interpreted, though the end record's search reads the file's
/// tail.
private struct ZIPLayout {
    /// A way the ZIP leaves one plain layout, in words; `noEnd` when it has no end record, so is no ZIP at all.
    struct Problem: Error {
        let text: String
        static let noEnd = Problem(text: "no end record")
    }

    /// The kinds of extra field genuine ZIPs carry: the extended timestamp (0x5455) and Unix owner (0x7875) fields of
    /// the phone's ZIPs and of Info-ZIP's `zip`, and the older Unix field (0x5855) of `ditto` and the Finder's Compress.
    /// Another may change what a reader makes of a file: the Unicode Path field (0x7075) renames it for `bsdtar` alone.
    private static let extraKinds: Set<Int> = [0x5455, 0x7875, 0x5855]

    /// An entry of the index: what the file's own header and data descriptor must repeat.
    private struct Entry {
        let flags: Int, method: Int, crc: UInt64, compressed: UInt64, size: UInt64, name: Data, offset: UInt64
    }

    let handle: FileHandle

    /// Throws the first way the ZIP leaves one plain layout.
    func check() throws {
        let size = try handle.seekToEnd()
        let end = try endRecord(size)
        try checkFiles(try index(at: end.indexOffset, size: end.indexSize, count: end.count), before: end.indexOffset)
    }

    /// `count` bytes from `offset`, all of them, indexed from 0.
    private func read(_ offset: UInt64, _ count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        try handle.seek(toOffset: offset)
        guard let data = try handle.read(upToCount: count), data.count == count else { throw Problem(text: "it ends too soon") }
        return Data(data)
    }

    private static func u16(_ data: Data, _ at: Int) -> Int { Int(data[at]) | Int(data[at + 1]) << 8 }

    private static func u32(_ data: Data, _ at: Int) -> UInt64 { UInt64(u16(data, at)) | UInt64(u16(data, at + 2)) << 16 }

    /// Throws unless `extra`, a file's extra fields in its own header or in the index, is one whole list of fields, each
    /// of a kind in `extraKinds`.
    private static func checkExtras(_ extra: Data) throws {
        var at = 0
        while at < extra.count {
            guard at + 4 <= extra.count, at + 4 + u16(extra, at + 2) <= extra.count else {
                throw Problem(text: "a file's extra fields are not one list of fields")
            }
            guard extraKinds.contains(u16(extra, at)) else {
                throw Problem(text: "a file carries an extra field the check does not allow")
            }
            at += 4 + u16(extra, at + 2)
        }
    }

    /// The end record: the last signature whose record ends the file with its own comment, on one disk, no ZIP64, right
    /// after the index it names. A comment that holds the signature is refused: readers that take its last occurrence
    /// misread the ZIP, or refuse it.
    private func endRecord(_ size: UInt64) throws -> (indexOffset: UInt64, indexSize: UInt64, count: Int) {
        guard size >= 22 else { throw Problem.noEnd }
        let tailLength = Int(min(size, 22 + 65_535))
        let start = size - UInt64(tailLength)
        let tail = try read(start, tailLength)
        let (u16, u32) = (Self.u16, Self.u32)
        let signature = Data([0x50, 0x4B, 0x05, 0x06])
        var last: Int?, found: Int?
        var before = tail.count
        while found == nil, let hit = tail.range(of: signature, options: .backwards, in: 0..<before) {
            let candidate = hit.lowerBound
            last = last ?? candidate
            if candidate + 22 <= tail.count, start + UInt64(candidate) + 22 + UInt64(u16(tail, candidate + 20)) == size {
                found = candidate
            }
            before = candidate
        }
        guard let last else { throw Problem.noEnd }
        guard let at = found else { throw last + 22 <= tail.count ? Problem(text: "bytes after its end") : Problem.noEnd }
        guard at == last else { throw Problem(text: "its comment contains an end record's signature") }
        let count = u16(tail, at + 10), indexSize = u32(tail, at + 12), indexOffset = u32(tail, at + 16)
        guard u16(tail, at + 4) == 0, u16(tail, at + 6) == 0, u16(tail, at + 8) == count, count != 0xFFFF,
              indexSize != 0xFFFF_FFFF, indexOffset != 0xFFFF_FFFF else { throw Problem(text: "a ZIP64 or split archive") }
        guard indexOffset + indexSize == start + UInt64(at), indexSize <= 1 << 24 else {
            throw Problem(text: "its index is not where its end record says")
        }
        return (indexOffset, indexSize, count)
    }

    /// The index: `count` entries that fill it exactly, each on the first disk, its extra fields of the kinds allowed.
    private func index(at offset: UInt64, size: UInt64, count: Int) throws -> [Entry] {
        let index = try read(offset, Int(size))
        let (u16, u32) = (Self.u16, Self.u32)
        var entries: [Entry] = []
        var at = 0
        for _ in 0..<count {
            guard at + 46 <= index.count, u32(index, at) == 0x0201_4B50, u16(index, at + 34) == 0,
                  at + 46 + u16(index, at + 28) <= index.count else { throw Problem(text: "its index is not one list of files") }
            let nameLength = u16(index, at + 28), extraStart = at + 46 + u16(index, at + 28)
            guard extraStart + u16(index, at + 30) <= index.count else { throw Problem(text: "its index is not one list of files") }
            try Self.checkExtras(index.subdata(in: extraStart..<(extraStart + u16(index, at + 30))))
            entries.append(Entry(flags: u16(index, at + 8), method: u16(index, at + 10), crc: u32(index, at + 16),
                                 compressed: u32(index, at + 20), size: u32(index, at + 24),
                                 name: index.subdata(in: (at + 46)..<(at + 46 + nameLength)), offset: u32(index, at + 42)))
            at += 46 + nameLength + u16(index, at + 30) + u16(index, at + 32)
        }
        guard at == index.count else { throw Problem(text: "its index is not one list of files") }
        return entries
    }

    /// The files: from the first byte, each where the one before it ends, its own header (and data descriptor)
    /// repeating its index entry; the index right after the last.
    private func checkFiles(_ entries: [Entry], before indexOffset: UInt64) throws {
        let (u16, u32) = (Self.u16, Self.u32)
        var at: UInt64 = 0
        for entry in entries {
            guard entry.offset == at else { throw Problem(text: "a file is not where the run of files puts it") }
            guard entry.flags & 1 == 0, entry.method == 0 || entry.method == 8, entry.compressed != 0xFFFF_FFFF,
                  entry.size != 0xFFFF_FFFF else { throw Problem(text: "a file is encrypted, ZIP64 or compressed another way") }
            let sizesAfter = entry.flags & 8 != 0
            // Stored with its sizes after its data, a file's end is a guess for a reader that reads front to back; empty,
            // with both its sizes 0, it has none to guess.
            guard !(sizesAfter && entry.method == 0 && (entry.compressed > 0 || entry.size > 0)) else {
                throw Problem(text: "a stored file's sizes come after its data")
            }
            // A stored file is its bytes: readers that trust one size or the other read different bytes.
            guard entry.method != 0 || entry.compressed == entry.size else { throw Problem(text: "a stored file's two sizes differ") }
            let header = try read(at, 30)
            let nameLength = u16(header, 26), extraLength = u16(header, 28)
            guard u32(header, 0) == 0x0403_4B50, u16(header, 6) == entry.flags, u16(header, 8) == entry.method,
                  try read(at + 30, nameLength) == entry.name else { throw Problem(text: "a file's own header names another file") }
            // A folder's entry holds nothing: bytes in it reach no check, and some readers show them.
            guard entry.name.last != UInt8(ascii: "/") || (entry.compressed == 0 && entry.size == 0) else {
                throw Problem(text: "a folder's entry contains bytes")
            }
            try Self.checkExtras(try read(at + 30 + UInt64(nameLength), extraLength))
            let sizes = (u32(header, 14), u32(header, 18), u32(header, 22))
            guard sizes == (entry.crc, entry.compressed, entry.size) || (sizesAfter && sizes == (0, 0, 0)) else {
                throw Problem(text: "a file's sizes differ between its header and the index")
            }
            at += 30 + UInt64(nameLength + extraLength) + entry.compressed
            if sizesAfter { at += try descriptor(at, of: entry) }
        }
        guard at == indexOffset else { throw Problem(text: "bytes between its files and its index") }
    }

    /// The length of `entry`'s data descriptor at `at`, its signature optional; it must repeat the index's sizes.
    private func descriptor(_ at: UInt64, of entry: Entry) throws -> UInt64 {
        let skip: UInt64 = Self.u32(try read(at, 4), 0) == 0x0807_4B50 ? 4 : 0
        let fields = try read(at + skip, 12)
        guard (Self.u32(fields, 0), Self.u32(fields, 4), Self.u32(fields, 8)) == (entry.crc, entry.compressed, entry.size) else {
            throw Problem(text: "a file's data descriptor is not the index's")
        }
        return skip + 12
    }
}
