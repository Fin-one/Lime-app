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
        for url in urls {
            guard url.isFileURL,
                  url.pathExtension.lowercased() == "exe"
            else { continue }

            NSApp.setActivationPolicy(.accessory)

            PathRun(path: url.path)
        }
    }
}

@main
struct MyApp: App {

    @NSApplicationDelegateAdaptor(AppDelegate.self)
    var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 512, minHeight: 320)
                .navigationTitle("")
        }
        .handlesExternalEvents(matching: [])
    }
}
