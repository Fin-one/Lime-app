import SwiftUI
import AppKit

class AppDelegate: NSObject, NSApplicationDelegate {

    func applicationDidFinishLaunching(
        _ notification: Notification
    ) {
        DispatchQueue.main.async {
            for window in NSApplication.shared.windows {
                window.collectionBehavior.remove(.fullScreenPrimary)
                window.collectionBehavior.insert(.fullScreenNone)
                window.standardWindowButton(.zoomButton)?.isEnabled = false
            }
        }
    }

    func application(
        _ application: NSApplication,
        open urls: [URL]
    ) {
        FinderLaunchLog.record("Received an open event with \(urls.count) URL(s).")
        let executables = urls.filter { $0.isFileURL && $0.pathExtension.lowercased() == "exe" }
        guard !executables.isEmpty else { return }

        application.setActivationPolicy(.accessory)
        Task {
            for url in executables {
                do {
                    try await LimeRunner.launchExecutable(at: url)
                } catch {
                    FinderLaunchLog.record("Failed to open \(url.lastPathComponent): \(error.localizedDescription)")
                    application.activate()
                    let alert = NSAlert()
                    alert.messageText = "Unable to open \(url.lastPathComponent)"
                    alert.informativeText = error.localizedDescription
                    alert.runModal()
                }
            }
        }
    }
}

@main
struct LimeApp: App {

    @NSApplicationDelegateAdaptor(AppDelegate.self)
    var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView().frame(minWidth: 476, minHeight: 200).navigationTitle("")
        }
        .windowStyle(.hiddenTitleBar)
    }
}
