import SwiftUI
import Foundation

struct ContentView: View {

    var body: some View {
        Button("Run") {
            run()
        }
    }}

func run() {
    let process = Process()
    process.executableURL = Bundle.main.resourceURL?.appendingPathComponent("Lime/bin/wine")
    process.arguments = ["notepad.exe"]
    
    do{
        try process.run()
    } catch {
        print("Error: \(error)")
    }
}
