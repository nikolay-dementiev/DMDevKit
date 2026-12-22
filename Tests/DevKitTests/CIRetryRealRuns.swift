import Foundation

/// Answers of the GitHub REST API for runs of this account, cut with `jq` to the fields `devkit ci-retry` reads. Ids are
/// public run and job ids; no actor, e-mail or URL is kept. The run is run 51024590459 of DMAction (attempts 1 and 2 lost
/// three macOS jobs each, attempt 3 passed) and run 47293393820 of DMDevKit (a real failure of the lint job).
/// The line to redo a file: `gh api repos/<repo>/actions/runs/<id>/attempts/<n>` through `jq` with
/// `{id,name,event,path,head_branch,head_sha,run_attempt,run_number,status,conclusion,created_at}`; jobs through
/// `gh api --paginate .../attempts/<n>/jobs` with `{id,name,status,conclusion,run_attempt,steps:[.steps[]|{number}]}`, kept
/// here as one row per job (id, name, conclusion, number of steps) and written out in that shape;
/// annotations through `gh api repos/<repo>/check-runs/<job id>/annotations` with `{annotation_level,message}`.
enum CIRetryRealRuns {
    /// One job of an attempt: id, name, conclusion and how many steps ran (a job that never got a machine has none).
    struct Job {
        let id: Int
        let name: String
        let conclusion: String
        let steps: Int
    }

