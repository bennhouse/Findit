import AppKit
import ScovaCore

if CommandLine.arguments.contains("--selftest") {
    let failures = SelfTest.run()
    for f in failures { print("FALLITO:", f) }
    print(failures.isEmpty ? "selftest ok" : "\(failures.count) test falliti")
    exit(failures.isEmpty ? 0 : 1)
}

ScovaApp.main()
