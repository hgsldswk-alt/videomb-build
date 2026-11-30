
import Foundation
import PhotosUI
import SwiftUI
import UIKit

@MainActor
final class VideoModel: ObservableObject {
    enum Screen: Hashable { case home, work, result, batch, settings, rule }
    enum Input {
        case photo(PhotosPickerItem), file(URL), fixture(Int)

        var name: String {
            switch self {
            case .file(let url): return url.lastPathComponent
            case .photo: return L.t("home.video")
            case .fixture(let index): return "Sample-\(index).mp4"
            }
        }
    }

    @Published var screen: Screen = .home
    @Published private(set) var preferences: Preferences
    @Published private(set) var recent: [VideoResult] = []
    @Published private(set) var exports = ExportLedger()
    @Published private(set) var session: WorkSession?
    @Published var focused: VideoResult?
    @Published var banner: String?
    @Published var share: ShareRequest?
    @Published var sharesheetOpen = false
    @Published private(set) var saving = false
    @Published private(set) var stage: Stage = .reading
    @Published private(set) var progress = 0.0
    @Published private(set) var position = 0
    @Published private(set) var running = false
    @Published private(set) var stopping = false

    private let store: VideoStore
    private var task: Task<Void, Never>?
    private var runID: UUID?
    private var queuedTarget = false
    private var skipRequested: UUID?
    private var cancelCurrent: (() -> Void)?
    private var inputs: [UUID: Input] = [:]
    private var focusedFrom: Screen = .home
    private var ruleFrom: Screen = .settings

    init() {
        let store = VideoStore()
        self.store = store
        var restoredPreferences = store.preferences
        let previousLimit = restoredPreferences.lastSuccessfulLimit ?? .standard
        if restoredPreferences.limit != previousLimit { restoredPreferences.currentRuleName = "" }
        restoredPreferences.limit = previousLimit
        preferences = restoredPreferences
        recent = store.recent
        exports = store.exports
        session = store.work
        if var restored = session {
            if restored.pending || restored.items.contains(where: { $0.result?.met != true }) {
                if restored.pending {
                    for index in restored.items.indices where restored.items[index].result == nil {
                        restored.items[index].issue = .interrupted
                    }
                }
                restored.pending = false
                preferences.limit = restored.limit
                try? store.update(restored)
                session = restored
                if restored.batch { screen = .batch }
                else if let result = restored.items.first?.result { focused = result; screen = .result }
                else { screen = .work }
            } else {
                do { try store.update(nil as WorkSession?); store.discard(restored.id); session = nil }
                catch { banner = VideoIssue.space.message }
                store.trim()
                recent = store.recent
            }
        }
    }

    var current: SizeLimit { preferences.limit }
    var ready: [VideoResult] { session?.items.compactMap(\.result).filter { $0.met && url($0) != nil } ?? [] }
    var failures: Int { session?.items.filter { $0.result?.met != true }.count ?? 0 }
    var ruleLimit: SizeLimit { ruleFrom == .result ? focused?.limit ?? current : current }
    var missingCount: Int {
        guard let session else { return 0 }
        return session.items.filter {
            $0.result?.met != true && store.source($0, session: session.id) == nil && inputs[$0.id] == nil
        }.count
    }
    var issue: VideoIssue? { session?.items.first?.issue }
    var canRetarget: Bool {
        session?.items.count == 1 && session?.items.first.map { item in
            guard let id = session?.id else { return false }
            return store.source(item, session: id) != nil || inputs[item.id] != nil
        } == true
    }

    func start(_ selection: [Input], batch: Bool) {
        guard !selection.isEmpty, !running, !saving else { return }
        let old = session?.id
        let limited = Array(selection.prefix(SizeLimit.batchLimit))
        let items = limited.map { WorkItem(name: $0.name) }
        let new = WorkSession(id: UUID(), limit: current, policy: preferences.policy, batch: batch,
                              items: items, pending: true)
        do {
            _ = try store.prepare(new.id)
            try store.update(new)
            session = new
            inputs = Dictionary(uniqueKeysWithValues: zip(items.map(\.id), limited))
            if let old { store.discard(old) }
            store.trim()
            recent = store.recent
            run(items.map(\.id))
        } catch {
            store.discard(new.id)
            banner = VideoIssue.space.message
        }
    }

    func setTarget(_ limit: SizeLimit, name: String = "") {
        let changed = limit != current
        guard updatePreferences({ $0.limit = limit; $0.currentRuleName = name }) else { return }
        guard changed && canRetarget else { return }
        if running {
            queuedTarget = true
            stopping = true
            task?.cancel()
        } else {
            retry(failedOnly: false)
        }
    }

    func updatePolicy(_ policy: EncodingPolicy) { _ = updatePreferences { $0.policy = policy } }

