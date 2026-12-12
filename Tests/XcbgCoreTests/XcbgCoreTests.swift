import AppKit
import Foundation
import Testing
@testable import XcbgCore

@Suite struct SimulatorListTests {
    @Test func parsesIOSSimulatorsNewestFirst() throws {
        let json = """
        {"devices": {
          "com.apple.CoreSimulator.SimRuntime.iOS-18-0": [
            {"udid": "AAAA-1", "name": "iPhone 16", "state": "Shutdown", "isAvailable": true}
          ],
          "com.apple.CoreSimulator.SimRuntime.iOS-26-2": [
            {"udid": "BBBB-2", "name": "iPhone 17 Pro", "state": "Booted", "isAvailable": true},
            {"udid": "CCCC-3", "name": "iPhone 9", "state": "Shutdown", "isAvailable": true},
            {"udid": "DDDD-4", "name": "Gone", "state": "Shutdown", "isAvailable": false}
          ],
          "com.apple.CoreSimulator.SimRuntime.watchOS-11-0": [
            {"udid": "EEEE-5", "name": "Apple Watch", "state": "Shutdown", "isAvailable": true}
          ]
        }}
        """
        let simulators = try SimulatorList.parse(Data(json.utf8))
        #expect(simulators.map(\.id) == ["CCCC-3", "BBBB-2", "AAAA-1"])
        #expect(simulators[1].label == "iPhone 17 Pro (iOS 26.2)")
        #expect(simulators[1].isBooted)
    }

    @Test func duplicateLabelsGetIDSuffix() {
        let sims = [
            Simulator(id: "11111111-AAAA", name: "iPhone 17", os: "26.2", isBooted: false),
            Simulator(id: "22222222-BBBB", name: "iPhone 17", os: "26.2", isBooted: false),
        ]
        #expect(SimulatorList.labels(sims) == ["iPhone 17 (iOS 26.2) [AAAA]", "iPhone 17 (iOS 26.2) [BBBB]"])
    }
}

@Suite struct PickerMatchTests {
    let labels = ["iPhone 17 Pro (iOS 26.2)", "iPad Air 13-inch (iOS 26.2)", "iPhone 16 (iOS 18.0)"]

    @Test func matchesWordsInAnyOrder() {
        #expect(PickerMatch.matches("pro 17", in: labels) == [0])
        #expect(PickerMatch.matches("ipad", in: labels) == [1])
        #expect(PickerMatch.matches("26.2", in: labels) == [0, 1])
        #expect(PickerMatch.matches("", in: labels) == [0, 1, 2])
    }

    @Test func listNumberComesFirst() {
        #expect(PickerMatch.matches("3", in: labels).first == 2)
        #expect(PickerMatch.matches("#2", in: labels) == [1])
    }
}

@Suite struct SchemeListTests {
    @Test func parsesWorkspaceSchemes() {
        let output = """
        Command line invocation: ...
        {
          "workspace" : { "name" : "App", "schemes" : ["App", "AppTests"] }
        }
        """
        #expect(SchemeList.parse(output) == ["App", "AppTests"])
    }

    @Test func garbageGivesNoSchemes() {
        #expect(SchemeList.parse("xcodebuild: error: nope").isEmpty)
    }
}

@Suite struct XcbInvocationTests {
    @Test func passesEverythingAsFlags() {
        let invocation = XcbInvocation(workspacePath: "/p/App.xcworkspace", scheme: "App", simulatorID: "UUID")
        #expect(invocation.arguments(for: .buildRun) == ["build", "run", "-w", "/p/App.xcworkspace", "-s", "App", "-d", "simulator", "--simulator-id", "UUID"])
        #expect(invocation.arguments(for: .build) == ["build", "-w", "/p/App.xcworkspace", "-s", "App", "-d", "simulator", "--simulator-id", "UUID"])
        #expect(invocation.arguments(for: .test).first == "test")
        #expect(invocation.arguments(for: .log).first == "log")
        #expect(invocation.arguments(for: .run, extra: ["--x"]).first == "run")
        #expect(invocation.arguments(for: .run, extra: ["--x"]).last == "--x")
    }
}

