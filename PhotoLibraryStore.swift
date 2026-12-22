//
//  PhotoLibraryStore.swift
//  Optimo
//

import AVFoundation
import Foundation
import ImageIO
import Photos
import UIKit

@Observable
final class PhotoLibraryStore {
    private(set) var authorizationStatus: PHAuthorizationStatus
    private(set) var assets: [PHAsset] = []
    private(set) var isLoading = false
    private(set) var areFileSizesReady = false

    var hasAccess: Bool {
        authorizationStatus == .authorized || authorizationStatus == .limited
    }

    var photoCount: Int { photos.count }
    var videoCount: Int { videos.count }

    var photos: [PHAsset] {
        assets.filter { $0.mediaType == .image }
    }

    var videos: [PHAsset] {
        assets.filter { $0.mediaType == .video }
    }

    private let imageManager = PHCachingImageManager()
    private let changeObserver = PhotoLibraryChangeObserver()
    private var observationTask: Task<Void, Never>?
    private var reloadGeneration = 0
    private var fileSizeCache: [String: Int] = [:]
    private var isLoadingFileSizes = false

    init() {
        authorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        PHPhotoLibrary.shared().register(changeObserver)
        startObservingLibraryChanges()
        reloadIfAuthorized()
    }

    deinit {
        observationTask?.cancel()
        PHPhotoLibrary.shared().unregisterChangeObserver(changeObserver)
    }

    func requestAccess() async {
        authorizationStatus = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        reloadIfAuthorized()
    }

    func refreshAuthorization() {
        authorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        reloadIfAuthorized()
    }

    func cachedFileSize(for asset: PHAsset) -> Int? {
        fileSizeCache[asset.localIdentifier]
    }

    func formattedFileSize(for asset: PHAsset) async -> String? {
        if let cached = fileSizeCache[asset.localIdentifier] {
            return Self.formatBytes(cached)
        }

        let size = await Self.fileSize(for: asset)
        guard let size else { return nil }
        fileSizeCache[asset.localIdentifier] = size
        return Self.formatBytes(size)
    }

    func formattedTotalFileSize(for assets: [PHAsset]) async -> String {
        var total = 0
        for asset in assets {
            if let cached = fileSizeCache[asset.localIdentifier] {
                total += cached
            } else if let size = await Self.fileSize(for: asset) {
                fileSizeCache[asset.localIdentifier] = size
                total += size
            }
        }
        return Self.formatBytes(total)
    }

    func loadFileSizesIfNeeded() async {
        guard hasAccess, !assets.isEmpty else {
            areFileSizesReady = true
            return
        }
        if areFileSizesReady { return }
        if isLoadingFileSizes {
            while isLoadingFileSizes {
                try? await Task.sleep(for: .milliseconds(50))
            }
            return
        }

        isLoadingFileSizes = true
        defer { isLoadingFileSizes = false }

        let assetsToMeasure = assets
        let generation = reloadGeneration
        let measured = await Self.measureFileSizes(for: assetsToMeasure)
        guard generation == reloadGeneration else { return }

        for (identifier, size) in measured {
            fileSizeCache[identifier] = size
        }
        areFileSizesReady = true
    }

    func fullImage(for asset: PHAsset) async -> UIImage? {
        if let image = await requestThumbnail(
            for: asset,
            size: PHImageManagerMaximumSize,
            deliveryMode: .highQualityFormat,
            contentMode: .aspectFit
        ) {
            return image
        }
        return await requestThumbnailFromImageData(for: asset, size: CGSize(width: 2048, height: 2048))
    }

    func playerItem(for asset: PHAsset) async -> AVPlayerItem? {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .automatic

        return await withCheckedContinuation { continuation in
            let resumeOnce = ResumeOnce()
            imageManager.requestPlayerItem(forVideo: asset, options: options) { item, _ in
                resumeOnce.run {
                    continuation.resume(returning: item)
                }
            }
        }
    }

    func shareItems(for asset: PHAsset) async -> [Any] {
        if asset.mediaType == .video, let url = await exportVideo(for: asset) {
            return [url]
        }
        if let image = await fullImage(for: asset) {
            return [image]
        }
        return []
    }

