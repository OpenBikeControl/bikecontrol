import Cocoa
import FlutterMacOS

/// Switches between the trainer app and the app used before it.
class AppSwitcher {
    /// Most recently used first, without this app.
    private var recent: [NSRunningApplication] = []
    private var observer: NSObjectProtocol?

    init() {
        if let front = NSWorkspace.shared.frontmostApplication { note(front) }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                self?.note(app)
            }
        }
    }

    deinit {
        if let observer = observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    private func note(_ app: NSRunningApplication) {
        guard app != .current, app.activationPolicy == .regular else { return }
        recent.removeAll { $0 == app || $0.isTerminated }
        recent.insert(app, at: 0)
        if recent.count > 10 { recent.removeLast() }
    }

    func front(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let front = NSWorkspace.shared.frontmostApplication
        if front == .current {
            result("self")
        } else if let front = front, Self.matches(front, names(call)) {
            result("target")
        } else {
            result("other")
        }
    }

    func toggle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let names = self.names(call)
        guard let trainer = NSWorkspace.shared.runningApplications.first(where: {
            $0.activationPolicy == .regular && Self.matches($0, names)
        }) else {
            result(FlutterError(code: "notRunning", message: nil, details: nil))
            return
        }
        let toOther = NSWorkspace.shared.frontmostApplication == trainer
        guard let target = toOther ? other(than: trainer) : trainer else {
            result(FlutterError(code: "noOtherApp", message: nil, details: nil))
            return
        }
        activate(target) { done in
            result(done
                ? ["name": target.localizedName ?? "", "isTarget": !toOther] as [String: Any]
                : FlutterError(code: "refused", message: nil, details: nil))
        }
    }

    private func names(_ call: FlutterMethodCall) -> [String] {
        ((call.arguments as? [String: Any])?["apps"] as? [String] ?? []).map { $0.lowercased() }
    }

    private static func matches(_ app: NSRunningApplication, _ names: [String]) -> Bool {
        let name = app.localizedName?.lowercased() ?? ""
        let file = app.executableURL?.deletingPathExtension().lastPathComponent.lowercased() ?? ""
        return names.contains { !$0.isEmpty && (name.contains($0) || file.contains($0)) }
    }

    /// The one used last or, when nothing was noted yet, the next one below.
    private func other(than trainer: NSRunningApplication) -> NSRunningApplication? {
        if let app = recent.first(where: { $0 != trainer && !$0.isTerminated }) { return app }
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        for window in windows where window[kCGWindowLayer as String] as? Int == 0 {
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let app = NSRunningApplication(processIdentifier: pid),
                  app != trainer, app != .current, app.activationPolicy == .regular else { continue }
            return app
        }
        return nil
    }

    /// Asking the app itself to activate is ignored while this app is in the
    /// background. Opening it again isn't.
    private func activate(_ app: NSRunningApplication, done: @escaping (Bool) -> Void) {
        guard let url = app.bundleURL else {
            app.activate(options: [.activateIgnoringOtherApps])
            return wait(for: app, checks: 50, done: done)
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in
            DispatchQueue.main.async { self.wait(for: app, checks: 50, done: done) }
        }
    }

    private func wait(for app: NSRunningApplication, checks: Int, done: @escaping (Bool) -> Void) {
        let front = NSWorkspace.shared.frontmostApplication
        // Of an app running twice, the system picks which one comes forward.
        if let front = front, front == app || front.bundleURL != nil && front.bundleURL == app.bundleURL {
            return done(true)
        }
        if checks == 0 { return done(false) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            self.wait(for: app, checks: checks - 1, done: done)
        }
    }
}
