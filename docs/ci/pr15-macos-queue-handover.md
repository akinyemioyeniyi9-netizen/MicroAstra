# Handover to ChatGPT: PR 15 macOS job stuck in "queued"

Repository: `akinyemioyeniyi9-netizen/MicroAstra` · PR #15 (`bundle-14/physical-scientific-validation`, draft, **not merged**) · Date: 1 December 2026

## 1. Outcome

CI on PR 15 is green. The fix is commit `b8a0c4c80e0353d62a68436ebb3d0a95397e499f`, which moves the `ios-app` job from `runs-on: macos-26` to `runs-on: macos-15-intel`. Nothing else in the workflow changed.

| Evidence | Link |
|---|---|
| Failing run (before), head `83868d7` | https://github.com/akinyemioyeniyi9-netizen/MicroAstra/actions/runs/46682538942 |
| Green run (after), head `b8a0c4c` | https://github.com/akinyemioyeniyi9-netizen/MicroAstra/actions/runs/46686939179 |
| ios-app job (after) | https://github.com/akinyemioyeniyi9-netizen/MicroAstra/actions/runs/46686939179/job/142783382357 |

Results for run 46686939179. All four jobs passed, and every step ran with none skipped:

| Job | Runner label | Result | Duration |
|---|---|---|---|
| ios-app | macos-15-intel | success | 16:05:27 to 16:08:07 UTC. A runner was assigned within about 5 s of the push. |
| android-build | ubuntu-latest | success | about 2 min 46 s |
| portable-core | ubuntu-latest | success | CTest "100% tests passed out of 5", B14 unittest "Ran 5 tests … OK" |
| design-check | ubuntu-latest | success | |

Extracts from the ios-app log:

```
Image: macos-15   Version: 20260824.0482.1
Executed 37 tests, with 0 failures (0 unexpected)      # swift test
Target Platform: x86_64-apple-macos14.0
/Applications/Xcode_16.4.app/.../xcodebuild -project ios/MicroAstra.xcodeproj -scheme MicroAstra
    -configuration Debug -destination "generic/platform=iOS Simulator" ... CODE_SIGNING_ALLOWED=NO build
** BUILD SUCCEEDED **                                  # iPhoneSimulator18.5 SDK, arm64 + x86_64 slices
```

## 2. What caused the problem

GitHub's hosted **arm64 macOS pool** did not have capacity. GitHub was not assigning a runner to any job that targeted it. Both `macos-15` and `macos-26` are arm64 labels and draw from that same pool.

GitHub reports this directly in the check-run annotations of every stuck job:

```
failure: The job was not acquired by Runner of type hosted even after multiple attempts
notice:  Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times.
```

Each affected job stayed `queued` with no `runner_name` for about 15 minutes. GitHub then cancelled it, and the cancellation failed the run.

| Run | Head | Label | Result of macOS job(s) |
|---|---|---|---|
| 46578276214 (04:47 UTC, last good) | bf5bc58 | macos-15 | success. The runner was assigned in about 45 s. |
| 46677185137 (main push, 15:16) | 2f15921 | macos-15 | not acquired, cancelled at about 15 min |
| 46677825558 (PR 15, 15:20) | 50329ec | macos-15 | not acquired, cancelled at about 15 min |
| 46679871356 (PR 15, 15:30) | ab902ae | macos-26 | not acquired, then the run was cancelled manually |
| 46682538942 (PR 15, 15:43) | 83868d7 | macos-26 | not acquired, cancelled at about 15 min |
| **46686939179 (PR 15, 16:05)** | **b8a0c4c** | **macos-15-intel** | **success** |

The workflow had already worked on `main` that morning, and the 15:16 push to `main` failed in the same way with no workflow change. That rules out the repository code and the workflow logic. It is an infrastructure capacity problem on GitHub's side, limited to one runner pool.

## 3. Why the previous attempts did not work

1. **`ab902ae`: relabel `macos-15` to `macos-26`.** Both labels belong to the same constrained arm64 pool. The new label changed the image but not the pool.
2. **`83868d7`: merge `swift-bridge` into `ios-app`, add a `concurrency` group, raise `timeout-minutes` to 30.**
   - `timeout-minutes` only starts counting once a runner has picked up the job. It has no effect on a job that is never acquired. Run 46682538942 shows this: its 30-minute budget did not stop GitHub from cancelling it at 15 minutes.
   - Running fewer macOS jobs reduces demand, but it does not create capacity.
   - `concurrency` only cancels superseded runs. That is useful housekeeping, but it is unrelated to runner acquisition.
3. **Common gap:** none of these attempts read the annotations GitHub had attached to the cancelled jobs, which stated the cause. Each change was based on a hypothesis that could not be tested, and none was based on the evidence GitHub had already provided.

## 4. How the cause was identified

I ruled out each hypothesis with a read-only API call before changing anything:

