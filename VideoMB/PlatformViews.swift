
import CoreTransferable
import Foundation
import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ImportedMovie: Transferable, Sendable {
    let url: URL
    let name: String

    static let staging = FileManager.default.temporaryDirectory.appendingPathComponent("VideoMBImports", isDirectory: true)

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { file in
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            let url = staging.appendingPathComponent(UUID().uuidString).appendingPathExtension(file.file.pathExtension)
            do {
                try Compressor.copySource(file.file, to: url)
                return ImportedMovie(url: url, name: file.file.lastPathComponent)
            } catch {
                try? FileManager.default.removeItem(at: url)
                throw error
            }
        }
    }
}

@MainActor
final class PhotoTransfer {
    private var continuation: CheckedContinuation<ImportedMovie, Error>?
    private var progress: Progress?

    func load(_ item: PhotosPickerItem, update: @escaping (Double) -> Void) async throws -> ImportedMovie {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(throwing: CancellationError()); return }
                self.continuation = continuation
                progress = item.loadTransferable(type: ImportedMovie.self) { result in
                    Task { @MainActor in self.finish(result) }
                }
                Task { @MainActor [weak self] in
                    while let progress = self?.progress {
                        update(progress.fractionCompleted)
                        try? await Task.sleep(for: .milliseconds(120))
                    }
                }
            }
        } onCancel: {
            Task { @MainActor in self.cancel() }
        }
    }

    private func cancel() {
        progress?.cancel()
        finish(.failure(CancellationError()))
    }

    private func finish(_ result: Result<ImportedMovie?, Error>) {
        guard let continuation else {
            if case .success(let movie?) = result { try? FileManager.default.removeItem(at: movie.url) }
            return
        }
        self.continuation = nil
        progress = nil
        switch result {
        case .success(let movie?): continuation.resume(returning: movie)
        case .success(nil): continuation.resume(throwing: VideoIssue.cloud)
        case .failure(let error): continuation.resume(throwing: error as? VideoIssue ?? (error is CancellationError ? .cancelled : .cloud))
        }
    }
}

struct ShareRequest: Identifiable {
    let id = UUID()
    let items: [Any]
    var completion: (Bool) -> Void = { _ in }
}

struct ActivityView: UIViewControllerRepresentable {
    let request: ShareRequest

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: request.items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in
            Task { @MainActor in request.completion(completed) }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

enum PhotoExport {
    static func save(_ files: [URL]) async throws {
        guard [PHAuthorizationStatus.authorized, .limited].contains(await PHPhotoLibrary.requestAuthorization(for: .addOnly)) else {
            throw VideoIssue.photos
        }
        try await PHPhotoLibrary.shared().performChanges {
            for url in files {
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
            }
        }
    }
}
