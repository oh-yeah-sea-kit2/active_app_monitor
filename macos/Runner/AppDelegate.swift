import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
    private var lastUserActivity: Date = Date()
    private var eventMonitor: Any?
    var statusItem: NSStatusItem?

    override func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = self.mainFlutterWindow?.contentViewController as! FlutterViewController
        let channel = FlutterMethodChannel(name: "com.oh-yeah-sea-kit2.activeAppMonitor",
                                           binaryMessenger: controller.engine.binaryMessenger)

        channel.setMethodCallHandler { (call: FlutterMethodCall, result: @escaping FlutterResult) in
            switch call.method {
            case "getActiveApp":
                if let activeApp = NSWorkspace.shared.frontmostApplication {
                    let appName = activeApp.localizedName ?? "Unknown"
                    if appName == "loginwindow" {
                        result("No active application")  // loginwindowの場合は記録しない
                    } else {
                        result(appName)
                    }
                } else {
                    result("No active application")
                }
            case "getChromeURL":
                do {
                    result(try self.getActiveChromeTabURL())
                } catch let error as NSError {
                    result(FlutterError(
                        code: error.code == -1743 ? "CHROME_PERMISSION_DENIED" : "CHROME_URL_FAILED",
                        message: "Chrome URL could not be read",
                        details: nil))
                }
            case "getLastActivity":
                let timeInterval = -self.lastUserActivity.timeIntervalSinceNow
                result(timeInterval)
            case "logActivityError":
                let category = call.arguments as! String
                NSLog("ActivityError: %@", category)
                result(nil)
            default:
                result(FlutterMethodNotImplemented)
            }
        }

        // Start monitoring keyboard and mouse activity
        startMonitoringUserActivity()

        // FlutterAppDelegateの初期化を最初に呼び出す
        super.applicationDidFinishLaunching(notification)
    }

    override func applicationWillTerminate(_ notification: Notification) {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private func startMonitoringUserActivity() {
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .mouseMoved]) { event in
            self.lastUserActivity = Date()
        }
    }

    private func extractDomain(from url: String) -> String {
        guard let url = URL(string: url) else { return "" }
        
        // ホスト名（ドメイン）を取得
        guard let host = url.host else { return "" }
        
        // www.を除去（オプション）
        if host.hasPrefix("www.") {
            return String(host.dropFirst(4))
        }
        
        return host
    }

    private func getActiveChromeTabURL() throws -> String {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") != nil else {
            return ""
        }
        let script = """
        tell application "Google Chrome"
            get URL of active tab of first window
        end tell
        """
        
        let task = Process()
        task.launchPath = "/usr/bin/osascript"
        task.arguments = ["-e", script]
        
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        
        try task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        let output = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if task.terminationStatus != 0 {
            // A closed Chrome window is a normal absence of a URL. Permission
            // denial must reach Flutter rather than looking like an empty URL.
            if output.contains("(-1728)") || output.contains("(-600)") || output.contains("(-1719)") {
                return ""
            }
            throw NSError(domain: "ChromeAutomation",
                          code: output.contains("(-1743)") ? -1743 : Int(task.terminationStatus),
                          userInfo: nil)
        }

        return extractDomain(from: output)
    }

    // Secure Restorable Stateをサポートすることを明示
    override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        return true
    }

}