@Suite struct RunPlanTests {
    @Test func singleSimulatorBuildRunThenLogs() {
        let phases = RunPlan.phases(for: .buildRun, simulators: ["A"], streamLogsAfterRun: true)
        #expect(phases == [[RunStep(.buildRun, "A")], [RunStep(.log, "A")]])
    }

    @Test func severalSimulatorsBuildOnceThenRunOnOthers() {
        let phases = RunPlan.phases(for: .buildRun, simulators: ["A", "B", "C"], streamLogsAfterRun: true)
        #expect(phases == [
            [RunStep(.buildRun, "A", extraArguments: ["--no-only-active-resources"])],
            [RunStep(.run, "B"), RunStep(.run, "C")],
            [RunStep(.log, "A"), RunStep(.log, "B"), RunStep(.log, "C")],
        ])
    }

    @Test func noLogsWhenToggledOff() {
        let phases = RunPlan.phases(for: .buildRun, simulators: ["A", "B"], streamLogsAfterRun: false)
        #expect(phases.count == 2)
        #expect(phases.last == [RunStep(.run, "B")])
    }

    @Test func buildAndTestUseFirstSimulator() {
        #expect(RunPlan.phases(for: .build, simulators: ["A", "B"], streamLogsAfterRun: true)
            == [[RunStep(.build, "A", extraArguments: ["--no-only-active-resources"])]])
        #expect(RunPlan.phases(for: .test, simulators: ["A", "B"], streamLogsAfterRun: true) == [[RunStep(.test, "A")]])
        #expect(RunPlan.phases(for: .log, simulators: ["A", "B"], streamLogsAfterRun: false)
            == [[RunStep(.log, "A"), RunStep(.log, "B")]])
        #expect(RunPlan.phases(for: .buildRun, simulators: [], streamLogsAfterRun: true).isEmpty)
    }
}

@Suite struct XcbrcModeTests {
    @Test func xcbHandlesSeveralSimulatorsFromXcbrc() {
        let phases = RunPlan.phases(for: .buildRun, simulators: ["A", "B"], streamLogsAfterRun: true, fromXcbrc: true)
        #expect(phases == [
            [RunStep(.buildRun, "A", passesSimulator: false)],
            [RunStep(.log, "A"), RunStep(.log, "B")],
        ])
    }

    @Test func invocationWithoutSimulatorFlag() {
        let invocation = XcbInvocation(workspacePath: "/p/App.xcworkspace", scheme: "App", simulatorID: "UUID")
        #expect(invocation.arguments(for: .buildRun, passSimulator: false)
            == ["build", "run", "-w", "/p/App.xcworkspace", "-s", "App", "-d", "simulator"])
    }
}

@Suite struct XcbrcTests {
    @Test func parsesLikeXcb() {
        let values = Xcbrc.parse("# comment\nSCHEME=\"App\"\nexport SIMULATOR_ID='X'\nSIMULATOR_IDS=\"A, B,\"\nnot a line\n")
        #expect(values["SCHEME"] == "App")
        #expect(values["SIMULATOR_ID"] == "X")
        #expect(Xcbrc.idList(values["SIMULATOR_IDS"]) == ["A", "B"])
    }

    @Test func updatesInPlaceKeepingOtherLines() {
        let text = "# mine\nSCHEME=\"Old\"\nLOG_SUBSYSTEM=\"com.x\"\nSIMULATOR_IDS=\"A\"\n"
        let updated = Xcbrc.updating(text, with: [("SCHEME", "New"), ("SIMULATOR_IDS", ""), ("SIMULATOR_ID", "Z")])
        #expect(updated == "# mine\nSCHEME=\"New\"\nLOG_SUBSYSTEM=\"com.x\"\nSIMULATOR_ID=\"Z\"\n")
    }

    @Test func createsFromNothing() {
        #expect(Xcbrc.updating("", with: [("SCHEME", "App")]) == "SCHEME=\"App\"\n")
        #expect(Xcbrc.updating("", with: [("SCHEME", "")]) == "")
    }
}

