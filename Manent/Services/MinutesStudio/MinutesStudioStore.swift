import Foundation
import Observation

/// Errors from saving or importing Minutes Studio templates and letterheads, with user-facing messages.
enum MinutesStudioError: LocalizedError, Equatable {
    case emptyName
    case notAPDF
    case unreadableFile
    case storageFailed

    var errorDescription: String? {
        switch self {
        case .emptyName: return String(localized: "Enter a name first.")
        case .notAPDF: return String(localized: "The selected file is not a PDF.")
        case .unreadableFile: return String(localized: "The selected file could not be read.")
        case .storageFailed: return String(localized: "The file could not be saved on this iPhone.")
        }
    }
}

/// Local JSON persistence for Minutes Studio. Nothing leaves the device.
///
/// Every change is written before it counts: if the write fails, the change is undone in memory and the
/// error is thrown, so the screen never shows a template or letterhead that would be gone after relaunch.
@MainActor
@Observable
final class MinutesStudioStore {
    static let shared = MinutesStudioStore()

    private(set) var library: MinutesStudioLibrary
    private var configFile: MinutesStudioConfigFile

    private let directory: URL
    private let fileManager = FileManager.default
    private var loadFailure: String?

    var templates: [MinutesCustomTemplate] { library.templates }
    var letterheads: [MinutesCustomLetterhead] { library.letterheads }

    /// - Parameter directory: Folder used for all files. Defaults to Application Support/MinutesStudio.
    init(directory: URL? = nil) {
        let base: URL
        if let directory {
            base = directory
        } else {
            let support = URL.applicationSupportDirectory
            base = support.appendingPathComponent("MinutesStudio", isDirectory: true)
        }
        self.directory = base
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let libraryURL = base.appendingPathComponent("library.json")
        let configURL = base.appendingPathComponent("configs.json")
        var loadedLibrary = MinutesStudioLibrary.empty
        var loadedConfig = MinutesStudioConfigFile(configs: [:])
        var decodingFailure: String?
        do {
            if FileManager.default.fileExists(atPath: libraryURL.path) {
                loadedLibrary = try Self.readThrowing(MinutesStudioLibrary.self, from: libraryURL)
            }
            if FileManager.default.fileExists(atPath: configURL.path) {
                loadedConfig = try Self.readThrowing(MinutesStudioConfigFile.self, from: configURL)
            }
        } catch {
            loadedLibrary = .empty
            loadedConfig = MinutesStudioConfigFile(configs: [:])
            decodingFailure = error.localizedDescription
        }
        self.library = loadedLibrary
        self.configFile = loadedConfig
        self.loadFailure = decodingFailure
    }

    // MARK: Paths

    private var templatesFolder: URL { directory.appendingPathComponent("Templates", isDirectory: true) }
    private var letterheadsFolder: URL { directory.appendingPathComponent("Letterheads", isDirectory: true) }

    func templateFileURL(_ template: MinutesCustomTemplate) -> URL? {
        guard let name = template.pdfFileName else { return nil }
        return templatesFolder.appendingPathComponent(name)
    }

    func letterheadFileURL(_ letterhead: MinutesCustomLetterhead) -> URL {
        letterheadsFolder.appendingPathComponent(letterhead.fileName)
    }

    // MARK: Per-meeting configuration

    func config(for meetingID: UUID) -> MinutesStudioConfig? {
        configFile.configs[meetingID.uuidString]
    }

    func save(_ config: MinutesStudioConfig, for meetingID: UUID) throws {
        let previous = configFile
        configFile.configs[meetingID.uuidString] = config
        do { try persistConfigs() } catch {
            configFile = previous
            throw error
        }
    }

    func remove(meetingID: UUID) throws {
        if loadFailure != nil { throw SidecarStoreError.corrupt("Minutes Studio") }
        let previous = configFile
        configFile.configs.removeValue(forKey: meetingID.uuidString)
        do { try Self.writeThrowing(configFile, to: directory.appendingPathComponent("configs.json"), excludedFromBackup: true) }
        catch {
            configFile = previous
            throw error
        }
    }

