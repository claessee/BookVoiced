import Foundation

struct LaunchSpecification: Sendable {
    let executable: URL
    let arguments: [String]
    let directory: URL
    let environment: [String: String]
}

struct EngineConfiguration: Sendable {
    let root: URL
    var useBundled = false
    var python: URL { root.appendingPathComponent(".venv/bin/python") }
    static var bundledExecutable: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/BookVoicedEngine.app/Contents/MacOS/bookvoiced-engine")
    }
    static var hasBundledEngine: Bool {
        FileManager.default.isExecutableFile(atPath: bundledExecutable.path)
    }
    static var defaultDataRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BookVoiced", isDirectory: true)
    }

    func launch(_ arguments: [String]) throws -> LaunchSpecification {
        let workingDirectory = root.appendingPathComponent("jobs")
        try FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
        var environment = ProcessInfo.processInfo.environment
        for key in Array(environment.keys) where key.hasPrefix("PYTHON") || key.hasPrefix("EPUB_TO_M4B_") {
            environment.removeValue(forKey: key)
        }
        environment["EPUB_TO_M4B_HOME"] = root.path
        environment["PYTHONUNBUFFERED"] = "1"
        environment["PYTHONNOUSERSITE"] = "1"
        if useBundled {
            guard Self.hasBundledEngine, let resources = Bundle.main.resourceURL else {
                throw EngineError.missingBundledEngine
            }
            for key in Array(environment.keys) where key.hasPrefix("PHONEMIZER_") || key.hasPrefix("ESPEAK_") {
                environment.removeValue(forKey: key)
            }
            environment["EPUB_TO_M4B_MODELS"] = resources.appendingPathComponent("Models").path
            environment["EPUB_TO_M4B_BIN"] = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/Tools").path
            environment["PATH"] = "/usr/bin:/bin"
            return LaunchSpecification(executable: Self.bundledExecutable, arguments: arguments,
                                       directory: workingDirectory, environment: environment)
        }
        // User-selected access does not authorize executing an external Python runtime.
        throw EngineError.externalEngineUnavailable
    }
}

enum EngineError: LocalizedError {
    case missingPython, missingConverter, missingBundledEngine, externalEngineUnavailable
    var errorDescription: String? {
        switch self {
        case .missingPython: return "The local engine environment is missing. Select your epub-to-m4b folder after running its setup.sh."
        case .missingConverter: return "The converter resources are missing from this app. Rebuild BookVoiced with its Xcode project."
        case .missingBundledEngine: return "The bundled narration engine is missing. Reinstall BookVoiced."
        case .externalEngineUnavailable: return "This sandboxed build requires the included narration engine. Rebuild with BOOKVOICED_BUNDLE_ENGINE=YES."
        }
    }
}

/// Retain the panel/drop grant while the app reads or publishes a document.
final class DocumentAccess {
    let url: URL
    private let scoped: Bool
    init(_ url: URL) {
        self.url = url
        scoped = url.startAccessingSecurityScopedResource()
    }
    deinit { if scoped { url.stopAccessingSecurityScopedResource() } }
}

enum SandboxDocuments {
    static func importBook(_ url: URL, into root: URL) throws -> URL {
        let access = DocumentAccess(url)
        return try withExtendedLifetime(access) {
            let directory = root.appendingPathComponent("imports/\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let copy = directory.appendingPathComponent(url.lastPathComponent)
            do { try FileManager.default.copyItem(at: url, to: copy) }
            catch { try? FileManager.default.removeItem(at: directory); throw error }
            return copy
        }
    }

    /// Safe-save only the verified artifact; FFmpeg never writes in the selected folder.
    static func publish(_ verified: URL, to destination: URL, overwrite: Bool) throws {
        let access = DocumentAccess(destination)
        try withExtendedLifetime(access) {
            var coordinationError: NSError?
            var writeError: Error?
            NSFileCoordinator().coordinate(writingItemAt: destination, options: .forReplacing, error: &coordinationError) { url in
                do {
                    if !overwrite && FileManager.default.fileExists(atPath: url.path) {
                        throw CocoaError(.fileWriteFileExists)
                    }
                    // File coordination provides the sandbox's safe-save extension for atomic replacement.
                    try Data(contentsOf: verified, options: .mappedIfSafe).write(to: url, options: .atomic)
                } catch { writeError = error }
            }
            if let error = coordinationError ?? writeError { throw error }
        }
    }
}
