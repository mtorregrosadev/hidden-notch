# Interactive overflow compatibility matrix

This work is experimental. The secondary bar is not connected to the app.
The matrix records evidence, not a compatibility guarantee.

| Environment | Build | Capture and activation | Notes |
| --- | --- | --- | --- |
| macOS 26.6, Apple Silicon | Direct baseline built with Xcode 27.3 | Not yet tested | Manual probe in `interactive-overflow-poc/README.md` |
| macOS 27 | Not yet tested | Not yet tested | Individual status-item windows may be unavailable |
| macOS 13 | Not yet tested | Capture experiment unavailable | ScreenCaptureKit screenshot API requires macOS 14 |
| macOS 14 and 15 | Not yet tested | Not yet tested | One-shot capture experiment only |
| App Store sandbox | Not yet tested | Not yet tested | Cross-app Accessibility may be denied |

The direct baseline build used `xcodebuild` with `CODE_SIGNING_ALLOWED=NO`.
The installed app's earlier, uncontrolled idle sample showed 0.0% CPU across
three samples and 54 MB physical footprint. It is not a measurement of this
branch. Opening latency, energy use, WindowServer use, permission prompts,
restoration, and repeated-open memory behavior remain unmeasured.

Upstream PR #358 used individual status-item windows, which were reported absent
on macOS 27. The proposed MenuBarAgent crop has not been validated here for
hidden or off-screen items. Preserve the existing bar when a capture or press
cannot be established; a successful Accessibility action alone does not prove
a menu appeared.

## User-reported probe on macOS 26.6

The user compiled the probe and enumerated a Vorssaint item. The item was visible,
not notch-hidden. Capture returned `windowUnavailable`; `AXPress` returned
success and the user confirmed that its real menu opened. This does not verify
notch-hidden activation, image capture, or macOS 27 behavior.
