import Foundation
import Testing
@testable import StacheKit

struct ShellTests {
    @Test func returnsOutputAndExitStatus() async throws {
        let output = try await Shell.run("/bin/sh", ["-c", "echo out; echo err >&2; exit 3"])
        #expect(output.status == 3)
        #expect(output.text == "out\n")
        #expect(output.errorText == "err\n")
    }

    /// Many short commands in a row, as `brew` and `simctl` checks run. Each must come back.
    @Test func finishesEveryRun() async throws {
        for _ in 0..<200 {
            #expect(try await Shell.run("/usr/bin/true", []).status == 0)
        }
    }

    @Test func stopsAToolThatRunsTooLong() async throws {
        let output = try await Shell.run("/bin/sleep", ["30"], timeout: .milliseconds(200))
        #expect(output.status != 0)
    }
}