@Suite struct PaneLayoutTests {
    @Test func equalUnlessSavedFits() {
        #expect(PaneLayout.fractions(saved: [], count: 4) == [0.25, 0.25, 0.25, 0.25])
        #expect(PaneLayout.fractions(saved: [0.7, 0.3], count: 3).count == 3)
        #expect(PaneLayout.fractions(saved: [0.7, 0.3], count: 2) == [0.7, 0.3])
        #expect(PaneLayout.fractions(saved: [2, 1, 1], count: 3) == [0.5, 0.25, 0.25])
    }

    @Test func resizeMovesOnlyNeighbors() {
        let result = PaneLayout.resize([0.25, 0.25, 0.5], divider: 0, by: 0.1, minimum: 0.05)
        #expect(abs(result[0] - 0.35) < 1e-9)
        #expect(abs(result[1] - 0.15) < 1e-9)
        #expect(result[2] == 0.5)
    }

    @Test func resizeStopsAtMinimum() {
        let result = PaneLayout.resize([0.5, 0.5], divider: 0, by: 0.9, minimum: 0.1)
        #expect(abs(result[0] - 0.9) < 1e-9)
        #expect(abs(result[1] - 0.1) < 1e-9)
    }
}

@Suite struct ANSIParserTests {
    @Test func stripsCodesAndKeepsText() {
        var parser = ANSIParser()
        let result = parser.attributed("\u{1B}[0;31mError\u{1B}[0m: bad\r\n")
        #expect(result.string == "Error: bad\n")
        let color = result.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        #expect(color == .systemRed)
    }

    @Test func styleCarriesAcrossCalls() {
        var parser = ANSIParser()
        _ = parser.attributed("\u{1B}[1;33mTip")
        #expect(parser.style.bold)
        #expect(parser.style.foreground == 3)
        _ = parser.attributed("\u{1B}[0m")
        #expect(parser.style == ANSIParser.Style())
    }
}

@Suite struct ChildProcessTests {
    @Test func streamsOutputAndExitStatus() async throws {
        let (output, status) = try await run("/bin/sh", ["-c", "echo out; echo err >&2; exit 3"])
        #expect(output.contains("out"))
        #expect(output.contains("err"))
        #expect(status == 3)
    }

    @Test func runsInDirectory() async throws {
        let (output, _) = try await run("/bin/pwd", [], directory: "/usr")
        #expect(output.trimmingCharacters(in: .whitespacesAndNewlines) == "/usr")
    }

    @Test func stopInterruptsWholeGroup() async throws {
        let child = ChildProcess()
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            do {
                // The grandchild `sleep` must die too, or the pipe stays open
                try child.start(executable: "/bin/sh", arguments: ["-c", "sleep 30; echo done"], directory: "/",
                                environment: [:], onOutput: { _ in }, onExit: { continuation.resume(returning: $0) })
            } catch {
                continuation.resume(throwing: error)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { child.stop() }
        }
        #expect(status == 128 + SIGINT, "status \(status)")
    }

    @Test func exitCodeDecoding() {
        #expect(ChildProcess.exitCode(fromWaitStatus: 0) == 0)
        #expect(ChildProcess.exitCode(fromWaitStatus: 1 << 8) == 1)
        #expect(ChildProcess.exitCode(fromWaitStatus: SIGINT) == 130)
    }

    private func run(_ executable: String, _ arguments: [String], directory: String = "/") async throws -> (String, Int32) {
        final class Collector: @unchecked Sendable { var data = Data() }
        let collector = Collector()
        let child = ChildProcess()
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            do {
                try child.start(executable: executable, arguments: arguments, directory: directory, environment: [:],
                                onOutput: { collector.data.append($0) }, onExit: { continuation.resume(returning: $0) })
            } catch {
                continuation.resume(throwing: error)
            }
        }
        return (String(decoding: collector.data, as: UTF8.self), status)
    }
}
