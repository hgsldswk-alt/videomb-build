
import Foundation

struct WorkItem: Identifiable, Codable, Sendable {
    let id: UUID
    var name: String
    var file: String?
    var result: VideoResult?
    var issue: VideoIssue?

    init(name: String) {
        id = UUID()
        self.name = name
    }
}

struct WorkSession: Codable {
    let id: UUID
    var limit: SizeLimit
    var policy: EncodingPolicy
    let batch: Bool
    var items: [WorkItem]
    var pending: Bool
}

struct Preferences: Codable {
    var limit = SizeLimit.standard
    var lastSuccessfulLimit: SizeLimit?
    var currentRuleName = ""
    var policy = EncodingPolicy()
    var rules: [NamedRule] = []
}

struct NamedRule: Codable, Identifiable {
    var id = UUID()
    let name: String
    let limit: SizeLimit
}

@MainActor
final class VideoStore {
    private struct Index: Codable {
        var recent: [VideoResult] = []
        var exports = ExportLedger()
        var preferences = Preferences()
        var work: WorkSession?
    }

    private let files = FileManager.default
    private let root: URL
    private let temporary: URL
    private var index = Index()
    private let retention: TimeInterval = 7 * 86_400

    init() {
        let files = FileManager.default
        let namespace = Launch.seeded ? "VideoMBTests" : "VideoMB"
        let base = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = base.appendingPathComponent(namespace, isDirectory: true)
        temporary = files.temporaryDirectory.appendingPathComponent(namespace, isDirectory: true)
        if Launch.seeded && ProcessInfo.processInfo.arguments.contains("-reset") {
            try? files.removeItem(at: root)
            try? files.removeItem(at: temporary)
        }
        try? files.createDirectory(at: root, withIntermediateDirectories: true)
        var protectedRoot = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? protectedRoot.setResourceValues(values)
        if let data = try? Data(contentsOf: indexURL), let disk = try? JSONDecoder().decode(Index.self, from: data) {
            index = disk
        }
        reconcile()
    }

    private var indexURL: URL { root.appendingPathComponent("index.json") }
    var recent: [VideoResult] { index.recent }
    var preferences: Preferences { index.preferences }
    var exports: ExportLedger { index.exports }
    var work: WorkSession? { index.work }

    func folder(_ id: UUID) -> URL {
        temporary.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func output(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString + ".mp4") }

    func url(_ result: VideoResult) -> URL? {
        let url = output(result.id)
        return files.fileExists(atPath: url.path) ? url : nil
    }

    func source(_ item: WorkItem, session: UUID) -> URL? {
        guard let file = item.file else { return nil }
        let url = folder(session).appendingPathComponent(file)
        return files.fileExists(atPath: url.path) ? url : nil
    }

    func prepare(_ id: UUID) throws -> URL {
        let url = folder(id)
        try files.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func discard(_ id: UUID) { try? files.removeItem(at: folder(id)) }

    func update(_ preferences: Preferences) throws { try commit { $0.preferences = preferences } }
    func update(_ work: WorkSession?) throws { try commit { $0.work = work } }

    func record(_ result: VideoResult, candidate: URL, work: WorkSession) throws {
        let destination = output(result.id)
        try files.moveItem(at: candidate, to: destination)
        do {
            try commit {
                $0.recent.insert(result, at: 0)
                $0.work = work
                if result.met {
                    $0.preferences.lastSuccessfulLimit = result.limit
                    $0.exports.recordUse()
                }
            }
        } catch {
            try? files.removeItem(at: destination)
            throw error
        }
        trim()
    }

    func recordExports(_ results: [VideoResult]) throws {
        try commit { index in
            for result in results { _ = index.exports.record(result) }
        }
    }

    func markReviewed(_ version: String) throws {
        try commit {
            $0.exports.reviewVersion = version
            $0.exports.reviewDate = .now
            $0.exports.reviewPending = false
        }
    }

    func clearHistory() throws {
        let old = index.recent
        try commit { $0.recent = [] }
        let pinned = Set(index.work?.items.compactMap { $0.result?.id } ?? [])
        for result in old where !pinned.contains(result.id) { try? files.removeItem(at: output(result.id)) }
    }

    private func commit(_ change: (inout Index) -> Void) throws {
        var next = index
        change(&next)
        try JSONEncoder().encode(next).write(to: indexURL, options: [.atomic])
        index = next
    }

    private func reconcile() {
        let keep = index.work?.id
        let folders = (try? files.contentsOfDirectory(at: temporary, includingPropertiesForKeys: nil)) ?? []
        for folder in folders where folder.lastPathComponent != keep?.uuidString { try? files.removeItem(at: folder) }
        if let keep, let work = index.work {
            let names = Set(work.items.compactMap { $0.file })
            let contents = (try? files.contentsOfDirectory(at: folder(keep), includingPropertiesForKeys: nil)) ?? []
            for file in contents where !names.contains(file.lastPathComponent) { try? files.removeItem(at: file) }
        }
        try? files.removeItem(at: ImportedMovie.staging)
        trim()
    }

    func trim() {
        let pinned = Set(index.work?.items.compactMap { $0.result?.id } ?? [])
        let retained = Array(index.recent.prefix(50))
        var groups = Set<UUID>()
        var total: Int64 = 0
        for result in retained {
            let group = result.groupID ?? result.id
            if groups.count < 5 { groups.insert(group) }
            if pinned.contains(result.id) || (groups.contains(group) && Date.now.timeIntervalSince(result.date) < retention
                    && total + result.output.bytes <= 2_000_000_000) {
                if url(result) != nil { total += result.output.bytes }
            } else {
                try? files.removeItem(at: output(result.id))
            }
        }
        let keep = Set(retained.map(\.id)).union(pinned)
        let contents = (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for url in contents where url.pathExtension == "mp4" {
            if let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent), !keep.contains(id) {
                try? files.removeItem(at: url)
            }
        }
        try? commit { index in
            index.recent = retained.map { result in
                var entry = result
                entry.available = url(result) != nil
                return entry
            }
        }
    }
}
