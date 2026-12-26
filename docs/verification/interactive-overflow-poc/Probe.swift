import AppKit
import ApplicationServices
import ImageIO
import UniformTypeIdentifiers

@main
struct Probe {
    static func main() async {
        do { try await run() }
        catch { fputs("Probe failed: \(error)\n", stderr); exit(1) }
    }

    static func run() async throws {
        let args = CommandLine.arguments
        guard args.count >= 3, let pid = pid_t(args[2]), pid > 0 else { throw Problem.usage }
        guard AXIsProcessTrusted() else { throw Problem.accessibility }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        guard let bar = value(app, "AXExtrasMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID(),
              let items = value(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] else {
            throw Problem.noItems
        }
        if args[1] == "list", args.count == 3 {
            for (index, item) in items.enumerated() {
                let title = value(item, kAXTitleAttribute) as? String ?? ""
                if let rect = frame(item) {
                    print("\(index): title=\(title.debugDescription) x=\(rect.minX) y=\(rect.minY) width=\(rect.width) height=\(rect.height)")
                } else {
                    print("\(index): title=\(title.debugDescription) frame unavailable")
                }
            }
            return
        }
        guard args.count >= 4, let index = Int(args[3]), items.indices.contains(index) else { throw Problem.usage }
        let item = items[index]
        switch args[1] {
        case "press" where args.count == 9:
            guard !args[4].isEmpty,
                  let x = Double(args[5]), let y = Double(args[6]),
                  let width = Double(args[7]), let height = Double(args[8]),
                  let currentTitle = value(item, kAXTitleAttribute) as? String,
                  currentTitle == args[4],
                  let currentFrame = frame(item),
                  currentFrame == CGRect(x: x, y: y, width: width, height: height) else {
                throw Problem.identityMismatch
            }
            let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
            guard result == .success else { throw Problem.action(result.rawValue) }
            print("AXPress returned success. Confirm that the target menu actually opened.")
        case "capture" where args.count == 5:
            guard #available(macOS 14.0, *), let rect = frame(item) else { throw Problem.noFrame }
            let image = try await StatusItemCapture.image(pid: pid, frame: rect, scale: 2)
            let url = URL(fileURLWithPath: args[4])
            guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                throw Problem.write
            }
            CGImageDestinationAddImage(dest, image, nil)
            guard CGImageDestinationFinalize(dest) else { throw Problem.write }
            print("Saved capture to \(url.path). Inspect it for the correct item; capture success does not prove image validity.")
        default: throw Problem.usage
        }
    }

    static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success ? result : nil
    }

    static func frame(_ item: AXUIElement) -> CGRect? {
        guard let p = value(item, kAXPositionAttribute), let s = value(item, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }

    enum Problem: Error {
        case usage, accessibility, noItems, noFrame, write, identityMismatch
        case action(Int32)
    }
}
