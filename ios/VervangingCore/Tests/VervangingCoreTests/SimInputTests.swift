import Foundation
import Testing

// Command-line regression tests for #208, the twin of #206: the built sim refuses more than 20 players and an option
// its command does not take, as `node scripts/sim.mjs` does after #206 (the expected texts below are Node's output).
// They run the sim that `swift test` builds with the tests and puts next to the test bundle.

private final class TestBundleMarker {}

private struct SimRun: Equatable {
    var status: Int32
    var stdout: String
    var stderr: String
}

/// The repo root, so the history fixtures in scripts/fixtures are found from any current directory.
private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..")
    .standardizedFileURL

private func sim(_ arguments: [String]) throws -> SimRun {
    let products = Bundle(for: TestBundleMarker.self).bundleURL.deletingLastPathComponent()
    let process = Process()
    process.executableURL = products.appendingPathComponent("vervanging-sim")
    process.arguments = arguments
    process.currentDirectoryURL = root
    let out = Pipe(), err = Pipe()
    process.standardOutput = out
    process.standardError = err
    try process.run()
    let stdout = out.fileHandleForReading.readDataToEndOfFile()
    let stderr = err.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return SimRun(status: process.terminationStatus, stdout: String(decoding: stdout, as: UTF8.self),
                  stderr: String(decoding: stderr, as: UTF8.self))
}

private func invalid(_ message: String) -> SimRun { SimRun(status: 2, stdout: "", stderr: "sim: \(message)\n") }

private let plan = ["--start", "1,2,3,4,5", "--schedule", "equal"]
private let planUse = "use --players, --start, --schedule, --seed, --swap, --history, --use-history, --json"
private let matchUse = "use --players, --start, --schedule, --seed, --swap, --history, --use-history, --actions, --json"

@Suite struct SimInputTests {
    // #208: no upper limit; sim.mjs overflowed the stack from about 300 players before #206.
    @Test(arguments: ["21", "400", "100000", "1e300", "9007199254740993"])
    func morePlayersThanTheLimitIsInvalidInput(players: String) throws {
        for command in ["plan", "match"] {
            #expect(try sim([command, "--players", players] + plan) == invalid("--players must be 20 or fewer"))
        }
    }

    @Test func theLimitItselfIsAllowed() throws {
        for command in ["plan", "match"] {
            let run = try sim([command, "--players", "20"] + plan)
            #expect(run.status == 0, "\(run.stderr)")
            #expect(run.stderr == "")
        }
    }

    // #208: a typo such as --sede for --seed was ignored, and the plan used the default seed without a word.
    @Test func anUnknownOptionIsInvalidInputForEveryCommand() throws {
        #expect(try sim(["plan", "--players", "10"] + plan + ["--sede", "7"])
            == invalid("unknown option --sede for plan: \(planUse)"))
        #expect(try sim(["match", "--players", "10"] + plan + ["--action", "wissel"])
            == invalid("unknown option --action for match: \(matchUse)"))
        #expect(try sim(["history", "--history", "scripts/fixtures/history-sample.json", "--players", "10"])
            == invalid("unknown option --players for history: use --history, --json"))
    }

    // Without a value it says the option is unknown, not that it needs a value.
    @Test func anUnknownOptionWithoutAValueIsUnknownToo() throws {
        #expect(try sim(["plan", "--players", "10"] + plan + ["--sede"])
            == invalid("unknown option --sede for plan: \(planUse)"))
        #expect(try sim(["match", "--players", "10"] + plan + ["--verbose"])
            == invalid("unknown option --verbose for match: \(matchUse)"))
        #expect(try sim(["history", "--history", "scripts/fixtures/history-sample.json", "--verbose"])
            == invalid("unknown option --verbose for history: use --history, --json"))
    }

    // The names sim.mjs guards against (every JS object has them) are no option here either.
    @Test(arguments: ["constructor", "toString", "__proto__"])
    func anInheritedNameIsNoOption(name: String) throws {
        #expect(try sim(["plan", "--players", "10"] + plan + ["--\(name)", "1"])
            == invalid("unknown option --\(name) for plan: \(planUse)"))
    }

    @Test func theOptionsEachCommandDocumentsAreStillTaken() throws {
        let history = ["--history", "scripts/fixtures/history-catchup.json"]
        let options = ["--seed", "2", "--swap", "6,7"] + history + ["--use-history"]
        let planRun = try sim(["plan", "--players", "12"] + plan + options + ["--json"])
        #expect(planRun.status == 0, "\(planRun.stderr)")
        let matchRun = try sim(["match", "--players", "12"] + plan + options + ["--actions", "wissel", "--json"])
        #expect(matchRun.status == 0, "\(matchRun.stderr)")
        let historyRun = try sim(["history"] + history + ["--json"])
        #expect(historyRun.status == 0, "\(historyRun.stderr)")
    }
}
