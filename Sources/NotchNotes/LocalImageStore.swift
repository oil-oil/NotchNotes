import AppKit
import Foundation
import MarkdownEngine

final class LocalImageStore: EmbeddedImageFileProvider, @unchecked Sendable {
    private struct ImageAssetRecord: Codable {
        var id: String
        var displayName: String
        var storedFilename: String
        var originalPath: String?
        var sourceKind: String
        var createdAt: Date
    }

    private var directoryURL: URL
    private let fallbackDirectoryURL: URL
    private var manifestURL: URL
    private let lock = NSLock()
    private var records: [String: ImageAssetRecord]
    private var fallbackRecords: [String: ImageAssetRecord]
    private var version = 0
    private let imageExtension = "png"

    init(baseDirectoryURL: URL? = nil) {
        let supportURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let defaultImagesDir = supportURL.appendingPathComponent("NotchNotes/Images", isDirectory: true)
        let activeImagesDir = (baseDirectoryURL?.appendingPathComponent("Images", isDirectory: true) ?? defaultImagesDir)
            .standardizedFileURL

        fallbackDirectoryURL = defaultImagesDir.standardizedFileURL
        directoryURL = activeImagesDir
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        manifestURL = directoryURL.appendingPathComponent("manifest.json")
        records = Self.loadRecords(from: manifestURL)
        if fallbackDirectoryURL != directoryURL {
            fallbackRecords = Self.loadRecords(from: fallbackDirectoryURL.appendingPathComponent("manifest.json"))
        } else {
            fallbackRecords = [:]
        }
    }

    func updateBaseDirectory(_ baseDirectoryURL: URL) {
        let nextDir = baseDirectoryURL.appendingPathComponent("Images", isDirectory: true).standardizedFileURL
        lock.lock()
        defer { lock.unlock() }
        guard directoryURL != nextDir else { return }
        directoryURL = nextDir
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        manifestURL = directoryURL.appendingPathComponent("manifest.json")
        records = Self.loadRecords(from: manifestURL)
        if fallbackDirectoryURL != directoryURL {
            fallbackRecords = Self.loadRecords(from: fallbackDirectoryURL.appendingPathComponent("manifest.json"))
        } else {
            fallbackRecords = [:]
        }
        version += 1
    }

    func saveImage(from pasteboard: NSPasteboard) -> String? {
        if let fileURL = PasteboardImageReader.imageFileURL(from: pasteboard),
           let data = try? Data(contentsOf: fileURL),
           NSImage(data: data) != nil {
            return save(
                data: pngData(fromImageData: data) ?? data,
                originalName: fileURL.deletingPathExtension().lastPathComponent,
                originalFileURL: fileURL,
                sourceKind: "file"
            )
        }

        guard let pngData = PasteboardImageReader.imageData(from: pasteboard) else {
            return nil
        }

        return save(
            data: pngData,
            originalName: "pasted-image",
            originalFileURL: nil,
            sourceKind: "clipboardImage"
        )
    }

    func image(for reference: EmbeddedImageRequest) -> NSImage? {
        let candidateNames = [reference.id, reference.name].compactMap { $0 }

        lock.lock()
        let activeDir = directoryURL
        let fallbackDir = fallbackDirectoryURL
        lock.unlock()

        for candidateName in candidateNames {
            let url = imageURL(for: candidateName, in: activeDir)
            if let image = NSImage(contentsOf: url) {
                return image
            }
            if fallbackDir != activeDir {
                let fallbackURL = imageURL(for: candidateName, in: fallbackDir)
                if let image = NSImage(contentsOf: fallbackURL) {
                    return image
                }
            }
        }

        return nil
    }

    func storedFileURL(for reference: EmbeddedImageRequest) -> URL? {
        guard let candidateName = recordCandidateNames(for: reference).first(where: { !$0.isEmpty }) else {
            return nil
        }

        lock.lock()
        let activeDir = directoryURL
        let fallbackDir = fallbackDirectoryURL
        let record = records[candidateName]
        let fallbackRecord = fallbackRecords[candidateName]
        lock.unlock()

        if let record {
            let url = activeDir.appendingPathComponent(record.storedFilename)
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }

        let activeCandidateURL = imageURL(for: candidateName, in: activeDir)
        if FileManager.default.fileExists(atPath: activeCandidateURL.path) {
            return activeCandidateURL
        }

        if fallbackDir != activeDir {
            if let fallbackRecord {
                let url = fallbackDir.appendingPathComponent(fallbackRecord.storedFilename)
                if FileManager.default.fileExists(atPath: url.path) {
                    return url
                }
            }
            let fallbackURL = imageURL(for: candidateName, in: fallbackDir)
            if FileManager.default.fileExists(atPath: fallbackURL.path) {
                return fallbackURL
            }
        }

        return nil
    }

