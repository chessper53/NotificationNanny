# Continuous integration

PR checks are grouped by what they verify. Each workflow has its own concurrency
group, so a new commit cancels only superseded runs of that workflow.

| Section | Checks | Runner |
| --- | --- | --- |
| Repository Checks | Comment conventions, version consistency, release workflow contract, test group completeness | Ubuntu |
| Build and Packaging | Assemble, sign and verify the downloadable app bundle | macOS 26 Intel |
| Use Case Tests | Compile app and tests, settings and backups, banners and placement, Notification Center and widgets, diagnostics and system, E2E verdict logic, informational coverage | macOS 26 Intel |
| Screenshot Comparison | Capture 54 Settings configurations twice for each revision, check repeat stability, publish base versus proposed differences | macOS 26 ARM |
| Website Checks | Compile TypeScript, verify committed JavaScript and referenced assets | Ubuntu |

Use case tests verify behavior and model rules. The E2E verdict job tests the
validation logic used by the local live E2E harness; it does not send desktop
notifications on CI. Live Accessibility integration requires permission and a
reachable Notification Center and may be skipped on hosted runners.

Screenshot differences between revisions are advisory. Differences between repeat
captures of one revision fail the stability check. See [VISUAL-TESTING.md](VISUAL-TESTING.md)
for artifact review, capture limitations and local commands.

SwiftPM caches include the architecture to keep Intel and ARM builds separate.
The screenshot workflow uses one machine and toolchain for both revisions.
Website checks run when site files or their workflow change. Other checks run
on PRs to main, and on main pushes where supported by the workflow.

Renaming workflow or job labels may require updating any branch protection rules
that refer to the old check names. No branch protection settings are changed here.

There is no dedicated Performance Tests suite yet. Unit test durations and coverage
are not performance benchmarks; a future suite should measure representative
notification processing workloads in optimized builds and retain timing artifacts.
