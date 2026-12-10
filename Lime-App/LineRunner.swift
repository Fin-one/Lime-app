import Foundation

func PathRun(path: String) {
    let process = Process()
    process.executableURL = Bundle.main.resourceURL?.appendingPathComponent("Lime/bin/wine")
    process.arguments = [path]
    
    do{
        try process.run()
    } catch {
        print("Error: \(error)")
    }
}