    private func exportVideo(for asset: PHAsset) async -> URL? {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = resources.first(where: { $0.type == .fullSizeVideo || $0.type == .video }) else {
            return nil
        }

        let fileExtension = ((resource.filename ?? "video.mov") as NSString).pathExtension
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(fileExtension.isEmpty ? "mov" : fileExtension)

        do {
            try await PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: nil)
            return url
        } catch {
            return nil
        }
    }

    func deleteAssets(_ assets: [PHAsset]) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(assets as NSArray)
        }
    }

    func thumbnail(for asset: PHAsset, size: CGSize) async -> UIImage? {
        if let image = await requestThumbnail(for: asset, size: size, deliveryMode: .highQualityFormat) {
            return image
        }
        if let image = await requestThumbnail(for: asset, size: size, deliveryMode: .fastFormat) {
            return image
        }
        return await requestThumbnailFromImageData(for: asset, size: size)
    }

    private func requestThumbnail(
        for asset: PHAsset,
        size: CGSize,
        deliveryMode: PHImageRequestOptionsDeliveryMode,
        contentMode: PHImageContentMode = .aspectFill
    ) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = deliveryMode
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false
        options.version = .current

        return await withCheckedContinuation { continuation in
            let resumeOnce = ResumeOnce()
            imageManager.requestImage(
                for: asset,
                targetSize: size,
                contentMode: contentMode,
                options: options
            ) { image, info in
                let cancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false

                if cancelled {
                    resumeOnce.run {
                        continuation.resume(returning: nil)
                    }
                    return
                }

                if degraded, image != nil, deliveryMode == .opportunistic {
                    return
                }

                resumeOnce.run {
                    continuation.resume(returning: image)
                }
            }
        }
    }

    private func requestThumbnailFromImageData(for asset: PHAsset, size: CGSize) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        options.version = .current

        let data: Data? = await withCheckedContinuation { continuation in
            let resumeOnce = ResumeOnce()
            imageManager.requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                resumeOnce.run {
                    continuation.resume(returning: data)
                }
            }
        }

        guard let data else { return nil }
        return Self.downsample(data: data, maxPixelSize: max(size.width, size.height))
    }

    nonisolated private static func downsample(data: Data, maxPixelSize: CGFloat) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }

        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(maxPixelSize, 1)
        ] as CFDictionary

        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private func startObservingLibraryChanges() {
        observationTask = Task { [weak self] in
            guard let changes = self?.changeObserver.changes else { return }
            for await _ in changes {
                self?.reloadIfAuthorized()
            }
        }
    }

    private func reloadIfAuthorized() {
        guard hasAccess else {
            assets = []
            fileSizeCache.removeAll()
            areFileSizesReady = false
            isLoading = false
            return
        }

        isLoading = assets.isEmpty
        reloadGeneration += 1
        let generation = reloadGeneration

        Task {
            let fetched = await Self.fetchAssets()
            guard generation == reloadGeneration else { return }
            assets = fetched
            fileSizeCache.removeAll(keepingCapacity: true)
            areFileSizesReady = false
            isLoading = false
            await loadFileSizesIfNeeded()
        }
    }

    nonisolated private static func measureFileSizes(for assets: [PHAsset]) async -> [String: Int] {
        await withTaskGroup(of: (String, Int?).self, returning: [String: Int].self) { group in
            let maxConcurrent = 8
            var iterator = assets.makeIterator()
            var measured: [String: Int] = [:]

            func enqueueNext() {
                guard let asset = iterator.next() else { return }
                group.addTask {
                    (asset.localIdentifier, await Self.fileSize(for: asset))
                }
            }

            for _ in 0..<min(maxConcurrent, assets.count) {
                enqueueNext()
            }

            for await (identifier, size) in group {
                if let size {
                    measured[identifier] = size
                }
                enqueueNext()
            }

            return measured
        }
    }

    nonisolated private static func fileSize(for asset: PHAsset) async -> Int? {
        await Task.detached(priority: .utility) {
            let resources = PHAssetResource.assetResources(for: asset)
            var total = 0

            if asset.mediaType == .video {
                total += primarySize(in: resources, types: [.fullSizeVideo, .video]) ?? 0
            } else {
                total += primarySize(in: resources, types: [.fullSizePhoto, .photo]) ?? 0
                if asset.mediaSubtypes.contains(.photoLive) {
                    total += primarySize(in: resources, types: [.fullSizePairedVideo, .pairedVideo]) ?? 0
                }
            }

            return total > 0 ? total : nil
        }.value
    }

    nonisolated private static func primarySize(
        in resources: [PHAssetResource],
        types: [PHAssetResourceType]
    ) -> Int? {
        for type in types {
            if let size = resources.first(where: { $0.type == type })?.dataSize, size > 0 {
                return size
            }
        }
        return nil
    }

    nonisolated private static func formatBytes(_ size: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    nonisolated private static func fetchAssets() async -> [PHAsset] {
        await Task.detached(priority: .userInitiated) {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.predicate = NSPredicate(
                format: "mediaType == %d || mediaType == %d",
                PHAssetMediaType.image.rawValue,
                PHAssetMediaType.video.rawValue
            )

            let collections = PHAssetCollection.fetchAssetCollections(
                with: .smartAlbum,
                subtype: .smartAlbumUserLibrary,
                options: nil
            )

            let result: PHFetchResult<PHAsset>
            if let library = collections.firstObject {
                result = PHAsset.fetchAssets(in: library, options: options)
            } else {
                result = PHAsset.fetchAssets(with: options)
            }

            var fetched: [PHAsset] = []
            fetched.reserveCapacity(result.count)
            result.enumerateObjects { asset, _, _ in
                fetched.append(asset)
            }
            return fetched
        }.value
    }
}

nonisolated private final class PhotoLibraryChangeObserver: NSObject, PHPhotoLibraryChangeObserver, @unchecked Sendable {
    let changes: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation

    override init() {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self)
        self.changes = stream
        self.continuation = continuation
        super.init()
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        continuation.yield()
    }
}

nonisolated private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var didResume = false

    func run(_ action: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard !didResume else { return }
        didResume = true
        action()
    }
}