    func eraseAll() throws {
        let oldLibrary = library
        let oldConfigs = configFile
        do {
            if fileManager.fileExists(atPath: directory.path) {
                try fileManager.removeItem(at: directory)
            }
            library = .empty
            configFile = MinutesStudioConfigFile(configs: [:])
            loadFailure = nil
        } catch {
            library = oldLibrary
            configFile = oldConfigs
            throw error
        }
    }

    var isEmpty: Bool { library.templates.isEmpty && library.letterheads.isEmpty && configFile.configs.isEmpty }

    // MARK: Lookup

    func template(withID id: String) -> MinutesCustomTemplate? {
        guard let uuid = UUID(uuidString: id) else { return nil }
        return library.templates.first { $0.id == uuid }
    }

    func letterhead(withID id: String) -> MinutesCustomLetterhead? {
        guard let uuid = UUID(uuidString: id) else { return nil }
        return library.letterheads.first { $0.id == uuid }
    }

    func templateName(for id: String) -> String {
        if let builtIn = MinutesBuiltInTemplate(rawValue: id) { return builtIn.title }
        return template(withID: id)?.name ?? MinutesBuiltInTemplate.projectReview.title
    }

    func letterheadName(for id: String) -> String {
        if let builtIn = MinutesBuiltInLetterhead(rawValue: id) { return builtIn.title }
        return letterhead(withID: id)?.name ?? MinutesBuiltInLetterhead.plain.title
    }

    // MARK: Templates

