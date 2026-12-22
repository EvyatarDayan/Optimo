//
//  AnalyzeStore.swift
//  Optimo
//

import Foundation
import Photos

enum SimilarMediaKind: String, Identifiable {
    case photos
    case videos

    var id: String { rawValue }

    var title: String {
        switch self {
        case .photos: "Similar Photos"
        case .videos: "Similar Videos"
        }
    }
}

@Observable
final class AnalyzeStore {
    private(set) var photoGroups: [SimilarGroup] = []
    private(set) var videoGroups: [SimilarGroup] = []
    private(set) var isScanningPhotos = false
    private(set) var isScanningVideos = false
    private(set) var photoProgress = ScanProgress()
    private(set) var videoProgress = ScanProgress()
    private(set) var didScanPhotos = false
    private(set) var didScanVideos = false

    private var photoScanTask: Task<Void, Never>?
    private var videoScanTask: Task<Void, Never>?
    private var libraryAssetIDs: Set<String> = []
    private var scannedPhotoLevel: SimilarityLevel?
    private var scannedVideoLevel: SimilarityLevel?

    func resetIfLibraryChanged(_ assets: [PHAsset]) {
        let currentIDs = Set(assets.map(\.localIdentifier))
        guard currentIDs != libraryAssetIDs else { return }

        let previousIDs = libraryAssetIDs
        libraryAssetIDs = currentIDs

        guard !previousIDs.isEmpty else { return }

        if currentIDs.isSubset(of: previousIDs) {
            removeDeletedAssets(previousIDs.subtracting(currentIDs))
            return
        }

        cancelScans()
        photoGroups = []
        videoGroups = []
        didScanPhotos = false
        didScanVideos = false
        scannedPhotoLevel = nil
        scannedVideoLevel = nil
        photoProgress = ScanProgress()
        videoProgress = ScanProgress()
    }

    func scanPhotosIfNeeded(using store: PhotoLibraryStore, level: SimilarityLevel) async {
        await waitForLibrary(store)
        resetIfLibraryChanged(store.assets)
        if let photoScanTask {
            await photoScanTask.value
            if didScanPhotos, scannedPhotoLevel == level { return }
        }
        guard !didScanPhotos || scannedPhotoLevel != level else { return }
        let task = Task { await scanPhotos(using: store, level: level) }
        photoScanTask = task
        await task.value
        photoScanTask = nil
    }

    func scanVideosIfNeeded(using store: PhotoLibraryStore, level: SimilarityLevel) async {
        await waitForLibrary(store)
        resetIfLibraryChanged(store.assets)
        if let videoScanTask {
            await videoScanTask.value
            if didScanVideos, scannedVideoLevel == level { return }
        }
        guard !didScanVideos || scannedVideoLevel != level else { return }
        let task = Task { await scanVideos(using: store, level: level) }
        videoScanTask = task
        await task.value
        videoScanTask = nil
    }

    func rescanPhotos(using store: PhotoLibraryStore, level: SimilarityLevel) async {
        photoScanTask?.cancel()
        photoScanTask = nil
        didScanPhotos = false
        scannedPhotoLevel = nil
        photoGroups = []
        await scanPhotosIfNeeded(using: store, level: level)
    }

    func rescanVideos(using store: PhotoLibraryStore, level: SimilarityLevel) async {
        videoScanTask?.cancel()
        videoScanTask = nil
        didScanVideos = false
        scannedVideoLevel = nil
        videoGroups = []
        await scanVideosIfNeeded(using: store, level: level)
    }

    func invalidateScan(for kind: SimilarMediaKind) {
        switch kind {
        case .photos:
            photoScanTask?.cancel()
            photoScanTask = nil
            isScanningPhotos = false
            photoGroups = []
            didScanPhotos = false
            scannedPhotoLevel = nil
            photoProgress = ScanProgress()
        case .videos:
            videoScanTask?.cancel()
            videoScanTask = nil
            isScanningVideos = false
            videoGroups = []
            didScanVideos = false
            scannedVideoLevel = nil
            videoProgress = ScanProgress()
        }
    }

    func removeDeletedAssets(_ identifiers: Set<String>) {
        photoGroups = trimmed(photoGroups, removing: identifiers)
        videoGroups = trimmed(videoGroups, removing: identifiers)
    }

    func setKeeper(_ identifier: String, in groupID: String, kind: SimilarMediaKind) {
        switch kind {
        case .photos:
            photoGroups = updatedKeeper(identifier, in: groupID, groups: photoGroups)
        case .videos:
            videoGroups = updatedKeeper(identifier, in: groupID, groups: videoGroups)
        }
    }

    func reclaimableCount(for kind: SimilarMediaKind) -> Int {
        groups(for: kind).reduce(0) { $0 + max($1.assets.count - 1, 0) }
    }

