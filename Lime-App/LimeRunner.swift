import Foundation

struct AppItem: Identifiable {
    let shortcut: URL
    let prefix: LimeRunner.Prefix

    var id: URL { shortcut }
    var name: String { shortcut.deletingPathExtension().lastPathComponent }
}

enum LimeRunner {
    struct Prefix: Identifiable, Hashable {
        let directory: URL

        var id: String { directory.path }
        var name: String { directory.lastPathComponent }
    }

    private struct Configuration: Decodable {
        let wine: String?
        let prefixes: [String]?
        let selectedPrefix: String?
    }

    private enum LaunchError: LocalizedError {
        case wineNotFound
        case unclosedQuote
        case wineFailed(status: Int32, prefixPath: String)

        var errorDescription: String? {
            switch self {
            case .wineNotFound:
                return "The Lime Wine executable could not be found."
            case .unclosedQuote:
                return "Close the double quote in the launch arguments."
            case .wineFailed(let status, let prefixPath):
                return "Wine could not start the application in \(prefixPath) (exit code \(status))."
            }
        }
    }

    private enum PrefixError: LocalizedError {
        case invalidName
        case nameInUse
        case initializationFailed(Int32)
        case initializationIncomplete

        var errorDescription: String? {
            switch self {
            case .invalidName:
                return "Enter a valid folder name for the prefix."
            case .nameInUse:
                return "A prefix with this name already exists."
            case .initializationFailed(let status):
                return "Wine could not create the prefix (exit code \(status))."
            case .initializationIncomplete:
                return "Wine did not finish initializing the prefix."
            }
        }
    }

    static let selectedPrefixKey = "selectedPrefixPath"
    static let argumentsKey = "launchArguments"
    static let showStatsKey = "showStats"

    private static let initializationMarker = ".lime-initializing"

