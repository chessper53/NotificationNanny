# Continuous integration

PR checks are grouped by what they verify. Each workflow has its own concurrency
group, so a new commit cancels only superseded runs of that workflow.

| Section | Checks | Runner |
| --- | --- | --- |
| Repository Checks | Comment conventions, version consistency, release workflow contract, test group completeness | Ubuntu |
| Build and Packaging | Assemble, sign and verify the downloadable app bundle | macOS 26 Intel |
| Use Case Tests | Compile app and tests, settings and backups, banners and placement, Notification Center and widgets, diagnostics and system, E2E verdict logic, informational coverage | macOS 26 Intel |
| Performance Tests | Optimized pile ordering, leaving pile merge, panel build and layout and removal detection, timing summary and JSON artifact | macOS 26 Intel |
| Screenshot Comparison | Capture 54 Settings configurations twice for each revision, check repeat stability, publish base versus proposed differences | macOS 26 ARM |
| Website Checks | Compile TypeScript, verify committed JavaScript and referenced assets | Ubuntu |

Use case tests verify behavior and model rules. The E2E verdict job tests the
validation logic used by the local live E2E harness; it does not send desktop
notifications on CI. Live Accessibility integration requires permission and a
reachable Notification Center. It is opt in through NN_RUN_AX_TESTS and is not
enabled on hosted runners. Icon lookup unit tests use an injected image provider
so fake app fixtures do not contact the desktop icon service. Use case macOS jobs
have a fifteen minute limit to bound stalled system calls.

Screenshot differences between revisions are advisory. Differences between repeat
captures of one revision fail the stability check. See [VISUAL-TESTING.md](VISUAL-TESTING.md)
for artifact review, capture limitations and local commands.

SwiftPM caches include the architecture to keep Intel and ARM builds separate.
Packaging uses a clean build with a fifteen minute job limit so a cache outage
cannot block the smoke check. The screenshot workflow uses one machine and toolchain
for both revisions.
Website checks run when site files or their workflow change. Other checks run
on PRs to main, and on main pushes where supported by the workflow.

Renaming workflow or job labels may require updating any branch protection rules
that refer to the old check names. No branch protection settings are changed here.

Performance Tests runs six fixed workloads across pile ordering, leaving pile merges,
and Notification Center model processing. Each uses ten warmups followed by nine
samples of fifty operations. Fixtures and correctness assertions are outside timed
regions. Result consumption is included to keep work observable. The report publishes
median, minimum and maximum microseconds per operation, checksum, and environment
metadata. There are no timing thresholds yet; correctness and report generation must
succeed. Ordinary tests skip these benchmarks unless NN_PERFORMANCE_REPORT is set.

Run them locally with full Xcode:

```sh
NN_PERFORMANCE_REPORT="$PWD/build/performance.json" \
  scripts/test.sh -c release --filter 'NotificationNannyTests\.(PerformanceTests)'
```

Timings from unlike machines or toolchains are not comparable baselines. These are
model microbenchmarks, not measurements of desktop notification latency or AX calls.
