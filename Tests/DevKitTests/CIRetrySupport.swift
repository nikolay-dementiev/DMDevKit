import XCTest
import Foundation

/// What `devkit ci-retry` reads: a run, the jobs of its attempt, the annotations of every job that is not green, and
/// optionally the newest runs of the same workflow; written to a scratch folder and passed as options.
struct CIRetrySUT {
    let fixture: EndToEndFixture
    let repository: URL
    let devkit: URL

    /// The files of one decision, as the workflow would fetch them.
    struct Inputs {
        var run: String
        var jobs: String
        var annotations: [String: String] = [:]
        var newer: String?
        var event = "pull_request"
        var workflowName = "CI"
        var payloadAttempt = 1
        var maxReruns = 3
    }

    func decide(_ inputs: Inputs, extra: [String] = [], json: Bool = false) throws -> Captured {
        let folder = fixture.directory.appendingPathComponent("case-\(UUID().uuidString)", isDirectory: true)
        let annotations = folder.appendingPathComponent("annotations", isDirectory: true)
        try FileManager.default.createDirectory(at: annotations, withIntermediateDirectories: true)
        try inputs.run.write(to: folder.appendingPathComponent("run.json"), atomically: true, encoding: .utf8)
        try inputs.jobs.write(to: folder.appendingPathComponent("jobs.json"), atomically: true, encoding: .utf8)
        for (job, text) in inputs.annotations {
            try text.write(to: annotations.appendingPathComponent("\(job).json"), atomically: true, encoding: .utf8)
        }
        var arguments = [
            "--event", inputs.event, "--workflow-name", inputs.workflowName, "--payload-attempt", "\(inputs.payloadAttempt)",
            "--max-reruns", "\(inputs.maxReruns)", "--run", folder.appendingPathComponent("run.json").path,
            "--jobs", folder.appendingPathComponent("jobs.json").path, "--annotations", annotations.path
        ]
        if let newer = inputs.newer {
            try newer.write(to: folder.appendingPathComponent("newer.json"), atomically: true, encoding: .utf8)
            arguments += ["--newer", folder.appendingPathComponent("newer.json").path]
        }
        return try run((json ? ["--json"] : []) + ["ci-retry"] + arguments + extra, throughDevkit: true)
    }

    /// `devkit <arguments>` (or the script itself, which refuses to run outside devkit).
    func run(_ arguments: [String], throughDevkit: Bool = true) throws -> Captured {
        try fixture.capture(devkit.path, arguments, in: repository, environment: fixture.shimmedEnvironment())
    }

    func summaryFile() -> URL {
        fixture.directory.appendingPathComponent("summary-\(UUID().uuidString).md")
    }

    /// The text of a JSON document with one key of the top level replaced.
    static func replacing(_ key: String, with value: Any, in text: String) throws -> String {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], "an object")
        object[key] = value
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return try XCTUnwrap(String(bytes: data, encoding: .utf8), "UTF-8")
    }

    /// The jobs document with the job of this id changed by `change`.
    static func changingJob(_ id: Int, in text: String, _ change: (inout [String: Any]) -> Void) throws -> String {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], "an object")
        var jobs = try XCTUnwrap(object["jobs"] as? [[String: Any]], "the jobs")
        let index = try XCTUnwrap(jobs.firstIndex { ($0["id"] as? Int) == id }, "job \(id)")
        change(&jobs[index])
        object["jobs"] = jobs
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return try XCTUnwrap(String(bytes: data, encoding: .utf8), "UTF-8")
    }
}

extension XCTestCase {
    func makeCIRetrySUT() throws -> CIRetrySUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return CIRetrySUT(fixture: fixture, repository: try fixture.makeRepository(),
            devkit: EndToEndFixture.devkitURL(for: Self.self))
    }
}

extension CIRetrySUT.Inputs {
    /// Attempt 1 of the real run of DMAction: three lost macOS jobs, their annotations, run `failure`.
    static var lostAttempt1: CIRetrySUT.Inputs {
        CIRetrySUT.Inputs(run: CIRetryRealRuns.dmactionRunAttempt1, jobs: CIRetryRealRuns.dmactionJobsAttempt1,
            annotations: CIRetryRealRuns.lostAnnotationsAttempt1, newer: #"{"total_count":0,"workflow_runs":[]}"#)
    }

    /// Attempt 2 of the same run: three other jobs lost.
    static var lostAttempt2: CIRetrySUT.Inputs {
        CIRetrySUT.Inputs(run: CIRetryRealRuns.dmactionRunAttempt2, jobs: CIRetryRealRuns.dmactionJobsAttempt2,
            annotations: CIRetryRealRuns.lostAnnotationsAttempt2, newer: #"{"total_count":0,"workflow_runs":[]}"#,
            payloadAttempt: 2)
    }

    /// The real failure of the lint job of DMDevKit (12 steps).
    static var realFailure: CIRetrySUT.Inputs {
        CIRetrySUT.Inputs(run: CIRetryRealRuns.devkitRunFailure, jobs: CIRetryRealRuns.devkitJobsFailure,
            annotations: [CIRetryRealRuns.devkitFailedJobID: CIRetryRealRuns.devkitFailureAnnotations],
            newer: #"{"total_count":0,"workflow_runs":[]}"#)
    }
}