    private static var supportDirectory: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Lime", isDirectory: true)
    }

    private static var prefixesDirectory: URL {
        supportDirectory.appendingPathComponent("Prefixes", isDirectory: true)
    }

    static func prefixes() -> [Prefix] {
        let fileManager = FileManager.default
        let managed = (try? fileManager.contentsOfDirectory(at: prefixesDirectory, includingPropertiesForKeys: nil)) ?? []
        let managedPaths = managed.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }.map(\.path)
        let paths = [ProcessInfo.processInfo.environment["WINEPREFIX"]].compactMap { $0 }
            + (configuration()?.prefixes ?? [])
            + managedPaths
            + [fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".wine").path]

        var seen = Set<URL>()
        return paths.compactMap { path in
            guard let directory = absoluteFileURL(path),
                  isReadyPrefix(at: directory),
                  seen.insert(directory).inserted else { return nil }
            return Prefix(directory: directory)
        }
    }

    static func createPrefix(named name: String) async throws -> Prefix {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.utf8.contains(0) else {
            throw PrefixError.invalidName
        }

        let fileManager = FileManager.default
        let directory = prefixesDirectory.appendingPathComponent(name, isDirectory: true)
        try fileManager.createDirectory(at: prefixesDirectory, withIntermediateDirectories: true)
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: false)
        } catch CocoaError.fileWriteFileExists {
            throw PrefixError.nameInUse
        }

        var initialized = false
        defer {
            if !initialized {
                try? fileManager.removeItem(at: directory)
            }
        }

        let marker = directory.appendingPathComponent(initializationMarker)
        try Data().write(to: marker)
        let prefix = Prefix(directory: directory.standardizedFileURL.resolvingSymlinksInPath())
        let boot = try wineProcess(arguments: ["wineboot.exe", "--init"], prefix: prefix, showStats: false)
        let status = try await exitStatus(of: boot)
        guard status == 0 else { throw PrefixError.initializationFailed(status) }

        if !prefixFilesExist(at: directory) {
            try await waitForPrefixRegistry(boot: boot)
        }
        guard prefixFilesExist(at: directory) else { throw PrefixError.initializationIncomplete }

        try fileManager.removeItem(at: marker)
        initialized = true
        return prefix
    }

    static func deletePrefix(_ prefix: Prefix) throws {
        guard isReadyPrefix(at: prefix.directory) else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.trashItem(at: prefix.directory, resultingItemURL: nil)
    }

    static func preferredPrefix(in prefixes: [Prefix], selectedPath: String) -> Prefix? {
        if let selected = prefixes.first(where: { $0.id == selectedPath }) {
            return selected
        }
        if let configuredPath = configuration()?.selectedPrefix,
           let directory = absoluteFileURL(configuredPath),
           let configured = prefixes.first(where: { $0.directory == directory }) {
            return configured
        }
        return prefixes.first
    }

    static func applications(in prefix: Prefix) -> [AppItem] {
        let fileManager = FileManager.default
        let drive = prefix.directory.appendingPathComponent("drive_c", isDirectory: true)
        let commonMenu = drive.appendingPathComponent("ProgramData/Microsoft/Windows/Start Menu", isDirectory: true)
        let profiles = (try? fileManager.contentsOfDirectory(
            at: drive.appendingPathComponent("users", isDirectory: true),
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        let userMenus = profiles
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map { $0.appendingPathComponent("AppData/Roaming/Microsoft/Windows/Start Menu", isDirectory: true) }

        let shortcuts = ([commonMenu] + userMenus).flatMap { menu -> [URL] in
            guard let contents = fileManager.enumerator(
                at: menu, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
            ) else { return [] }

            return contents.compactMap { entry -> URL? in
                guard let url = entry as? URL,
                      url.pathExtension.lowercased() == "lnk",
                      (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
                return url
            }
        }
        return shortcuts.map { AppItem(shortcut: $0, prefix: prefix) }.sorted { first, second in
            let order = first.name.localizedStandardCompare(second.name)
            return order == .orderedSame ? first.shortcut.path < second.shortcut.path : order == .orderedAscending
        }
    }

    static func launch(_ item: AppItem, arguments: String, showStats: Bool) async throws {
        try await launchWindowsFile(
            at: item.shortcut,
            prefix: item.prefix,
            arguments: arguments,
            showStats: showStats
        )
    }

    static func launchExecutable(at url: URL) async throws {
        let defaults = UserDefaults.standard
        let selectedPath = defaults.string(forKey: selectedPrefixKey) ?? ""
        let prefix = preferredPrefix(in: prefixes(), selectedPath: selectedPath)
        FinderLaunchLog.record("Opening \(url.path) with prefix \(prefix?.id ?? "~/.wine").")
        let output = try? FinderLaunchLog.open()
        defer { try? output?.close() }
        try await launchWindowsFile(
            at: url,
            prefix: prefix,
            arguments: defaults.string(forKey: argumentsKey) ?? "",
            showStats: defaults.bool(forKey: showStatsKey),
            output: output
        )
        FinderLaunchLog.record("Wine accepted the launch of \(url.lastPathComponent).")
    }

    static func iconData(for item: AppItem) async -> Data? {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory.appendingPathComponent("Lime-\(UUID())", isDirectory: true)
        let output = directory.appendingPathComponent("icon.png")
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? fileManager.removeItem(at: directory) }

            let process = try wineProcess(
                arguments: ["winemenubuilder.exe", "-t", item.shortcut.path, "\\\\?\\unix" + output.path],
                prefix: item.prefix,
                showStats: false
            )

            process.environment?["XDG_CURRENT_DESKTOP"] = "Lime"
            process.environment?["XDG_CONFIG_HOME"] = directory.path
            process.environment?["XDG_DATA_HOME"] = directory.path
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice

            let status = try await exitStatus(of: process)
            guard status == 0, !Task.isCancelled else { return nil }
            return try Data(contentsOf: output)
        } catch {
            return nil
        }
    }

    private static func configuration() -> Configuration? {
        let url = supportDirectory.appendingPathComponent("configuration.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Configuration.self, from: data)
    }

    private static func isReadyPrefix(at directory: URL) -> Bool {
        !FileManager.default.fileExists(atPath: directory.appendingPathComponent(initializationMarker).path)
            && prefixFilesExist(at: directory)
    }

    private static func prefixFilesExist(at directory: URL) -> Bool {
        let fileManager = FileManager.default
        var driveIsDirectory = ObjCBool(false)
        var registryIsDirectory = ObjCBool(false)
        return fileManager.fileExists(atPath: directory.appendingPathComponent("drive_c").path, isDirectory: &driveIsDirectory)
            && driveIsDirectory.boolValue
            && fileManager.fileExists(atPath: directory.appendingPathComponent("system.reg").path, isDirectory: &registryIsDirectory)
            && !registryIsDirectory.boolValue
    }

    private static func waitForPrefixRegistry(boot: Process) async throws {
        let environment = boot.environment
        let executable = environment?["WINESERVER"].flatMap(absoluteFileURL)
            ?? boot.executableURL?.deletingLastPathComponent().appendingPathComponent("wineserver")
        guard let executable, FileManager.default.isExecutableFile(atPath: executable.path) else { return }

        // Wine can save the registry when the server exits.
        let server = Process()
        server.executableURL = executable
        server.arguments = ["-w"]
        server.environment = environment
        let status = try await exitStatus(of: server)
        guard status == 0 else { throw PrefixError.initializationFailed(status) }
    }

    nonisolated private static func absoluteFileURL(_ path: String) -> URL? {
        let expanded = (path as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: expanded).standardizedFileURL.resolvingSymlinksInPath()
    }

    private static func launchWindowsFile(
        at url: URL,
        prefix: Prefix?,
        arguments: String,
        showStats: Bool,
        output: FileHandle? = nil
    ) async throws {
        let options = try commandLineArguments(arguments)
        let process = try wineProcess(
            arguments: ["start", "/unix", url.path] + options,
            prefix: prefix,
            showStats: showStats
        )
        if let output {
            process.standardOutput = output
            process.standardError = output
        }
        let status = try await exitStatus(of: process)
        guard status == 0 else {
            throw LaunchError.wineFailed(status: status, prefixPath: prefix?.id ?? "~/.wine")
        }
    }

    private static func wineProcess(arguments: [String], prefix: Prefix?, showStats: Bool) throws -> Process {
        let resourceURL = Bundle.main.resourceURL
        let candidates = [
            configuration()?.wine.flatMap(absoluteFileURL),
            resourceURL?.appendingPathComponent("lime/bin/wine"),
            resourceURL?.appendingPathComponent("Lime/bin/wine")
        ].compactMap { $0 }
        guard let wine = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            throw LaunchError.wineNotFound
        }

        var environment = ProcessInfo.processInfo.environment
        environment["WINEPREFIX"] = prefix?.id
        environment["DXVK_HUD"] = showStats ? "1" : nil

        let process = Process()
        process.executableURL = wine
        process.arguments = arguments
        process.environment = environment
        return process
    }

    private static func exitStatus(of process: Process) async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }

    private static func commandLineArguments(_ commandLine: String) throws -> [String] {
        let characters = Array(commandLine)
        var arguments: [String] = []
        var argument = ""
        var inQuotes = false
        var hasArgument = false
        var backslashes = 0
        var index = 0

        while index < characters.count {
            let character = characters[index]
            index += 1

            if character == "\\" {
                backslashes += 1
                hasArgument = true
                continue
            }

            if character == "\"" {
                argument += String(repeating: "\\", count: backslashes / 2)
                if backslashes % 2 == 1 {
                    argument.append("\"")
                } else if inQuotes, index < characters.count, characters[index] == "\"" {
                    argument.append("\"")
                    index += 1
                } else {
                    inQuotes.toggle()
                }
                hasArgument = true
            } else {
                argument += String(repeating: "\\", count: backslashes)
                if character.isWhitespace && !inQuotes {
                    if hasArgument {
                        arguments.append(argument)
                        argument = ""
                        hasArgument = false
                    }
                } else {
                    argument.append(character)
                    hasArgument = true
                }
            }

            backslashes = 0
        }

        guard !inQuotes else { throw LaunchError.unclosedQuote }
        if hasArgument {
            argument += String(repeating: "\\", count: backslashes)
            arguments.append(argument)
        }
        return arguments
    }
}
