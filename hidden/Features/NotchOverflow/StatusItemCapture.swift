// A one-shot, public-API capture experiment. Not wired into the app yet.
// Copyright © 2026 Console Labs. All rights reserved.

import AppKit
import CoreGraphics
import ScreenCaptureKit

/// A status item's AX frame is in global, top-left display coordinates.
/// Capture only an unambiguous per-item window owned by the same process.
/// Some macOS versions do not expose such windows, especially for hidden
/// items. In that case callers must not substitute a different window.
@available(macOS 14.0, *)
enum StatusItemCapture {
    enum Failure: Error {
        case permissionRequired
        case invalidFrame
        case windowUnavailable(samePID: Int, statusLayer: Int, frameMatches: Int)
        case captureFailed
    }

    static func image(pid: pid_t, frame: CGRect, scale: CGFloat) async throws -> CGImage {
        guard CGPreflightScreenCaptureAccess() else { throw Failure.permissionRequired }
        guard frame.width > 0, frame.width <= 1024, frame.height > 0, frame.height <= 128, frame.width.isFinite,
              frame.height.isFinite, frame.origin.x.isFinite, frame.origin.y.isFinite,
              scale.isFinite, scale > 0, scale <= 4 else { throw Failure.invalidFrame }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        } catch {
            throw Failure.captureFailed
        }
        let statusLayer = Int(CGWindowLevelForKey(.statusWindow))
        let owned = content.windows.filter { $0.owningApplication?.processID == pid }
        let statusWindows = owned.filter { $0.windowLayer == statusLayer }
        let matches = statusWindows.filter { close($0.frame, frame) }
        guard matches.count == 1, let window = matches.first else {
            throw Failure.windowUnavailable(samePID: owned.count, statusLayer: statusWindows.count, frameMatches: matches.count)
        }

        let config = SCStreamConfiguration()
        config.width = max(1, Int((frame.width * scale).rounded(.up)))
        config.height = max(1, Int((frame.height * scale).rounded(.up)))
        config.scalesToFit = true
        config.showsCursor = false
        let filter = SCContentFilter(desktopIndependentWindow: window)
        do {
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            throw Failure.captureFailed
        }
    }

    private static func close(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 1 && abs(a.minY - b.minY) <= 1 &&
        abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1
    }
}
