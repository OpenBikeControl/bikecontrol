import Cocoa
import FlutterMacOS
import ScreenCaptureKit

/// Looks at another app's window, taps it and draws a frame on top of it.
class ScreenReader: NSObject {
    private let channel: FlutterMethodChannel
    private let queue = DispatchQueue(label: "bikecontrol.screen_reader", qos: .userInteractive)
    private var highlight: NSPanel?
    private var highlightNumber = 0

    init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "bikecontrol/screen_reader", binaryMessenger: messenger)
        super.init()
        channel.setMethodCallHandler { [weak self] call, result in
            self?.handle(call, result: result)
        }
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "isSupported":
            result(true)
        case "hasPermission":
            result(CGPreflightScreenCaptureAccess())
        case "requestPermission":
            // Asks once; after that only the system settings can change it.
            if !CGRequestScreenCaptureAccess(),
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
            result(nil)
        case "capture":
            capture(app: args["app"] as? String ?? "", width: args["width"] as? Int ?? 960, result: result)
        case "tap":
            guard let x = args["x"] as? Double, let y = args["y"] as? Double else {
                result(FlutterError(code: "badArguments", message: nil, details: nil))
                return
            }
            tap(app: args["app"] as? String ?? "", at: CGPoint(x: x, y: y), result: result)
        case "highlight":
            if let x = args["x"] as? Double, let y = args["y"] as? Double,
               let width = args["width"] as? Double, let height = args["height"] as? Double {
                showHighlight(CGRect(x: x, y: y, width: width, height: height))
            } else {
                highlight?.orderOut(nil)
            }
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    // MARK: - Finding the window

    private func runningApp(_ name: String) -> NSRunningApplication? {
        let name = name.lowercased()
        return NSWorkspace.shared.runningApplications.first {
            $0.localizedName?.lowercased().contains(name) == true ||
                $0.executableURL?.deletingPathExtension().lastPathComponent.lowercased().contains(name) == true
        }
    }

    /// The app's biggest window on screen. Frame in screen coordinates from
    /// the top left, as mouse events use them.
    private func window(of app: NSRunningApplication) -> (id: CGWindowID, frame: CGRect)? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
        return list.compactMap { info -> (id: CGWindowID, frame: CGRect)? in
            guard info[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
                  info[kCGWindowLayer as String] as? Int == 0,
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  frame.width > 300, frame.height > 200 else { return nil }
            return (id, frame)
        }.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    // MARK: - Looking

    private func capture(app name: String, width: Int, result: @escaping FlutterResult) {
        guard CGPreflightScreenCaptureAccess() else {
            result(FlutterError(code: "noPermission", message: nil, details: nil))
            return
        }
        guard let app = runningApp(name), let window = window(of: app) else {
            result(FlutterError(code: "appNotVisible", message: nil, details: nil))
            return
        }
        let size = CGSize(width: width, height: Int((CGFloat(width) * window.frame.height / window.frame.width).rounded()))

        func deliver(_ image: CGImage?, _ error: Error?) {
            let pixels = image.flatMap { Self.rgba($0, size: size) }
            DispatchQueue.main.async {
                guard let pixels = pixels else {
                    result(FlutterError(code: "captureFailed", message: error.map { "\($0)" }, details: nil))
                    return
                }
                result([
                    "width": Int(size.width), "height": Int(size.height),
                    "rgba": FlutterStandardTypedData(bytes: pixels),
                    "x": window.frame.minX, "y": window.frame.minY,
                    "windowWidth": window.frame.width, "windowHeight": window.frame.height,
                ])
            }
        }

        if #available(macOS 14.0, *) {
            Task.detached(priority: .userInitiated) {
                var lastError: Error?
                // The system now and then refuses a single picture.
                for attempt in 0..<3 {
                    if attempt > 0 { try? await Task.sleep(nanoseconds: 100_000_000) }
                    do {
                        deliver(try await Self.screenshot(window.id, frame: window.frame, size: size), nil)
                        return
                    } catch {
                        lastError = error
                    }
                }
                deliver(nil, lastError)
            }
        } else {
            queue.async { deliver(Self.windowImage(window.id), nil) }
        }
    }

    @available(macOS 14.0, *)
    private static func screenshot(_ id: CGWindowID, frame: CGRect, size: CGSize) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let center = CGPoint(x: frame.midX, y: frame.midY)
        guard let window = content.windows.first(where: { $0.windowID == id }),
              let display = content.displays.first(where: { $0.frame.contains(center) }) ?? content.displays.first else {
            throw CocoaError(.featureUnsupported)
        }
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = frame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        configuration.width = Int(size.width)
        configuration.height = Int(size.height)
        configuration.showsCursor = false
        return try await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(display: display, including: [window]),
            configuration: configuration
        )
    }

    /// Before macOS 14. Looked up by name: newer SDKs no longer declare it.
    private static func windowImage(_ id: CGWindowID) -> CGImage? {
        typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        let create = unsafeBitCast(symbol, to: CreateImage.self)
        let options = CGWindowListOption.optionIncludingWindow.rawValue
        let image = CGWindowImageOption.boundsIgnoreFraming.rawValue
        return create(.null, options, id, image)?.takeRetainedValue()
    }

    private static func rgba(_ image: CGImage, size: CGSize) -> Data? {
        let width = Int(size.width), height = Int(size.height)
        var data = Data(count: width * height * 4)
        let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                      data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                      bytesPerRow: width * 4, space: space,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                  ) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(origin: .zero, size: size))
            return true
        }
        return drawn ? data : nil
    }

    // MARK: - Tapping

    private func tap(app name: String, at point: CGPoint, result: @escaping FlutterResult) {
        guard let app = runningApp(name) else {
            result(FlutterError(code: "appNotVisible", message: nil, details: nil))
            return
        }
        queue.async { [weak self] in
            guard let self = self else { return }
            guard Self.bringToFront(app), self.covers(point, app: app) else {
                DispatchQueue.main.async {
                    result(FlutterError(code: "appNotVisible", message: nil, details: nil))
                }
                return
            }
            // The app reads the real pointer, so it has to go there and back.
            let before = CGEvent(source: nil)?.location
            func post(_ type: CGEventType) {
                let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
                if type != .mouseMoved { event?.setIntegerValueField(.mouseEventClickState, value: 1) }
                event?.post(tap: .cghidEventTap)
            }
            post(.mouseMoved)
            usleep(20_000)
            post(.leftMouseDown)
            usleep(40_000)
            post(.leftMouseUp)
            // The click only counts when the pointer is still there on the
            // app's next frame, and a single frame can take longer than 100 ms.
            usleep(100_000)
            if let before = before { CGWarpMouseCursorPosition(before) }
            DispatchQueue.main.async { result(nil) }
        }
    }

    /// The first click on an app in the background only brings it forward.
    /// False when it stayed in the background.
    private static func bringToFront(_ app: NSRunningApplication) -> Bool {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        func isFront() -> Bool {
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(element, kAXFrontmostAttribute as CFString, &value)
            return (value as? Bool) ?? app.isActive
        }
        if isFront() { return true }
        AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        DispatchQueue.main.sync { _ = app.activate(options: [.activateIgnoringOtherApps]) }
        for _ in 0..<60 where !isFront() { usleep(5_000) }
        guard isFront() else { return false }
        usleep(60_000)
        return true
    }

    /// Whether a click at [point] reaches [app], not a window on top of it or
    /// whatever is on another desktop.
    private func covers(_ point: CGPoint, app: NSRunningApplication) -> Bool {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return false }
        guard let target = window(of: app)?.frame else { return false }
        // Front to back, dialogs and panels on the layers above included.
        let top = list.first { info in
            guard info[kCGWindowAlpha as String] as? Double != 0,
                  info[kCGWindowNumber as String] as? Int != highlightNumber,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return false }
            // Something over all of the app is a layer that dims or tints the
            // screen and lets clicks through; a dialog is smaller.
            if info[kCGWindowLayer as String] as? Int != 0, frame.contains(target) { return false }
            return frame.contains(point)
        }
        return top?[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier
    }

    // MARK: - Frame

    private func showHighlight(_ rect: CGRect) {
        let panel = highlight ?? {
            let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.contentView = HighlightView()
            highlight = panel
            return panel
        }()
        let outer = rect.insetBy(dx: -HighlightView.margin, dy: -HighlightView.margin)
        let screenHeight = NSScreen.screens.first?.frame.height ?? 0
        panel.setFrame(
            NSRect(x: outer.minX, y: screenHeight - outer.maxY, width: outer.width, height: outer.height),
            display: true
        )
        panel.contentView?.needsDisplay = true
        panel.orderFrontRegardless()
        highlightNumber = panel.windowNumber
    }
}

private class HighlightView: NSView {
    static let margin: CGFloat = 8

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 5), xRadius: 12, yRadius: 12)
        NSColor.white.setStroke()
        path.lineWidth = 9
        path.stroke()
        NSColor(srgbRed: 1.0, green: 0.42, blue: 0.0, alpha: 1).setStroke()
        path.lineWidth = 5
        path.stroke()
    }
}