    func nameRule(_ form: String) {
        let name = String(form.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !name.isEmpty else { return }
        _ = updatePreferences {
            $0.currentRuleName = name
            $0.rules.removeAll { $0.name == name }
            $0.rules.append(NamedRule(name: name, limit: $0.limit))
        }
    }

    func deleteRule(_ rule: NamedRule) { _ = updatePreferences { $0.rules.removeAll { $0.id == rule.id } } }

    @discardableResult
    private func updatePreferences(_ change: (inout Preferences) -> Void) -> Bool {
        var next = preferences
        change(&next)
        do { try store.update(next); preferences = next; return true }
        catch { banner = VideoIssue.space.message; return false }
    }

    func retry(failedOnly: Bool = true, mute: Bool = false, compatible: Bool = false) {
        guard !running, !saving, var work = session else { return }
        let ids = work.items.filter { !failedOnly || $0.result?.met != true }.filter {
            store.source($0, session: work.id) != nil || inputs[$0.id] != nil
        }.map(\.id)
        guard !ids.isEmpty else { banner = L.t("work.reselectHint"); return }
        if !failedOnly || !work.batch { work.limit = current }
        work.policy = preferences.policy
        work.policy.mute = mute
        if compatible { work.policy.compatibility = true; work.policy.preserveHDR = false }
        session = work
        run(ids)
    }

    func replaceMissing(_ selection: [Input]) {
        guard let session, !running, !saving else { return }
        let missing = session.items.filter {
            $0.result?.met != true && store.source($0, session: session.id) == nil && inputs[$0.id] == nil
        }
        for (item, input) in zip(missing, selection) { inputs[item.id] = input }
        retry()
    }

    func cancel() {
        guard running else { return }
        queuedTarget = false
        stopping = true
        task?.cancel()
    }

    func skip() {
        guard running, !stopping, let work = session, work.batch,
              work.items.indices.contains(position - 1), let cancelCurrent else { return }
        skipRequested = work.items[position - 1].id
        cancelCurrent()
    }

    private func run(_ ids: [UUID]) {
        guard var work = session else { return }
        work.pending = true
        do { try store.update(work) }
        catch { banner = VideoIssue.space.message; return }
        session = work
        banner = nil
        running = true
        stopping = false
        stage = .reading
        progress = 0
        position = 1
        screen = .work
        focused = nil
        let runID = UUID()
        self.runID = runID
        task = Task { await process(ids, sessionID: work.id, runID: runID) }
    }

    private func process(_ ids: [UUID], sessionID: UUID, runID: UUID) async {
        guard var work = session, work.id == sessionID else { return }
        var completed = Set<UUID>()
        for id in ids {
            if Task.isCancelled { break }
            guard let index = work.items.firstIndex(where: { $0.id == id }) else { continue }
            position = index + 1
            stage = .reading
            progress = 0
            skipRequested = nil
            defer { cancelCurrent = nil }
            do {
                let folder = try store.prepare(work.id)
                let source: URL
                if let existing = store.source(work.items[index], session: work.id) {
                    source = existing
                } else {
                    guard let input = inputs[id] else { throw VideoIssue.interrupted }
                    let importer = Task { try await importMovie(input, into: folder, id: id) }
                    cancelCurrent = { importer.cancel() }
                    let imported = try await withTaskCancellationHandler {
                        try await importer.value
                    } onCancel: { importer.cancel() }
                    source = imported.url
                    work.items[index].name = imported.name
                    work.items[index].file = imported.url.lastPathComponent
                    try store.update(work)
                    session = work
                    inputs[id] = nil
                }
                let limit = work.limit
                let policy = work.policy
                let name = work.items[index].name
                let worker = Task.detached(priority: .userInitiated) { [weak self] in
                    try await Compressor.compress(source, directory: folder, name: name, limit: limit, policy: policy) {
                        [weak self] step, value in await self?.update(step, value: value, runID: runID)
                    }
                }
                cancelCurrent = { worker.cancel() }
                let (verifiedResult, candidate) = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: { worker.cancel() }
                defer { try? FileManager.default.removeItem(at: candidate) }
                try Task.checkCancellation()
                if skipRequested == id { throw VideoIssue.cancelled }
                let previous = work.items[index]
                var result = verifiedResult
                result.groupID = work.id
                work.items[index].result = result
                work.items[index].issue = nil
                do { try store.record(result, candidate: candidate, work: work) }
                catch { work.items[index] = previous; throw VideoIssue.space }
                if result.met {
                    preferences.lastSuccessfulLimit = result.limit
                    exports = store.exports
                }
                recent = store.recent
                completed.insert(id)
            } catch {
                let skipped = skipRequested == id && !Task.isCancelled
                let currentIssue = (skipped || Task.isCancelled) ? VideoIssue.cancelled : (error as? VideoIssue ?? .encode)
                work.items[index].issue = currentIssue
                work.items[index].result = nil
                completed.insert(id)
                try? store.update(work)
                if !skipped && [.thermal, .space, .interrupted, .cancelled].contains(currentIssue) { break }
            }
            session = work
        }
        for index in work.items.indices where ids.contains(work.items[index].id) && !completed.contains(work.items[index].id) {
            work.items[index].issue = Task.isCancelled ? .cancelled : .interrupted
            work.items[index].result = nil
        }
        work.pending = false
        do { try store.update(work) }
        catch { banner = VideoIssue.space.message }
        session = work
        running = false
        stopping = false
        task = nil
        self.runID = nil
        if queuedTarget {
            queuedTarget = false
            retry(failedOnly: false)
            return
        }
        if work.batch { screen = .batch }
        else if let result = work.items.first?.result {
            focused = result
            focusedFrom = .home
            screen = .result
        }
    }

    private func update(_ step: Stage, value: Double, runID: UUID) {
        guard running, !stopping, self.runID == runID, skipRequested == nil else { return }
        stage = step
        progress = value
    }

    private func importMovie(_ input: Input, into folder: URL, id: UUID) async throws -> ImportedMovie {
        switch input {
        case .photo(let item):
            let movie = try await PhotoTransfer().load(item) { [weak self] value in self?.progress = value }
            defer { try? FileManager.default.removeItem(at: movie.url) }
            try Task.checkCancellation()
            let destination = folder.appendingPathComponent(id.uuidString).appendingPathExtension(movie.url.pathExtension)
            try FileManager.default.moveItem(at: movie.url, to: destination)
            return ImportedMovie(url: destination, name: movie.name)
        case .fixture(let index):
            guard index >= 0 else { throw VideoIssue.invalid }
            let destination = folder.appendingPathComponent(id.uuidString + ".mp4")
            let worker = Task.detached { try await FixtureVideo.write(to: destination, variant: index) }
            try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            return ImportedMovie(url: destination, name: input.name)
        case .file(let url):
            let destination = folder.appendingPathComponent(id.uuidString).appendingPathExtension(url.pathExtension)
            let worker = Task.detached { try await FileImport.copy(url, to: destination) }
            try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            return ImportedMovie(url: destination, name: input.name)
        }
    }

    func open(_ result: VideoResult, from screen: Screen) {
        focusedFrom = screen
        focused = result
        self.screen = .result
        banner = nil
    }

    func back() {
        banner = nil
        switch screen {
        case .result: screen = focusedFrom
        case .rule: screen = ruleFrom
        default: screen = .home
        }
    }

    func openRule(from screen: Screen) {
        ruleFrom = screen
        self.screen = .rule
    }

    func url(_ result: VideoResult) -> URL? { store.url(result) }

    func original(_ result: VideoResult) -> URL? {
        guard let work = session, let item = work.items.first(where: { $0.result?.id == result.id }) else { return nil }
        return store.source(item, session: work.id)
    }

    func clearHistory() {
        do { try store.clearHistory(); recent = store.recent; banner = L.t("settings.cleared") }
        catch { banner = VideoIssue.space.message }
    }

    func shareFiles(_ results: [VideoResult]) {
        let delivered = results.filter { $0.met && url($0) != nil }
        let files = delivered.compactMap(url)
        guard !files.isEmpty, !saving else { return }
        if Launch.seeded { banner = L.t("export.requested"); return }
        showShare(ShareRequest(items: files) { [weak self] completed in
            if completed { self?.recordExports(delivered) }
        })
    }

    func showShare(_ request: ShareRequest) {
        sharesheetOpen = true
        share = request
    }

    func saveFiles(_ results: [VideoResult]) {
        let delivered = results.filter { $0.met && url($0) != nil }
        let files = delivered.compactMap(url)
        guard !files.isEmpty, !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do { try await PhotoExport.save(files); recordExports(delivered); banner = L.t("export.saved") }
            catch { banner = VideoIssue.photos.message }
        }
    }

