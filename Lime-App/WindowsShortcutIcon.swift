import Foundation
import ImageIO

nonisolated enum WindowsIcon {
    @concurrent
    static func image(for shortcut: URL, in prefix: URL) async -> CGImage? {
        guard let data = try? Data(contentsOf: shortcut, options: .alwaysMapped),
              let link = ShellLink(BinaryFile(data: data)) else { return nil }

        let shortcutDirectory = shortcut.deletingLastPathComponent()
        let workingDirectory = link.workingDirectory.flatMap {
            fileURL(for: $0, relativeTo: shortcutDirectory, in: prefix)
        } ?? shortcutDirectory

        if let location = link.iconLocation,
           let file = fileURL(for: location, relativeTo: workingDirectory, in: prefix),
           let image = image(at: file, index: link.iconIndex) {
            return image
        }

        let targetIconIndex = link.iconLocation == nil ? link.iconIndex : 0
        for path in link.targetPaths {
            guard !Task.isCancelled else { return nil }
            if let file = fileURL(for: path, relativeTo: shortcutDirectory, in: prefix),
               let image = image(at: file, index: targetIconIndex) {
                return image
            }
        }
        return nil
    }

    private static func fileURL(for path: String, relativeTo directory: URL, in prefix: URL) -> URL? {
        let path = path.replacingOccurrences(of: "\\", with: "/")
        guard !path.isEmpty, !path.hasPrefix("/") else { return nil }

        if path.dropFirst().hasPrefix(":/"), let drive = path.first, drive.isASCII, drive.isLetter {
            let letter = drive.lowercased()
            let mappedDrive = prefix.appendingPathComponent("dosdevices/\(letter):", isDirectory: true)
            let root = letter == "c" && !FileManager.default.fileExists(atPath: mappedDrive.path)
                ? prefix.appendingPathComponent("drive_c", isDirectory: true)
                : mappedDrive
            return root.resolvingSymlinksInPath().appendingPathComponent(String(path.dropFirst(3)))
        }

        guard !path.contains(":"), !path.contains("%") else { return nil }
        return directory.appendingPathComponent(path).standardizedFileURL
    }

    private static func image(at url: URL, index: Int) -> CGImage? {
        let file = url.resolvingSymlinksInPath()
        guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let data = try? Data(contentsOf: file, options: .alwaysMapped) else { return nil }

        switch file.pathExtension.lowercased() {
        case "exe", "dll", "icl":
            return WindowsExecutable(BinaryFile(data: data))?.icon(index: index)
        case "ico", "png":
            return thumbnail(from: data)
        default:
            return nil
        }
    }

    fileprivate static func thumbnail(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let images = (0..<CGImageSourceGetCount(source)).map { index in
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            return (index, properties?[kCGImagePropertyPixelWidth] as? Int ?? 0)
        }.sorted { $0.1 > $1.1 }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 64
        ]
        for (index, _) in images {
            if let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) {
                return image
            }
        }
        return nil
    }
}

private nonisolated struct ShellLink {
    let targetPaths: [String]
    let workingDirectory: String?
    let iconLocation: String?
    let iconIndex: Int

    init?(_ file: BinaryFile) {
        let shellLinkCLSID: [UInt8] = [
            0x01, 0x14, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00,
            0xc0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46
        ]
        guard file.contains(0, 76), file.uint32(0) == 76,
              file.data[4..<20].elementsEqual(shellLinkCLSID),
              let flags = file.uint32(20), let index = file.uint32(56) else { return nil }
        iconIndex = Int(Int32(bitPattern: UInt32(index)))

        var offset = 76
        if flags & 1 != 0 {
            guard let length = file.uint16(offset) else { return nil }
            offset += 2 + length
        }

        var paths: [String] = []
        if flags & 2 != 0 {
            guard let size = file.uint32(offset), size >= 28, file.contains(offset, size),
                  let headerSize = file.uint32(offset + 4), headerSize >= 28, headerSize <= size else { return nil }

            if flags & (1 << 8) == 0,
               let base = Self.linkInfoString(file, start: offset, size: size, headerSize: headerSize,
                                              ansiField: 16, unicodeField: 28), !base.isEmpty {
                if let suffix = Self.linkInfoString(file, start: offset, size: size, headerSize: headerSize,
                                                     ansiField: 24, unicodeField: 32), !suffix.isEmpty {
                    paths.append(base + "\\" + suffix)
                }
                paths.append(base)
            }
            offset += size
        }

        let unicode = flags & (1 << 7) != 0
        var strings: [Int: String] = [:]
        for field in 2...6 where flags & (1 << field) != 0 {
            guard let count = file.uint16(offset) else { return nil }
            let length = count * (unicode ? 2 : 1)
            offset += 2
            guard file.contains(offset, length) else { return nil }
            strings[field] = file.string(at: offset, length: length, unicode: unicode)
            offset += length
        }

        if let relative = strings[3], !relative.isEmpty {
            paths.append(relative)
        }
        targetPaths = paths
        workingDirectory = strings[4]
        iconLocation = strings[6]
    }

    private static func linkInfoString(_ file: BinaryFile, start: Int, size: Int, headerSize: Int,
                                       ansiField: Int, unicodeField: Int) -> String? {
        if unicodeField + 4 <= headerSize, let offset = file.uint32(start + unicodeField),
           (headerSize..<size).contains(offset),
           let string = file.terminatedString(at: start + offset, end: start + size, unicode: true) {
            return string
        }
        guard let offset = file.uint32(start + ansiField), (headerSize..<size).contains(offset) else { return nil }
        return file.terminatedString(at: start + offset, end: start + size, unicode: false)
    }
}

