import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let controller = Controller()

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller.start()
    }

    /// The runner loops remove their VMs before the app quits.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard controller.runner.alive else { return .terminateNow }
        controller.stopForQuit { NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}