    private func recordExports(_ results: [VideoResult]) {
        do { try store.recordExports(results); exports = store.exports }
        catch { banner = VideoIssue.space.message }
    }

    func reviewIfEligible(_ request: () -> Void) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        guard !Launch.seeded, screen == .home, !running, !saving, !sharesheetOpen, banner == nil,
              UIApplication.shared.applicationState == .active, exports.mayReview(version: version) else { return }
        do { try store.markReviewed(version); exports = store.exports; request() }
        catch { return }
    }
}

enum FileImport {
    static func copy(_ source: URL, to destination: URL) async throws {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        try await withTaskCancellationHandler {
            try coordinate(source, to: destination, using: coordinator)
        } onCancel: {
            coordinator.cancel()
        }
    }

    private static func coordinate(_ source: URL, to destination: URL, using coordinator: NSFileCoordinator) throws {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var failure: Error?
        coordinator.coordinate(readingItemAt: source, options: [], error: &coordinationError) { url in
            do { try Compressor.copySource(url, to: destination) }
            catch { failure = error }
        }
        if Task.isCancelled || failure != nil || coordinationError != nil {
            let error = failure ?? coordinationError
            try? FileManager.default.removeItem(at: destination)
            try Task.checkCancellation()
            throw (error as? VideoIssue) ?? .cloud
        }
        guard FileManager.default.fileExists(atPath: destination.path) else { throw VideoIssue.cloud }
    }
}
