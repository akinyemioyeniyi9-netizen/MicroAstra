# Handover to ChatGPT: PR 15 macOS job stuck in "queued"

**Repository:** `akinyemioyeniyi9-netizen/MicroAstra`
**Pull request:** #15, branch `bundle-14/physical-scientific-validation`. It is a draft and has **not** been merged.
**Date:** 1 December 2026 (UTC)

## Summary

CI on PR 15 is now green. GitHub had no capacity on its hosted arm64 (Apple Silicon) macOS runners, so it never gave the `ios-app` job a machine. Commit `b8a0c4c80e0353d62a68436ebb3d0a95397e499f` moves that one job to `runs-on: macos-15-intel`. That is a standard runner, free for public repositories, with the same macOS 15 and Xcode 16.4 toolchain as the last green runs. Every validation command is unchanged, and two consecutive full CI runs passed after the change.

| | Run | Head | Result |
|---|---|---|---|
| Before | https://github.com/akinyemioyeniyi9-netizen/MicroAstra/actions/runs/46682538942 | `83868d7` | failure. `ios-app` was never acquired and was cancelled. |
| After (fix) | https://github.com/akinyemioyeniyi9-netizen/MicroAstra/actions/runs/46686939179 | `b8a0c4c` | success, 4 of 4 jobs |
| After (this report) | https://github.com/akinyemioyeniyi9-netizen/MicroAstra/actions/runs/46687751625 | `f79ba14` | success, 4 of 4 jobs |

## 1. What caused the problem

GitHub's hosted **arm64 macOS runner pool was out of capacity**. GitHub was not assigning a runner to any job that targeted it. The labels `macos-15` and `macos-26` both map to that same arm64 pool.

GitHub records this directly as check-run annotations on every stuck job:

```
failure: The job was not acquired by Runner of type hosted even after multiple attempts
notice:  Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times.
```

Each affected job stayed `queued` with an empty `runner_name` for about 15 minutes. GitHub then cancelled it, and the cancelled job failed the whole run.

| Run | Head | Label | macOS job outcome |
|---|---|---|---|
| 46578276214 (04:47 UTC, last good) | `bf5bc58` | macos-15 | success. The runner was assigned in about 45 s. |
| 46677185137 (push to `main`, 15:16) | `2f15921` | macos-15 | not acquired, cancelled at about 15 min |
| 46677825558 (PR 15, 15:20) | `50329ec` | macos-15 | not acquired, cancelled at about 15 min |
| 46679871356 (PR 15, 15:30) | `ab902ae` | macos-26 | not acquired, then the run was cancelled manually |
| 46682538942 (PR 15, 15:43) | `83868d7` | macos-26 | not acquired, cancelled at about 15 min |
| **46686939179 (PR 15, 16:05)** | **`b8a0c4c`** | **macos-15-intel** | **success. The runner was assigned in about 5 s.** |

The 15:16 push to `main` failed in the same way, and the workflow on `main` had not changed since it last passed. That rules out the repository code and the workflow logic. The fault was capacity on GitHub's side, limited to one runner pool.

## 2. Why previous attempts were unsuccessful

1. **`ab902ae` relabelled `macos-15` to `macos-26`.** Both labels draw from the same constrained arm64 pool. The new label selected a different image but the same machines.
2. **`83868d7` merged `swift-bridge` into `ios-app`, added a `concurrency` group and raised `timeout-minutes` to 30.**
   - `timeout-minutes` only starts counting once a runner has picked up the job, so it cannot help a job that is never picked up. Run 46682538942 had the 30-minute budget and was still cancelled at 15 minutes.
   - Running fewer macOS jobs reduces demand. It does not create capacity.
   - `concurrency` only cancels superseded runs. That is useful housekeeping, but it has nothing to do with whether a runner is assigned.
3. **The shared gap:** none of these attempts read the annotations GitHub had attached to the cancelled jobs, and those annotations stated the cause. Each change tested a guess instead of following the evidence GitHub had already provided.

## 3. How I independently identified the solution

I tested each hypothesis with a read-only API call before editing anything:

