# Interactive overflow capture probe

This is an isolated experiment, not the Hidden Bar feature. It has not been run
or validated against any app. It requires macOS 14 or newer. It attempts to
capture a uniquely matching status-layer window; macOS 27 may not expose one.
It does not move items or modify Hidden Bar state. A successful AX action does
not guarantee that the app displayed a menu, and a captured image may be empty
or incorrect. Inspect the result before drawing conclusions.

Build from the repository root on Apple Silicon:

```sh
xcrun swiftc -swift-version 5 -target arm64-apple-macosx14.0 -parse-as-library \
  hidden/Features/NotchOverflow/StatusItemCapture.swift \
  docs/verification/interactive-overflow-poc/Probe.swift \
  -o /tmp/hidden-overflow-probe
```

The probe needs Accessibility permission for listing and pressing, and Screen
Recording permission for capture. It does not request either permission. Grant
them only to the executable or terminal application macOS identifies in System
Settings > Privacy & Security. Depending on macOS and signing, a standalone
command-line executable may not appear in the permission list or be allowed to
capture; report that as a test limitation. Rebuilding can affect authorization.

Identify the process ID of the app to test with Activity Monitor. Some status
items belong to helper processes instead of the visible app. Then run:

```sh
/tmp/hidden-overflow-probe list PID
/tmp/hidden-overflow-probe capture PID INDEX /tmp/hidden-status-item.png
/tmp/hidden-overflow-probe press PID INDEX 'EXACT TITLE' X Y WIDTH HEIGHT
```

Replace PID and INDEX with the numeric process ID and index from the list.
For `press`, also pass the exact non-empty title and the four numeric frame
values shown by `list`. Quote the title as a single shell argument. An item
without a title or a readable frame cannot be pressed with this probe. It checks
the title and frame against a fresh read and fails if they differ; the target
application could still change between that check and the action.
The capture command overwrites the specified file. Re-list immediately before
each operation: items can change order, so an index can become stale. Capture
does not check the title and frame, so inspect its output carefully. Pressing
is a real Accessibility action and may open a menu or trigger the item. The
probe never posts a mouse event and does not test right-click or restoration.
Do not share screenshots containing private information. Record the OS version,
item identity, whether the image is correct, the action result, whether the
real menu appeared, and whether the item was visible, behind the notch, or
parked when tested. A `windowUnavailable` result means the window could not be
identified unambiguously, not that the app has no status item. Its counts show
how many shareable windows belong to the requested PID (`samePID`), how many of
those are at the status layer (`statusLayer`), and how many of those match the
Accessibility frame (`frameMatches`). Zero at each stage narrows the reason;
more than one frame match is ambiguous and also fails. The counts do not list
window names or content and do not prove why macOS excluded a window.