    func groups(for kind: SimilarMediaKind) -> [SimilarGroup] {
        switch kind {
        case .photos: photoGroups
        case .videos: videoGroups
        }
    }

    func isScanning(_ kind: SimilarMediaKind) -> Bool {
        switch kind {
        case .photos: isScanningPhotos
        case .videos: isScanningVideos
        }
    }

    func progress(for kind: SimilarMediaKind) -> ScanProgress {
        switch kind {
        case .photos: photoProgress
        case .videos: videoProgress
        }
    }

    func didScan(_ kind: SimilarMediaKind) -> Bool {
        switch kind {
        case .photos: didScanPhotos
        case .videos: didScanVideos
        }
    }

    private func scanPhotos(using store: PhotoLibraryStore, level: SimilarityLevel) async {
        await store.loadFileSizesIfNeeded()
        let assets = store.photos
        isScanningPhotos = true
        photoProgress = ScanProgress(completed: 0, total: assets.count)
        defer { isScanningPhotos = false }

        let sizes = sizeMap(for: assets, store: store)
        let progressRelay = ScanProgressRelay { [weak self] completed, total in
            self?.photoProgress = ScanProgress(completed: completed, total: total)
        }
        let groups = await Task.detached(priority: .userInitiated) {
            await SimilarityAnalyzer.scanPhotos(assets, fileSizes: sizes, level: level) { completed, total in
                progressRelay.update(completed: completed, total: total)
            }
        }.value

        guard !Task.isCancelled else { return }
        photoGroups = groups
        didScanPhotos = true
        scannedPhotoLevel = level
        photoProgress = ScanProgress(completed: assets.count, total: assets.count)
    }

    private func scanVideos(using store: PhotoLibraryStore, level: SimilarityLevel) async {
        await store.loadFileSizesIfNeeded()
        let assets = store.videos
        isScanningVideos = true
        videoProgress = ScanProgress(completed: 0, total: assets.count)
        defer { isScanningVideos = false }

        let sizes = sizeMap(for: assets, store: store)
        let progressRelay = ScanProgressRelay { [weak self] completed, total in
            self?.videoProgress = ScanProgress(completed: completed, total: total)
        }
        let groups = await Task.detached(priority: .userInitiated) {
            await SimilarityAnalyzer.scanVideos(assets, fileSizes: sizes, level: level) { completed, total in
                progressRelay.update(completed: completed, total: total)
            }
        }.value

        guard !Task.isCancelled else { return }
        videoGroups = groups
        didScanVideos = true
        scannedVideoLevel = level
        videoProgress = ScanProgress(completed: assets.count, total: assets.count)
    }

    private func sizeMap(for assets: [PHAsset], store: PhotoLibraryStore) -> [String: Int] {
        var sizes: [String: Int] = [:]
        for asset in assets {
            if let size = store.cachedFileSize(for: asset) {
                sizes[asset.localIdentifier] = size
            }
        }
        return sizes
    }

    private func trimmed(_ groups: [SimilarGroup], removing identifiers: Set<String>) -> [SimilarGroup] {
        groups.compactMap { group in
            var next = group
            next.assets.removeAll { identifiers.contains($0.localIdentifier) }
            guard next.assets.count > 1 else { return nil }
            if identifiers.contains(next.keeperID) || !next.assets.contains(where: { $0.localIdentifier == next.keeperID }) {
                next.keeperID = next.assets[0].localIdentifier
            }
            return next
        }
    }

    private func updatedKeeper(_ identifier: String, in groupID: String, groups: [SimilarGroup]) -> [SimilarGroup] {
        groups.map { group in
            guard group.id == groupID, group.assets.contains(where: { $0.localIdentifier == identifier }) else {
                return group
            }
            var next = group
            next.keeperID = identifier
            return next
        }
    }

    private func waitForLibrary(_ store: PhotoLibraryStore) async {
        while store.isLoading {
            try? await Task.sleep(for: .milliseconds(80))
        }
    }

    private func cancelScans() {
        photoScanTask?.cancel()
        videoScanTask?.cancel()
        isScanningPhotos = false
        isScanningVideos = false
    }
}

struct ScanProgress: Equatable {
    var completed = 0
    var total = 0

    var fraction: Double {
        guard total > 0 else { return 0 }
        return Double(completed) / Double(total)
    }
}

nonisolated private final class ScanProgressRelay: @unchecked Sendable {
    private let handler: @MainActor (Int, Int) -> Void

    init(handler: @escaping @MainActor (Int, Int) -> Void) {
        self.handler = handler
    }

    func update(completed: Int, total: Int) {
        Task { @MainActor in
            handler(completed, total)
        }
    }
}