    func originalFileURL(for reference: EmbeddedImageRequest) -> URL? {
        guard let candidateName = recordCandidateNames(for: reference).first(where: { !$0.isEmpty }) else {
            return nil
        }

        lock.lock()
        let path = records[candidateName]?.originalPath ?? fallbackRecords[candidateName]?.originalPath
        lock.unlock()

        guard let path else { return nil }
        let url = URL(fileURLWithPath: path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func fingerprint() -> AnyHashable {
        lock.lock()
        defer { lock.unlock() }
        return version
    }

    @discardableResult
    func saveImageData(_ data: Data, name: String = "pasted-image") -> String? {
        save(
            data: pngData(fromImageData: data) ?? data,
            originalName: name,
            originalFileURL: nil,
            sourceKind: "data"
        )
    }

    private func save(data: Data, originalName: String, originalFileURL: URL?, sourceKind: String) -> String? {
        let displayName = sanitizedDisplayName(originalName)
        let id = UUID()
        let storedFilename = "\(id.uuidString).\(imageExtension)"

        lock.lock()
        let activeDir = directoryURL
        let activeManifest = manifestURL
        lock.unlock()

        try? FileManager.default.createDirectory(at: activeDir, withIntermediateDirectories: true)
        let url = imageURL(for: id.uuidString, in: activeDir)

        do {
            try data.write(to: url, options: .atomic)
            let record = ImageAssetRecord(
                id: id.uuidString,
                displayName: displayName,
                storedFilename: storedFilename,
                originalPath: originalFileURL?.path,
                sourceKind: sourceKind,
                createdAt: Date()
            )

            lock.lock()
            if directoryURL == activeDir {
                records[id.uuidString] = record
                let recordsToSave = records
                version += 1
                lock.unlock()
                saveRecords(recordsToSave, to: activeManifest)
                return "![[\(displayName)|\(id.uuidString)]]"
            }

            // Directory changed concurrently while writing: mirror asset into the new directory
            // so in-memory records stay strictly aligned with the active directory.
            let nextDir = directoryURL
            let nextManifest = manifestURL
            lock.unlock()

            try? FileManager.default.createDirectory(at: nextDir, withIntermediateDirectories: true)
            let nextURL = imageURL(for: id.uuidString, in: nextDir)
            try data.write(to: nextURL, options: .atomic)

            lock.lock()
            if directoryURL == nextDir {
                records[id.uuidString] = record
                let recordsToSave = records
                version += 1
                lock.unlock()
                saveRecords(recordsToSave, to: nextManifest)
            } else {
                lock.unlock()
            }
            return "![[\(displayName)|\(id.uuidString)]]"
        } catch {
            return nil
        }
    }

    private func recordCandidateNames(for reference: EmbeddedImageRequest) -> [String] {
        [reference.id, reference.name].compactMap { $0 }
    }

    private func imageURL(for idOrName: String, in directory: URL) -> URL {
        if idOrName.lowercased().hasSuffix(".\(imageExtension)") {
            return directory.appendingPathComponent(idOrName)
        }

        return directory.appendingPathComponent("\(idOrName).\(imageExtension)")
    }

    private func sanitizedDisplayName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = trimmed.isEmpty ? "pasted-image" : trimmed
        return fallback
            .replacingOccurrences(of: "|", with: "-")
            .replacingOccurrences(of: "[", with: "")
            .replacingOccurrences(of: "]", with: "")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private func pngData(fromImageData data: Data) -> Data? {
        guard let image = NSImage(data: data),
              let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData) else {
            return nil
        }

        return bitmap.representation(using: .png, properties: [:])
    }

    private static func loadRecords(from url: URL) -> [String: ImageAssetRecord] {
        guard let data = try? Data(contentsOf: url),
              let records = try? JSONDecoder().decode([ImageAssetRecord].self, from: data) else {
            return [:]
        }

        return Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
    }

    private func saveRecords(_ records: [String: ImageAssetRecord], to targetManifestURL: URL) {
        let sortedRecords = records.values.sorted { $0.createdAt < $1.createdAt }
        guard let data = try? JSONEncoder().encode(sortedRecords) else { return }
        try? data.write(to: targetManifestURL, options: .atomic)
    }
}
