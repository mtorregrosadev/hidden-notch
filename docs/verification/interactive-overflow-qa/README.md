# Local overflow QA workflow

This workflow never starts Hidden Bar, controls the desktop, captures screen
content, asks for permissions, or changes settings. The implementation and QA
agents work independently: QA reports the tested commit, dirty state, commands,
results, uncertainty and reproduction to the implementation agent, which fixes
the issue. QA then reruns the same check and records the result against the new
commit. Do not equate an Accessibility action accepted by the OS with an actual
menu opening.

This is a partial workflow. It automates compilation, non-hosted unit tests and
read-only process sampling. Geometry enumeration, capture experiments, visual
analysis and interactive app checks are not automated here and remain manual
or require the scoped approval below.

## Automated checks allowed now

Run from the checkout. The command prints a private temporary results directory;
logs can contain local paths, so review and redact them before sharing or adding
them to the repository. The test mode runs only `HiddenBarTests`, never the
app-hosted `HiddenTests`. Build uses a separate derived-data directory.

```sh
bash docs/verification/interactive-overflow-qa/run-safe.sh build
bash docs/verification/interactive-overflow-qa/run-safe.sh unit
bash docs/verification/interactive-overflow-qa/run-safe.sh probe-build
bash docs/verification/interactive-overflow-qa/run-safe.sh metrics PID
```

For `metrics`, provide the PID of an already running process chosen by the user.
It takes three short CPU, resident memory and physical footprint snapshots of
that process and WindowServer without launching or stopping either. `ps` CPU is
an instantaneous estimate, RSS differs from physical footprint, WindowServer
includes activity from all apps, and a short run does not establish a leak or
battery impact. Each sample marks individual measurements as available or
unavailable; exit zero does not mean every metric was available. For example,
macOS can deny WindowServer physical footprint without elevated privileges.
Do not use elevated privileges to fill the gap. Compare builds under matched conditions with a longer series;
note process restarts and system activity. Do not run `scripts/app-memory` on
this live Mac, because it starts an additional app.
The sampler compares the executable path and reported start time on every
sample to catch most PID reuse; it is not an atomic process identity check.

The existing [manual probe](../interactive-overflow-poc/README.md) compiles and
lists a selected app's status items, reports frames, captures a matching window
and can send a press. It is not run by this safe workflow. The user can execute
it manually after reviewing the commands and deciding whether to grant the
necessary permissions. Its output and any image remain local. The user reported
on macOS 26.6 that a visible Vorssaint item returned `windowUnavailable` for
capture; its Accessibility press returned success and the real menu opened.
This does not prove notch-hidden capture or activation.

The `probe-build` mode only compiles and never runs the probe. Its underlying
command is:

```sh
xcrun swiftc -swift-version 5 -target arm64-apple-macosx14.0 -parse-as-library \
  hidden/Features/NotchOverflow/StatusItemCapture.swift \
  docs/verification/interactive-overflow-poc/Probe.swift \
  -o "$RESULTS_DIR/hidden-overflow-probe"
```

The runner supplies its own temporary directory in place of `RESULTS_DIR`.
It records the compiler output and exit status there. A successful compile
does not validate enumeration, capture, or activation.

On macOS 26.6 with Xcode 27.3, the safe runner's `build` and `probe-build`
commands each exited 0 on a dirty feature checkout. The build log ended in
`BUILD SUCCEEDED`; the probe compiler produced no output. These are build
observations only, not runtime proof.

For each candidate capture method, record the API and OS, exact target identity,
visibility, expected icon, image result and failure mode. Use only a specific
item window or a proven bounded item crop. Do not capture the desktop or other
windows as a fallback. Screen images can reveal private information: do not
retain, transmit or send an image to a vision agent without separate explicit
user authorization and inspection. Without an image or permission, mark visual
results unverified. A permitted vision review is supporting evidence, not proof
that the real target menu opened.

## Interactive testing boundary

`AGENTS.md` under **Never** says never launch `Hidden Bar.app` or run app-hosted
`HiddenTests` on a live host; `docs/team/host-tests.md` additionally confines UI
checks to a Lume VM or CI. The user has ruled out local VMs. The app-hosted suite
and automated desktop interaction are therefore not authorized by this workflow.
Do not set `CI=true` or `HIDDEN_ALLOW_APP_HOST_TESTS=1`, hand-run app-hosted
`xcodebuild test`, or use a renamed executable to get around the rule. GitHub CI
can run the existing tests if a future push is authorized; it does not establish
macOS 27 runtime compatibility by itself.

Before any assistant-controlled live desktop interaction, request approval of an
explicit exception to the UI-check prohibition. Proposed scope: one supervised
session on this Mac, with the user starting and stopping the chosen build and
providing any permissions; test only the app's overflow panel and an explicitly
identified, user-approved status item. Do not launch or terminate apps, move
items, change system settings, or capture unrelated screen content. Stop on
unexpected UI or lost identity. Do not run app-hosted tests, set bypass flags,
change repository rules, install software, or persist an exception. Approval
must specify whether the assistant may activate the chosen status item and
whether a tightly bounded image may be inspected. This proposal is not approval.

## Reproducible report

Record commit and whether the tree was dirty, OS and hardware, build scheme,
commands and exit codes, test counts, process identities and sampling interval.
For each target, record expected and observed behavior, visibility state, chosen
permissions, whether a human or automation observed it, and any artifacts that
were retained with consent. Record `not tested` for macOS versions and scenarios
without runtime evidence. Keep screenshots and detailed local logs out of git
unless reviewed for privacy and explicitly approved. Add the required proof and
negative control before a behavior-changing PR.