```bash
R=repos/akinyemioyeniyi9-netizen/MicroAstra

gh api $R --jq '{private,visibility}'
#   public => standard macOS minutes are free; rules out private-repo minute caps and billing

gh api $R/branches/main/protection        # 404: not protected => no required check names to reconcile
gh api $R/rulesets                        # []

gh api "$R/actions/runs/46682538942/jobs" \
  --jq '.jobs[]|{name,labels,status,conclusion,runner_name,started_at,completed_at}'
#   ios-app: labels [macos-26], runner_name "" => never acquired by any runner

gh api "$R/actions/runs?per_page=40" \
  --jq '.workflow_runs[]|[.id,.event,.head_branch,.head_sha[0:7],.conclusion,.created_at]|@tsv'
#   timeline: green on macos-15 at 04:47; every run from 15:16 broken, including main

gh api $R/check-runs/<job_id>/annotations --jq '.[].message'
#   the decisive step: GitHub's own "not acquired" + "arm64 capacity" messages
```

| Hypothesis | Evidence | Verdict |
|---|---|---|
| Label doesn't exist or is retired (for example macos-12 or macos-13) | `macos-15` had worked that morning, and `macos-26` is a current label | ruled out |
| Larger runner (`-large`, `-xlarge`), billed even on public repositories | no such label in the workflow | ruled out |
| Self-hosted label | none in use | ruled out |
| Private-repository macOS minute limit or billing | repository is public | ruled out |
| Environment approval gate | no `environment:` key in the workflow | ruled out |
| Concurrency deadlock | the group was only added in the latest commit, and earlier runs failed the same way | ruled out |
| **arm64 pool capacity** | **GitHub annotations on every stuck job, plus `main` failing with no change** | **confirmed** |

The fix followed from the cause. Stay on a **standard, free, GitHub-hosted** runner but use the **other macOS pool (x86_64)**. Keep the OS major version and the Xcode version the same, so the CPU pool is the only thing that changes.

## 4. Exactly how I implemented it

There is one functional change in `.github/workflows/foundation.yml` (commit `b8a0c4c`):

```diff
   ios-app:
-    runs-on: macos-26
+    # Standard (free for public repositories) GitHub-hosted Intel macOS 15 image.
+    # On 1 December 2026 every job targeting the arm64 macOS pool (macos-15 and
+    # macos-26) was rejected by GitHub with "The job was not acquired by Runner
+    # of type hosted even after multiple attempts" plus the notice "Due to
+    # capacity constraints, jobs targeting macOS arm64 runners may experience
+    # longer queue times". macos-15-intel draws from the separate x86_64 pool and
+    # carries the same macOS 15 / Xcode toolchain as the last green macos-15 runs.
+    runs-on: macos-15-intel
     timeout-minutes: 30
```

The rest of the job is unchanged:
- the pinned `actions/checkout@11bd719…` step
- `swift test`
- `python3 design/generate_icons.py`
- the unsigned iOS simulator build: `xcodebuild -project ios/MicroAstra.xcodeproj -scheme MicroAstra -configuration Debug -destination 'generic/platform=iOS Simulator' … CODE_SIGNING_ALLOWED=NO build`
- the step conditions and the read-only `permissions`

The same commit added a "CI runner pool correction" section to `docs/architecture/bundle-14-physical-scientific-validation.md`, so the bundle record states which runner is used and why.

Commits on the PR branch:

| SHA | Purpose |
|---|---|
| `b8a0c4c80e0353d62a68436ebb3d0a95397e499f` | Fix: run `ios-app` on `macos-15-intel`, with a documentation note |
| `f79ba1410781f0776288c6e3945f529b812590bb` | This handover report (`docs/ci/pr15-macos-queue-handover.md`) |

To reproduce:

```bash
git fetch origin bundle-14/physical-scientific-validation
git show b8a0c4c -- .github/workflows/foundation.yml
```

## 5. Evidence that the solution works

Run **46686939179** (head `b8a0c4c`): https://github.com/akinyemioyeniyi9-netizen/MicroAstra/actions/runs/46686939179

| Job | Runner | Result | Notes |
|---|---|---|---|
| ios-app | macos-15-intel | success | 16:05:27 to 16:08:07 UTC. Runner assigned at once. All 5 steps ran and none were skipped. |
| android-build | ubuntu-latest | success | Gradle 9.6.1 (SHA-256 verified): assembleDebug, testDebugUnitTest and dependency graph |
| portable-core | ubuntu-latest | success | CTest "100% tests passed out of 5". All benchmarks and conformance ran. B14 unittest "Ran 5 tests … OK". |
| design-check | ubuntu-latest | success | |