    static let dmactionRunAttempt1 = #"""
    {
     "conclusion": "failure",
     "created_at": "2026-12-22T09:39:47Z",
     "event": "pull_request",
     "head_branch": "feat/dmaction-cli",
     "head_sha": "4146519b46f2fcf0b319bfca4f35be81ddb42ff8",
     "id": 51024590459,
     "name": "CI",
     "path": ".github/workflows/ci.yml",
     "run_attempt": 1,
     "run_number": 106,
     "status": "completed"
    }
    """#
    static let dmactionRunAttempt2 = #"""
    {
     "conclusion": "failure",
     "created_at": "2026-12-22T10:11:58Z",
     "event": "pull_request",
     "head_branch": "feat/dmaction-cli",
     "head_sha": "4146519b46f2fcf0b319bfca4f35be81ddb42ff8",
     "id": 51024590459,
     "name": "CI",
     "path": ".github/workflows/ci.yml",
     "run_attempt": 2,
     "run_number": 106,
     "status": "completed"
    }
    """#
    static let dmactionRunAttempt3 = #"""
    {
     "conclusion": "success",
     "created_at": "2026-12-22T10:29:29Z",
     "event": "pull_request",
     "head_branch": "feat/dmaction-cli",
     "head_sha": "4146519b46f2fcf0b319bfca4f35be81ddb42ff8",
     "id": 51024590459,
     "name": "CI",
     "path": ".github/workflows/ci.yml",
     "run_attempt": 3,
     "run_number": 106,
     "status": "completed"
    }
    """#
    static var dmactionJobsAttempt1: String {
        jobsJSON(attempt: 1, jobs: [
        Job(id: 157532883528, name: "changes", conclusion: "success", steps: 9),
        Job(id: 157532983703, name: "docs", conclusion: "success", steps: 6),
        Job(id: 157532983754, name: "watchos (watchOS 26.5)", conclusion: "success", steps: 11),
        Job(id: 157532983768, name: "consumer", conclusion: "cancelled", steps: 0),
        Job(id: 157532983776, name: "thread-sanitizer", conclusion: "success", steps: 7),
        Job(id: 157532983795, name: "example (iOS 26.5)", conclusion: "success", steps: 12),
        Job(id: 157532983797, name: "test (iOS 18.6)", conclusion: "success", steps: 13),
        Job(id: 157532983808, name: "api", conclusion: "success", steps: 10),
        Job(id: 157532983823, name: "test (iOS 26.5)", conclusion: "cancelled", steps: 0),
        Job(id: 157532983858, name: "lint", conclusion: "cancelled", steps: 0),
        Job(id: 157532983859, name: "snippets", conclusion: "success", steps: 6)
        ])
    }
    static var dmactionJobsAttempt2: String {
        jobsJSON(attempt: 2, jobs: [
        Job(id: 157554412200, name: "consumer", conclusion: "cancelled", steps: 0),
        Job(id: 157554412478, name: "lint", conclusion: "cancelled", steps: 0),
        Job(id: 157554412871, name: "test (iOS 26.5)", conclusion: "cancelled", steps: 0),
        Job(id: 157554414496, name: "snippets", conclusion: "success", steps: 6),
        Job(id: 157554415355, name: "example (iOS 26.5)", conclusion: "success", steps: 12),
        Job(id: 157554415661, name: "thread-sanitizer", conclusion: "success", steps: 7),
        Job(id: 157554416891, name: "docs", conclusion: "success", steps: 6),
        Job(id: 157554477497, name: "watchos (watchOS 26.5)", conclusion: "success", steps: 11),
        Job(id: 157554483146, name: "changes", conclusion: "success", steps: 9),
        Job(id: 157554495693, name: "test (iOS 18.6)", conclusion: "success", steps: 13),
        Job(id: 157554510674, name: "api", conclusion: "success", steps: 10)
        ])
    }
    static var dmactionJobsAttempt3: String {
        jobsJSON(attempt: 3, jobs: [
        Job(id: 157566378902, name: "changes", conclusion: "success", steps: 9),
        Job(id: 157566379395, name: "consumer", conclusion: "success", steps: 7),
        Job(id: 157566379541, name: "lint", conclusion: "success", steps: 12),
        Job(id: 157566380200, name: "test (iOS 26.5)", conclusion: "success", steps: 13),
        Job(id: 157566381429, name: "thread-sanitizer", conclusion: "success", steps: 7),
        Job(id: 157566381442, name: "api", conclusion: "success", steps: 10),
        Job(id: 157566381777, name: "example (iOS 26.5)", conclusion: "success", steps: 12),
        Job(id: 157566381806, name: "snippets", conclusion: "success", steps: 6),
        Job(id: 157566381820, name: "test (iOS 18.6)", conclusion: "success", steps: 13),
        Job(id: 157566381839, name: "watchos (watchOS 26.5)", conclusion: "success", steps: 11),
        Job(id: 157566381900, name: "docs", conclusion: "success", steps: 6)
        ])
    }
    static var devkitJobsFailure: String {
        jobsJSON(attempt: 1, jobs: [
        Job(id: 144906970963, name: "lint", conclusion: "failure", steps: 12),
        Job(id: 144906971370, name: "test (Xcode 26.6)", conclusion: "success", steps: 9),
        Job(id: 144906971478, name: "ci-changes on Linux", conclusion: "success", steps: 6),
        Job(id: 144906971498, name: "test (Swift 6.0 floor)", conclusion: "success", steps: 9)
        ])
    }
    /// Annotations of the three lost jobs of attempt 1, by job id.
    static let lostAnnotationsAttempt1: [String: String] = [
        "157532983768": #"""
        [
         {
          "annotation_level": "failure",
          "message": "The job was not acquired by Runner of type hosted even after multiple attempts"
         },
         {
          "annotation_level": "notice",
          "message": "Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times."
         },
         {
          "annotation_level": "notice",
          "message": "Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times."
         }
        ]
        """#,
        "157532983823": #"""
        [
         {
          "annotation_level": "failure",
          "message": "The job was not acquired by Runner of type hosted even after multiple attempts"
         },
         {
          "annotation_level": "notice",
          "message": "Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times."
         }
        ]
        """#,
        "157532983858": #"""
        [
         {
          "annotation_level": "failure",
          "message": "The job was not acquired by Runner of type hosted even after multiple attempts"
         },
         {
          "annotation_level": "notice",
          "message": "Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times."
         }
        ]
        """#
    ]
    /// Annotations of the three lost jobs of attempt 2, by job id.
    static let lostAnnotationsAttempt2: [String: String] = [
        "157554412200": #"""
        [
         {
          "annotation_level": "failure",
          "message": "The job was not acquired by Runner of type hosted even after multiple attempts"
         },
         {
          "annotation_level": "notice",
          "message": "Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times."
         }
        ]
        """#,
        "157554412478": #"""
        [
         {
          "annotation_level": "failure",
          "message": "The job was not acquired by Runner of type hosted even after multiple attempts"
         },
         {
          "annotation_level": "notice",
          "message": "Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times."
         }
        ]
        """#,
        "157554412871": #"""
        [
         {
          "annotation_level": "failure",
          "message": "The job was not acquired by Runner of type hosted even after multiple attempts"
         },
         {
          "annotation_level": "notice",
          "message": "Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times."
         }
        ]
        """#
    ]
    static let devkitRunFailure = #"""
    {
     "conclusion": "failure",
     "created_at": "2026-12-04T07:57:25Z",
     "event": "pull_request",
     "head_branch": "feat/exit-contract",
     "head_sha": "ec861be774bd24a3a2622e79ecb11b0343c9d6b0",
     "id": 47293393820,
     "name": "CI",
     "path": ".github/workflows/ci.yml",
     "run_attempt": 1,
     "run_number": 48,
     "status": "completed"
    }
    """#
    static let devkitFailureAnnotations = #"""
    [
     {
      "annotation_level": "failure",
      "message": "Process completed with exit code 1."
     },
     {
      "annotation_level": "notice",
      "message": "Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times."
     }
    ]
    """#
    static let devkitFailedJobID = "144906970963"

    /// The jobs document of the API for one attempt: `total_count` and the jobs with the fields that are read.
    private static func jobsJSON(attempt: Int, jobs: [Job]) -> String {
        let entries = jobs.map { job -> String in
            let steps = (0..<job.steps).map { "{\"number\":\($0 + 1)}" }.joined(separator: ",")
            return """
            {"conclusion":"\(job.conclusion)","id":\(job.id),"name":"\(job.name)","run_attempt":\(attempt),\
            "status":"completed","steps":[\(steps)]}
            """
        }
        return "{\"jobs\":[" + entries.joined(separator: ",") + "],\"total_count\":\(jobs.count)}"
    }
}