```bash
R=repos/akinyemioyeniyi9-netizen/MicroAstra
gh api $R --jq '{private,visibility}'                 # public => standard macOS minutes are free; not a billing/minutes cap
gh api $R/branches/main/protection                    # 404 not protected; no required check names to reconcile
gh api $R/rulesets                                    # []
gh api "$R/actions/runs/46682538942/jobs" \
  --jq '.jobs[]|{name,labels,status,conclusion,runner_name,started_at,completed_at}'
                                                      # ios-app: labels [macos-26], runner_name "" => never acquired
gh api "$R/actions/runs?per_page=40"                  # timeline: green on macos-15 at 04:47, broken from 15:16 incl. main
gh api $R/check-runs/<job_id>/annotations --jq '.[].message'   # <-- the decisive step
```

The following were ruled out:

- **Self-hosted labels:** none are in use.
- **Larger-runner labels:** none are in use. `-xlarge` and `-large` labels are billed even on public repositories.
- **Retired images:** `macos-15` and `macos-26` are both current labels.
- **Environment approval gates:** there is no `environment:` key.
- **Private-repo minute limits:** the repository is public.
- **Concurrency deadlock:** the group was created only in the last commit, and runs before that failed in the same way.

## 5. The change

I picked the smallest change that keeps every gate:

- `macos-15-intel` is a **standard** GitHub-hosted runner, not a larger runner. It is free for public repositories, so the £0 constraint holds.
- It runs the **same macOS 15 image family and the same Xcode 16.4 toolchain** as the last green `macos-15` runs. This keeps the toolchain fixed and changes only the CPU pool.
- The `swift test`, icon generation and unsigned simulator `xcodebuild` steps are unchanged. The step conditions, the failure semantics and the pinned checkout SHA are also unchanged. The simulator build still compiles both the arm64 and x86_64 slices.
- The native Android (Gradle/NDK) and iOS (Xcode project) architecture is untouched.

```diff
   ios-app:
-    runs-on: macos-26
+    # (comment explaining the arm64 capacity rejection and the choice)
+    runs-on: macos-15-intel
     timeout-minutes: 30
```

The same commit added a "CI runner pool correction" section to `docs/architecture/bundle-14-physical-scientific-validation.md` and corrected that file's earlier `macos-26` reference.

Steps to reproduce:

```bash
git fetch origin bundle-14/physical-scientific-validation
git show b8a0c4c -- .github/workflows/foundation.yml
gh api repos/akinyemioyeniyi9-netizen/MicroAstra/commits/b8a0c4c80e0353d62a68436ebb3d0a95397e499f/check-runs \
  --jq '.check_runs[]|[.name,.conclusion]|@tsv'
```

## 6. What was not changed (audit)

- PR 15 is still open and draft. It was not merged.
- No check was removed, skipped, marked `continue-on-error` or weakened. No test or validation script was edited.
- The physical-device and scientific validation gates in Bundle 14 are unchanged. Every physical result remains `NOT_TESTED`, and no simulator or host result is presented as a device result.
- No paid runner, larger runner or self-hosted runner was added.

## 7. Lessons

1. **Read GitHub's own diagnostics before forming a theory.** For a job that is queued or "not acquired", start with `check-runs/{job_id}/annotations`, then the job's `labels`, `runner_name` and `started_at`. GitHub often states the cause there.
2. **Compare against the last good run.** The question to answer is what changed between 04:47 and 15:16. The workflow on `main` had not changed, which pointed outside the repository.
3. **Understand what each knob controls.** `timeout-minutes` controls execution time, not queue time. `concurrency` controls supersession, not capacity. A label selects a runner *pool*, and different version labels can share one pool.
4. **Make one change you can test, then verify it with real run links and logs.** A green badge is not enough evidence. Check that every step actually ran, and read the test counts and the `BUILD SUCCEEDED` line.

## 8. Preventing and resolving this in future projects

- **Triage checklist for a stuck hosted job:**
  1. Check the annotations.
  2. Check the label: is it standard, larger or self-hosted?
  3. Check the repository's visibility and billing.
  4. Check for environment protection and concurrency groups.
  5. Compare with the last good run.
  6. Check githubstatus.com for Actions incidents.
- **Pool fallback:** when one macOS architecture pool is constrained, move to the other standard pool (`macos-15-intel` ⇄ `macos-15`/`macos-26`). Keep the OS and Xcode major version the same, so the only variable is the CPU pool. Never move to `-large`/`-xlarge` under a £0 constraint.
- **Plan for retirement:** GitHub has announced that the Intel macOS images will be retired. Move `ios-app` back to an arm64 label once the arm64 capacity notice disappears from new jobs' annotations, and well before the Intel retirement date. When you do, check the first run's annotations as well as its result.
- **Quick regression check:**
  `gh api "$R/actions/runs/<id>/jobs" --jq '.jobs[]|select(.runner_name=="")|.id' | xargs -I{} gh api $R/check-runs/{}/annotations --jq '.[].message'`
