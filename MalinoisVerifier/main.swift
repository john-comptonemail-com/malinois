//
//  main.swift
//  MalinoisVerifier
//
//  The Mac verifier's program: `malinois-verify BUNDLE [--root ROOT]`. What it does is
//  `MalinoisVerifier.program`, which the tests call and which decides how it ends; this prints its report and ends with its
//  status, here and nowhere else: 0 PASS, against Apple's root as built in; 1 problems; 2 nothing checked; 3 NOT CHECKED
//  AGAINST APPLE, the bundle checking out only against a root given that is not Apple's; 4 MADE WITH A DEVELOPMENT COPY
//  (ADR 0130); and, stopped from outside, no report and 128 with the signal's number, 130 for Control-C (ADR 0131). A folder
//  the check couldn't remove is named on the standard error, so that a saved report stays a report, and after the report, so
//  that it is the last thing in the window.
//

import Foundation

let outcome = MalinoisVerifier.program(Array(CommandLine.arguments.dropFirst()), stops: .listening())
FileHandle.standardOutput.write(Data(outcome.text.utf8))
if let left = outcome.besideTheReport { FileHandle.standardError.write(Data(left.utf8)) }
exit(outcome.status)