Extracts from the ios-app log (job 142783382357):

```
Image: macos-15   Version: 20260824.0482.1
Executed 37 tests, with 0 failures (0 unexpected)          # swift test
Target Platform: x86_64-apple-macos14.0
/Applications/Xcode_16.4.app/.../xcodebuild -project ios/MicroAstra.xcodeproj -scheme MicroAstra ...
    (iPhoneSimulator18.5 SDK; arm64 and x86_64 slices compiled)
** BUILD SUCCEEDED **
```

Run **46687751625** (head `f79ba14`) repeated the result, with all 4 jobs passing and `ios-app` on `macos-15-intel` from 16:09:31 to 16:13:02: https://github.com/akinyemioyeniyi9-netizen/MicroAstra/actions/runs/46687751625

To verify independently:

```bash
R=repos/akinyemioyeniyi9-netizen/MicroAstra
gh api $R/commits/b8a0c4c80e0353d62a68436ebb3d0a95397e499f/check-runs --jq '.check_runs[]|[.name,.conclusion]|@tsv'
gh api "$R/actions/runs/46686939179/jobs" --jq '.jobs[]|.name as $n|.steps[]|[$n,.name,.conclusion]|@tsv'
gh api $R/actions/jobs/142783382357/logs | grep -E "Executed 37 tests|BUILD SUCCEEDED|Image:"
```

Constraints audit:
- PR 15 is still open and draft, and it was not merged.
- No check was removed, skipped, marked `continue-on-error` or weakened. No test or validation script was edited.
- The physical-device and scientific gates in Bundle 14 are unchanged. Every physical result remains `NOT_TESTED`, and no simulator or host result is presented as a device result.
- No paid, larger or self-hosted runner was added, so the cost is still £0.
- The native Android (Gradle/NDK) and iOS (Xcode project) architecture and the product scope are untouched.

## 6. Lessons ChatGPT should learn from this approach

1. **Read the platform's own diagnostics before forming a theory.** For a job that is queued or "not acquired", start with `check-runs/{job_id}/annotations`, then the job's `labels`, `runner_name` and `started_at`. GitHub often states the cause there.
2. **Compare against the last good run.** Ask what changed between the last success and the first failure. Here the workflow on `main` had not changed, which pointed outside the repository.
3. **Know what each setting controls.** `timeout-minutes` limits execution time, not queue time. `concurrency` handles supersession, not capacity. A label selects a runner *pool*, and different version labels can share one pool.
4. **Change one variable, and only when the evidence calls for it.** Keep the OS and toolchain fixed and change only the pool, so a green result means something.
5. **Verify real results, not just a badge.** Check that every step ran and was not skipped. Read the test counts and the `BUILD SUCCEEDED` line, and cite the run and job URLs.

## 7. How ChatGPT should prevent and resolve similar issues in future projects

**Triage checklist for a stuck hosted job:**
1. Annotations: `gh api $R/check-runs/<job_id>/annotations`.
2. Label type: is it standard, larger (billed) or self-hosted? Is the image current or retired?
3. Repository visibility and billing: macOS minutes are free on public repositories and billed on private ones.
4. `environment:` protection rules and `concurrency` groups.
5. Diff against the last green run, including runs on the default branch.
6. Check https://www.githubstatus.com for Actions incidents.

**Fallback pattern for a constrained pool:** switch between the standard arm64 and Intel macOS labels (`macos-15` / `macos-26` ⇄ `macos-15-intel`). Keep the OS and Xcode major versions the same. Never move to `-large` or `-xlarge` under a £0 constraint.

**Plan to move back:** GitHub has announced that the Intel macOS images will be retired. Move `ios-app` back to an arm64 label once new jobs stop showing the arm64 capacity notice, and well before the Intel retirement date. On that first run, check the annotations as well as the result.

**Quick detection command:** this lists GitHub's reason for every job in a run that never got a runner.

```bash
gh api "$R/actions/runs/<run_id>/jobs" --jq '.jobs[]|select(.runner_name=="")|.id' \
  | xargs -I{} gh api $R/check-runs/{}/annotations --jq '.[].message'
```
