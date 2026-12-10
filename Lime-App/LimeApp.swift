import SwiftUI

@main struct MyApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView().frame(minWidth: 400, minHeight: 200).onOpenURL {
                url in
                guard url.isFileURL,
                      url.pathExtension.lowercased() == "exe"
                else { return }

                let path = url.path
                PathRun(path: path)
            }
        }
    }
}
