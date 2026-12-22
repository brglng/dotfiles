import AppKit
import UserNotifications

private struct Navigation {
    let name: String
    let args: [String: String]

    init?(_ raw: Any?) {
        guard let action = raw as? [String: Any], let name = action["name"] as? String,
            let args = action["args"] as? [String: String], args.count == 1,
            let (key, value) = args.first, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        switch (name, key) {
        case ("agent.focus", "terminal"), ("pane.focus", "pane"), ("pane.focus", "terminal"),
            ("tab.select", "id"), ("space.select", "id"):
            self.name = name
            self.args = args
        default:
            return nil
        }
    }

    var userInfo: [String: Any] { ["name": name, "args": args] }

    func run(in app: URL, appHome: String?, deadline: DispatchTime = .now() + .seconds(4)) {
        if let appHome, !FileManager.default.fileExists(atPath: appHome + "/herdr-app.sock") {
            // A cold-launched app may not have created its control socket yet.
            // Wait briefly for it, but never retry a command once submitted.
            if DispatchTime.now() < deadline {
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200)) {
                    run(in: app, appHome: appHome, deadline: deadline)
                }
            }
            return
        }
        guard let executable = Bundle(url: app)?.executableURL,
            let json = try? JSONSerialization.data(withJSONObject: args)
        else { return }
        let process = Process()
        process.executableURL = executable
        // JSON preserves string IDs even when they look like numbers or flags.
        process.arguments = ["do", name, String(decoding: json, as: UTF8.self)]
        if let appHome {
            var environment = ProcessInfo.processInfo.environment
            environment["HERDR_APP_HOME"] = appHome
            process.environment = environment
        }
        // `do` reports stale targets to the CLI, not through another toast.
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }
}

private struct Message {
    let title: String
    let body: String
    var userInfo: [String: Any] = [:]

    init?(_ json: String) {
        guard let data = try? JSONSerialization.jsonObject(with: Data(json.utf8)),
            let payload = data as? [String: Any], let title = payload["title"] as? String,
            let body = payload["body"] as? String
        else { return nil }
        self.title = title
        self.body = body
        if let action = Navigation(payload["action"]) { userInfo["action"] = action.userInfo }
        if let home = payload["appHome"] as? String, !home.isEmpty, !home.contains("\0") {
            userInfo["appHome"] = home.hasPrefix("/") ? home : FileManager.default.currentDirectoryPath + "/" + home
        }
    }
}

private final class Notifications: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()

    func run() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.first == "--post" {
            // Post without starting AppKit or connecting to WindowServer so
            // direct exec from Herdr never steals focus from the user.
            guard arguments.count == 2, let message = Message(arguments[1]) else {
                fail("Invalid notification payload")
            }
            post(message)
            dispatchMain()
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = self
        // Set this before AppKit finishes launching, including a cold launch on click.
        center.delegate = self
        withExtendedLifetime(self) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = Array(CommandLine.arguments.dropFirst())
        switch arguments.first {
        case "--authorize":
            // Only explicit setup may prompt. Herdr never waits for a permission dialog.
            center.requestAuthorization(options: [.alert]) { granted, error in
                if let error { self.fail(error.localizedDescription) }
                if !granted { self.fail("Alerts are not authorized") }
                exit(0)
            }
        default:
            // LaunchServices can relaunch this bundle to deliver a click later.
            // Give the delegate time to receive the response without a resident daemon.
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { exit(0) }
        }
    }

    private func post(_ message: Message) {
        let deadline = DispatchTime.now() + .milliseconds(1200)
        let settingsTimeout = DispatchWorkItem { self.fail("Timed out checking notification settings") }
        DispatchQueue.main.asyncAfter(deadline: deadline, execute: settingsTimeout)
        center.getNotificationSettings { settings in
            DispatchQueue.main.async {
                guard DispatchTime.now() < deadline else { self.fail("Timed out checking notification settings") }
                guard settings.authorizationStatus == .authorized, settings.alertSetting == .enabled else {
                    self.fail("Enable alerts for Herdr Notifications in System Settings")
                }
                let content = UNMutableNotificationContent()
                content.title = message.title
                content.body = message.body
                content.userInfo = message.userInfo
                // Herdr already handles notification sounds.
                let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
                settingsTimeout.cancel()
                self.center.add(request) { error in
                    if let error { self.fail(error.localizedDescription) }
                    // This acknowledges admission, not banner presentation.
                    print("accepted")
                    fflush(stdout)
                    exit(0)
                }
            }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else {
            completionHandler()
            return
        }
        let info = response.notification.request.content.userInfo
        let action = Navigation(info["action"])
        let home = (info["appHome"] as? String).flatMap { $0.hasPrefix("/") && !$0.contains("\0") ? $0 : nil }
        DispatchQueue.main.async {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "dev.herdr.app") else {
                completionHandler()
                return
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            configuration.createsNewApplicationInstance = false
            if let home { configuration.environment = ["HERDR_APP_HOME": home] }
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
                if error == nil { action?.run(in: url, appHome: home) }
                completionHandler()
            }
        }
    }

    private func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }
}

private let notifications = Notifications()
notifications.run()