private nonisolated struct WindowsExecutable {
    private struct Section {
        let address: Int
        let length: Int
        let offset: Int
    }

    private struct ResourceEntry {
        let id: Int
        let offset: Int
        let isDirectory: Bool
    }

    private struct IconFrame {
        let entry: Int
        let pixels: Range<Int>
        let size: Int
        let depth: Int
        let isPNG: Bool

        var quality: (Int, Int, Int) { (size, depth, isPNG ? 1 : 0) }
    }

    private let file: BinaryFile
    private let sections: [Section]
    private let resourceStart: Int
    private let resourceSize: Int

    init?(_ file: BinaryFile) {
        guard file.uint16(0) == 0x5a4d, let header = file.uint32(0x3c), file.uint32(header) == 0x4550,
              let sectionCount = file.uint16(header + 6), let optionalSize = file.uint16(header + 20) else { return nil }
        let optionalHeader = header + 24
        let dataDirectory: Int
        switch file.uint16(optionalHeader) {
        case 0x10b: dataDirectory = 96
        case 0x20b: dataDirectory = 112
        default: return nil
        }

        let sectionTable = optionalHeader + optionalSize
        guard optionalSize >= dataDirectory + 24, file.contains(sectionTable, sectionCount * 40),
              let directoryCount = file.uint32(optionalHeader + dataDirectory - 4), directoryCount > 2,
              let address = file.uint32(optionalHeader + dataDirectory + 16), address > 0,
              let size = file.uint32(optionalHeader + dataDirectory + 20), size >= 16 else { return nil }

        let sections = (0..<sectionCount).compactMap { index -> Section? in
            let offset = sectionTable + index * 40
            guard let address = file.uint32(offset + 12), let length = file.uint32(offset + 16),
                  let rawOffset = file.uint32(offset + 20), file.contains(rawOffset, length) else { return nil }
            return Section(address: address, length: length, offset: rawOffset)
        }
        guard let start = Self.fileOffset(for: address, length: size, in: sections) else { return nil }
        self.file = file
        self.sections = sections
        resourceStart = start
        resourceSize = size
    }

    func icon(index: Int) -> CGImage? {
        let types = entries(at: 0)
        guard let groupDirectory = types.first(where: { $0.id == 14 && $0.isDirectory }),
              let iconDirectory = types.first(where: { $0.id == 3 && $0.isDirectory }) else { return nil }
        let groups = entries(at: groupDirectory.offset)
        let group = index < 0
            ? groups.first(where: { $0.id == -index })
            : (groups.indices.contains(index) ? groups[index] : nil)
        guard let group, let groupData = dataRange(for: group), groupData.count >= 6,
              file.uint16(groupData.lowerBound + 2) == 1,
              let count = file.uint16(groupData.lowerBound + 4), 6 + count * 14 <= groupData.count else { return nil }

        let icons = Dictionary(entries(at: iconDirectory.offset).map { ($0.id, $0) },
                               uniquingKeysWith: { first, _ in first })
        let candidates = (0..<count).compactMap { frame -> IconFrame? in
            let entry = groupData.lowerBound + 6 + frame * 14
            guard let id = file.uint16(entry + 12), let icon = icons[id],
                  let pixels = dataRange(for: icon),
                  let width = file.uint8(entry), let height = file.uint8(entry + 1),
                  let depth = file.uint16(entry + 6) else { return nil }
            let size = max(width == 0 ? 256 : width, height == 0 ? 256 : height)
            let isPNG = pixels.count >= 8 && file.uint32(pixels.lowerBound) == 0x474e5089
            return IconFrame(entry: entry, pixels: pixels, size: size, depth: depth, isPNG: isPNG)
        }.sorted { $0.quality > $1.quality }

        for frame in candidates {
            let imageData = file.data.subdata(in: frame.pixels)
            if frame.isPNG {
                if let image = WindowsIcon.thumbnail(from: imageData) {
                    return image
                }
            } else {
                // A single-image ICO lets ImageIO decode the bitmap and its transparency mask.
                var ico = Data([0, 0, 1, 0, 1, 0])
                ico.append(file.data[frame.entry..<(frame.entry + 8)])
                var length = UInt32(frame.pixels.count).littleEndian
                withUnsafeBytes(of: &length) { ico.append(contentsOf: $0) }
                ico.append(contentsOf: [22, 0, 0, 0])
                ico.append(imageData)
                if let image = WindowsIcon.thumbnail(from: ico) {
                    return image
                }
            }
        }
        return nil
    }

    private func entries(at offset: Int) -> [ResourceEntry] {
        guard offset <= resourceSize - 16 else { return [] }
        let start = resourceStart + offset
        guard let named = file.uint16(start + 12), let numbered = file.uint16(start + 14),
              (named + numbered) * 8 <= resourceSize - offset - 16 else { return [] }
        return (0..<(named + numbered)).compactMap { index in
            let entry = start + 16 + index * 8
            guard let id = file.uint32(entry), let destination = file.uint32(entry + 4) else { return nil }
            return ResourceEntry(id: id, offset: destination & 0x7fff_ffff,
                                 isDirectory: destination & 0x8000_0000 != 0)
        }
    }

    private func dataRange(for entry: ResourceEntry) -> Range<Int>? {
        guard entry.isDirectory else { return nil }
        for locale in entries(at: entry.offset) where !locale.isDirectory && locale.offset <= resourceSize - 16 {
            let dataEntry = resourceStart + locale.offset
            if let address = file.uint32(dataEntry), let length = file.uint32(dataEntry + 4),
               length > 0, length <= 16 * 1024 * 1024,
               let start = Self.fileOffset(for: address, length: length, in: sections) {
                return start..<(start + length)
            }
        }
        return nil
    }

    private static func fileOffset(for address: Int, length: Int, in sections: [Section]) -> Int? {
        for section in sections where address >= section.address {
            let relative = address - section.address
            if relative <= section.length, length <= section.length - relative {
                return section.offset + relative
            }
        }
        return nil
    }
}

private nonisolated struct BinaryFile {
    let data: Data

    func contains(_ offset: Int, _ length: Int) -> Bool {
        offset >= 0 && length >= 0 && offset <= data.count && length <= data.count - offset
    }

    func uint8(_ offset: Int) -> Int? {
        contains(offset, 1) ? Int(data[offset]) : nil
    }

    func uint16(_ offset: Int) -> Int? {
        guard contains(offset, 2) else { return nil }
        return data.withUnsafeBytes { Int(UInt16(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self))) }
    }

    func uint32(_ offset: Int) -> Int? {
        guard contains(offset, 4) else { return nil }
        return data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self))) }
    }

    func string(at offset: Int, length: Int, unicode: Bool) -> String? {
        let encoding: String.Encoding = unicode ? .utf16LittleEndian : .windowsCP1252
        return String(data: data[offset..<(offset + length)], encoding: encoding)
    }

    func terminatedString(at offset: Int, end: Int, unicode: Bool) -> String? {
        let step = unicode ? 2 : 1
        for index in stride(from: offset, to: end - step + 1, by: step) {
            if data[index] == 0, !unicode || data[index + 1] == 0 {
                return string(at: offset, length: index - offset, unicode: unicode)
            }
        }
        return nil
    }
}