    @discardableResult
    func saveCurrentSetup(named name: String, from config: MinutesStudioConfig, now: Date = Date()) throws -> MinutesCustomTemplate {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw MinutesStudioError.emptyName }
        let template = MinutesCustomTemplate(
            id: UUID(),
            name: trimmed,
            kind: .savedSetup,
            createdAt: now,
            meetingType: config.meetingType,
            format: config.format,
            enabledSections: config.enabledSections,
            sectionOrder: config.sectionOrder,
            letterheadID: config.letterheadID,
            pdfFileName: nil
        )
        try appendAndPersist { $0.templates.append(template) }
        return template
    }

    /// Stores the chosen PDF and records it as a named template that uses the standard structure.
    @discardableResult
    func importTemplatePDF(from url: URL, name: String? = nil, now: Date = Date()) throws -> MinutesCustomTemplate {
        guard url.pathExtension.lowercased() == "pdf" else { throw MinutesStudioError.notAPDF }
        let displayName = Self.cleanName(name, fallback: url.deletingPathExtension().lastPathComponent)
        guard !displayName.isEmpty else { throw MinutesStudioError.emptyName }
        let id = UUID()
        let fileName = "\(id.uuidString).pdf"
        try copyIn(url, folder: templatesFolder, fileName: fileName)
        let standard = MinutesBuiltInTemplate.projectReview
        let template = MinutesCustomTemplate(
            id: id,
            name: displayName,
            kind: .importedPDF,
            createdAt: now,
            meetingType: .teamProject,
            format: .corporateStandard,
            enabledSections: standard.defaultSections,
            sectionOrder: MinutesSection.allCases,
            letterheadID: nil,
            pdfFileName: fileName
        )
        do { try appendAndPersist { $0.templates.append(template) } } catch {
            try? fileManager.removeItem(at: templatesFolder.appendingPathComponent(fileName))
            throw error
        }
        return template
    }

    func deleteTemplate(id: UUID) throws {
        guard let index = library.templates.firstIndex(where: { $0.id == id }) else { return }
        let removed = library.templates[index]
        try appendAndPersist { _ = $0.templates.remove(at: index) }
        // The file goes only once the library no longer lists it.
        if let url = templateFileURL(removed) { try? fileManager.removeItem(at: url) }
    }

    // MARK: Letterheads

    @discardableResult
    func addLetterhead(from url: URL, name: String? = nil, now: Date = Date()) throws -> MinutesCustomLetterhead {
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty else { throw MinutesStudioError.unreadableFile }
        let displayName = Self.cleanName(name, fallback: url.deletingPathExtension().lastPathComponent)
        guard !displayName.isEmpty else { throw MinutesStudioError.emptyName }
        let id = UUID()
        let fileName = "\(id.uuidString).\(ext)"
        try copyIn(url, folder: letterheadsFolder, fileName: fileName)
        let letterhead = MinutesCustomLetterhead(id: id, name: displayName, createdAt: now, fileName: fileName, isPDF: ext == "pdf")
        do { try appendAndPersist { $0.letterheads.append(letterhead) } } catch {
            try? fileManager.removeItem(at: letterheadsFolder.appendingPathComponent(fileName))
            throw error
        }
        return letterhead
    }

    @discardableResult
    func addLetterhead(imageData: Data, fileExtension: String, name: String, now: Date = Date()) throws -> MinutesCustomLetterhead {
        let displayName = Self.cleanName(name, fallback: "")
        guard !displayName.isEmpty else { throw MinutesStudioError.emptyName }
        guard !imageData.isEmpty else { throw MinutesStudioError.unreadableFile }
        let id = UUID()
        let fileName = "\(id.uuidString).\(fileExtension.lowercased())"
        do {
            try fileManager.createDirectory(at: letterheadsFolder, withIntermediateDirectories: true)
            try imageData.write(to: letterheadsFolder.appendingPathComponent(fileName), options: .atomic)
        } catch {
            throw MinutesStudioError.storageFailed
        }
        let letterhead = MinutesCustomLetterhead(id: id, name: displayName, createdAt: now, fileName: fileName, isPDF: false)
        do { try appendAndPersist { $0.letterheads.append(letterhead) } } catch {
            try? fileManager.removeItem(at: letterheadsFolder.appendingPathComponent(fileName))
            throw error
        }
        return letterhead
    }

    func deleteLetterhead(id: UUID) throws {
        guard let index = library.letterheads.firstIndex(where: { $0.id == id }) else { return }
        let removed = library.letterheads[index]
        try appendAndPersist { _ = $0.letterheads.remove(at: index) }
        try? fileManager.removeItem(at: letterheadFileURL(removed))
    }

    // MARK: Helpers

    static func cleanName(_ name: String?, fallback: String) -> String {
        let candidate = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !candidate.isEmpty { return candidate }
        return fallback.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func copyIn(_ source: URL, folder: URL, fileName: String) throws {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appendingPathComponent(fileName)
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: source, to: destination)
        } catch {
            throw MinutesStudioError.unreadableFile
        }
    }

    /// Applies a library change and writes it, undoing the change if the write fails.
    private func appendAndPersist(_ change: (inout MinutesStudioLibrary) -> Void) throws {
        let previous = library
        change(&library)
        do { try persistLibrary() } catch {
            library = previous
            throw error
        }
    }

    /// Saved templates and letterheads belong to the user, not to a meeting, so they stay in backups.
    private func persistLibrary() throws {
        try persist(library, to: directory.appendingPathComponent("library.json"), excludedFromBackup: false)
    }

    /// Per-meeting layout choices are meeting data, kept out of backups like the meetings themselves.
    private func persistConfigs() throws {
        try persist(configFile, to: directory.appendingPathComponent("configs.json"), excludedFromBackup: true)
    }

    /// Refuses to write over files that could not be read at launch, which would replace them with empty ones.
    private func persist<T: Encodable>(_ value: T, to url: URL, excludedFromBackup: Bool) throws {
        if loadFailure != nil { throw SidecarStoreError.corrupt("Minutes Studio") }
        do { try Self.writeThrowing(value, to: url, excludedFromBackup: excludedFromBackup) }
        catch { throw MinutesStudioError.storageFailed }
    }

    private static func readThrowing<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
    }

    private static func writeThrowing<T: Encodable>(_ value: T, to url: URL, excludedFromBackup: Bool) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try ProtectedJSONFile.write(value, to: url, encoder: encoder, excludedFromBackup: excludedFromBackup)
    }
}
