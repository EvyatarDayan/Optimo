//
//  SimilarityAnalyzer.swift
//  Optimo
//

import AVFoundation
import Foundation
import Photos
import UIKit
import Vision

nonisolated enum SimilarityAnalyzer {
    static let thumbnailSize = CGSize(width: 320, height: 320)

    static func scanPhotos(
        _ assets: [PHAsset],
        fileSizes: [String: Int],
        level: SimilarityLevel,
        progress: @escaping @Sendable (Int, Int) -> Void
    ) async -> [SimilarGroup] {
        let fingerprints = await fingerprints(for: assets, progress: progress)
        guard !Task.isCancelled else { return [] }

        progress(assets.count, assets.count)
        let printed = fingerprints.filter { $0.print != nil }
        let useVision = printed.count >= max(fingerprints.count / 2, 1) && !visionPrintsCollapsed(printed)

        var union = UnionFind(count: fingerprints.count)
        unionExactAndBurstMatches(fingerprints, fileSizes: fileSizes, union: &union)
        unionNearMatches(fingerprints, union: &union, maxTimeGap: 6 * 60 * 60, useVision: useVision, level: level)

        return groups(from: fingerprints, union: union, fileSizes: fileSizes)
    }

    static func scanVideos(
        _ assets: [PHAsset],
        fileSizes: [String: Int],
        level: SimilarityLevel,
        progress: @escaping @Sendable (Int, Int) -> Void
    ) async -> [SimilarGroup] {
        var fingerprints: [MediaFingerprint] = []
        fingerprints.reserveCapacity(assets.count)

        for (index, asset) in assets.enumerated() {
            if Task.isCancelled { return [] }
            let frames = await videoFrames(for: asset)
            let framePrints = frames.compactMap { image -> (hash: UInt64, averageHash: UInt64, color: AverageColor, histogram: [Double], structure: [Double], print: VNFeaturePrintObservation?)? in
                guard let hash = differenceHash(from: image),
                      let averageHash = averageHash(from: image),
                      let color = averageColor(from: image),
                      let histogram = colorHistogram(from: image),
                      let structure = structureSignature(from: image) else { return nil }
                return (hash, averageHash, color, histogram, structure, featurePrint(from: image))
            }
            if let first = framePrints.first {
                fingerprints.append(
                    MediaFingerprint(
                        asset: asset,
                        hash: first.hash,
                        averageHash: first.averageHash,
                        color: first.color,
                        histogram: first.histogram,
                        structure: first.structure,
                        print: first.print,
                        extraHashes: framePrints.map(\.hash),
                        extraAverageHashes: framePrints.map(\.averageHash),
                        extraColors: framePrints.map(\.color),
                        extraHistograms: framePrints.map(\.histogram),
                        extraStructures: framePrints.map(\.structure),
                        extraPrints: framePrints.compactMap(\.print),
                        creationDate: asset.creationDate,
                        duration: asset.duration
                    )
                )
            }
            progress(index + 1, assets.count)
        }

        var union = UnionFind(count: fingerprints.count)
        for i in 0..<fingerprints.count {
            for j in (i + 1)..<fingerprints.count {
                if videosAreSimilar(fingerprints[i], fingerprints[j], fileSizes: fileSizes, level: level) {
                    union.union(i, j)
                }
            }
        }

        return groups(from: fingerprints, union: union, fileSizes: fileSizes)
    }

    private static func fingerprints(
        for assets: [PHAsset],
        progress: @escaping @Sendable (Int, Int) -> Void
    ) async -> [MediaFingerprint] {
        let manager = PHCachingImageManager()
        var fingerprints: [MediaFingerprint] = []
        fingerprints.reserveCapacity(assets.count)
        for (index, asset) in assets.enumerated() {
            if Task.isCancelled { return [] }
            if let image = await thumbnail(for: asset, manager: manager),
               let hash = differenceHash(from: image),
               let color = averageColor(from: image),
               let histogram = colorHistogram(from: image),
               let averageHash = averageHash(from: image),
               let structure = structureSignature(from: image) {
                fingerprints.append(
                    MediaFingerprint(
                        asset: asset,
                        hash: hash,
                        averageHash: averageHash,
                        color: color,
                        histogram: histogram,
                        structure: structure,
                        print: featurePrint(from: image),
                        extraHashes: [],
                        extraAverageHashes: [],
                        extraColors: [],
                        extraHistograms: [],
                        extraStructures: [],
                        extraPrints: [],
                        creationDate: asset.creationDate,
                        duration: 0
                    )
                )
            }
            if index.isMultiple(of: 4) || index == assets.count - 1 {
                progress(index + 1, assets.count)
            }
        }

        return fingerprints
    }

    private static func unionExactAndBurstMatches(
        _ fingerprints: [MediaFingerprint],
        fileSizes: [String: Int],
        union: inout UnionFind
    ) {
        var buckets: [String: [Int]] = [:]
        var bursts: [String: [Int]] = [:]

        for (index, fingerprint) in fingerprints.enumerated() {
            let size = fileSizes[fingerprint.asset.localIdentifier] ?? -1
            let key = "\(fingerprint.asset.pixelWidth)x\(fingerprint.asset.pixelHeight)-\(size)-\(fingerprint.hash)"
            buckets[key, default: []].append(index)

            if let burst = fingerprint.asset.burstIdentifier {
                bursts[burst, default: []].append(index)
            }
        }

        for indices in buckets.values where indices.count > 1 {
            for index in indices.dropFirst() {
                union.union(indices[0], index)
            }
        }

        for indices in bursts.values where indices.count > 1 {
            for index in indices.dropFirst() {
                union.union(indices[0], index)
            }
        }
    }

    private static func unionNearMatches(
        _ fingerprints: [MediaFingerprint],
        union: inout UnionFind,
        maxTimeGap: TimeInterval,
        useVision: Bool,
        level: SimilarityLevel
    ) {
        let order = fingerprints.indices.sorted {
            (fingerprints[$0].creationDate ?? .distantPast) < (fingerprints[$1].creationDate ?? .distantPast)
        }

        var clusterStart = 0
        while clusterStart < order.count {
            var clusterEnd = clusterStart + 1
            while clusterEnd < order.count {
                let previous = fingerprints[order[clusterEnd - 1]].creationDate ?? .distantPast
                let current = fingerprints[order[clusterEnd]].creationDate ?? .distantPast
                if current.timeIntervalSince(previous) > maxTimeGap {
                    break
                }
                clusterEnd += 1
            }

            let cluster = Array(order[clusterStart..<clusterEnd])
            for i in 0..<cluster.count {
                for j in (i + 1)..<cluster.count {
                    if photosAreSimilar(fingerprints[cluster[i]], fingerprints[cluster[j]], useVision: useVision, level: level) {
                        union.union(cluster[i], cluster[j])
                    }
                }
            }

            clusterStart = clusterEnd
        }
    }

    private static func photosAreSimilar(
        _ lhs: MediaFingerprint,
        _ rhs: MediaFingerprint,
        useVision: Bool,
        level: SimilarityLevel
    ) -> Bool {
        let thresholds = level.photoThresholds
        let hashDistance = hamming(lhs.hash, rhs.hash)
        let averageHashDistance = hamming(lhs.averageHash, rhs.averageHash)
        let colorDelta = colorDistance(lhs.color, rhs.color)
        let histogramScore = histogramCorrelation(lhs.histogram, rhs.histogram)
        let structureScore = structureCorrelation(lhs.structure, rhs.structure)

        if hashDistance <= thresholds.nearHash, colorDelta <= thresholds.nearColor, structureScore >= thresholds.nearStructure {
            return true
        }

        if useVision, let visionDistance = visionDistance(lhs.print, rhs.print) {
            if visionDistance <= thresholds.visionDistance, colorDelta <= thresholds.visionColor, structureScore >= thresholds.visionStructure {
                return true
            }
            if visionDistance <= thresholds.visionLooseDistance,
               histogramScore >= thresholds.visionLooseHistogram,
               colorDelta <= thresholds.visionLooseColor,
               structureScore >= thresholds.visionLooseStructure {
                return true
            }
            return false
        }

        if hashDistance <= thresholds.fallbackHash,
           histogramScore >= thresholds.fallbackHistogram,
           colorDelta <= thresholds.fallbackColor,
           structureScore >= thresholds.fallbackStructure {
            return true
        }
        if averageHashDistance <= thresholds.averageHash,
           histogramScore >= thresholds.averageHistogram,
           colorDelta <= thresholds.averageColor,
           structureScore >= thresholds.averageStructure {
            return true
        }
        if let sceneHistogram = thresholds.sceneHistogram,
           histogramScore >= sceneHistogram,
           colorDelta <= thresholds.sceneColor,
           structureScore >= thresholds.sceneStructure {
            return true
        }
        return false
    }

    private static func visionPrintsCollapsed(_ fingerprints: [MediaFingerprint]) -> Bool {
        guard fingerprints.count >= 4 else { return false }

        var checked = 0
        var collapsed = 0
        for i in 0..<min(fingerprints.count, 12) {
            for j in (i + 1)..<min(fingerprints.count, 12) {
                guard hamming(fingerprints[i].hash, fingerprints[j].hash) > 16 else { continue }
                guard let distance = visionDistance(fingerprints[i].print, fingerprints[j].print) else { continue }
                checked += 1
                if distance < 0.05 {
                    collapsed += 1
                }
            }
        }

        return checked >= 6 && collapsed * 2 >= checked
    }

    private static func videosAreSimilar(
        _ lhs: MediaFingerprint,
        _ rhs: MediaFingerprint,
        fileSizes: [String: Int],
        level: SimilarityLevel
    ) -> Bool {
        let thresholds = level.videoThresholds
        let durationDelta = abs(lhs.duration - rhs.duration)
        let durationLimit = max(1.5, 0.08 * max(lhs.duration, rhs.duration))
        guard durationDelta <= durationLimit else { return false }

        let leftSize = fileSizes[lhs.asset.localIdentifier] ?? 0
        let rightSize = fileSizes[rhs.asset.localIdentifier] ?? 0
        if leftSize > 0, leftSize == rightSize, durationDelta <= 0.35, lhs.asset.pixelWidth == rhs.asset.pixelWidth {
            return true
        }

        let pairCount = min(lhs.extraHashes.count, rhs.extraHashes.count)
        guard pairCount > 0 else {
            return photosAreSimilar(lhs, rhs, useVision: lhs.print != nil && rhs.print != nil, level: level)
        }

        var hashTotal = 0
        var colorTotal = 0.0
        var visionTotal: Float = 0
        var visionCount = 0

        for index in 0..<pairCount {
            hashTotal += hamming(lhs.extraHashes[index], rhs.extraHashes[index])
            if index < lhs.extraColors.count, index < rhs.extraColors.count {
                colorTotal += colorDistance(lhs.extraColors[index], rhs.extraColors[index])
            }
            if index < lhs.extraPrints.count, index < rhs.extraPrints.count,
               let distance = visionDistance(lhs.extraPrints[index], rhs.extraPrints[index]) {
                visionTotal += distance
                visionCount += 1
            }
        }

        let meanHash = Double(hashTotal) / Double(pairCount)
        let meanColor = colorTotal / Double(pairCount)
        guard meanColor <= thresholds.meanColor else { return false }
        if meanHash <= thresholds.meanHash {
            return true
        }
        if visionCount > 0 {
            let meanVision = visionTotal / Float(visionCount)
            if meanVision <= thresholds.meanVision {
                return true
            }
        }
        return false
    }

    private static func groups(
        from fingerprints: [MediaFingerprint],
        union: UnionFind,
        fileSizes: [String: Int]
    ) -> [SimilarGroup] {
        var buckets: [Int: [MediaFingerprint]] = [:]
        var union = union
        for index in fingerprints.indices {
            buckets[union.find(index), default: []].append(fingerprints[index])
        }

        return buckets.values
            .filter { $0.count > 1 }
            .map { members in
                let assets = members.map(\.asset).sorted {
                    ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast)
                }
                let keeper = suggestedKeeper(in: assets, fileSizes: fileSizes)
                return SimilarGroup(
                    id: assets.map(\.localIdentifier).sorted().joined(separator: "|"),
                    assets: assets,
                    keeperID: keeper.localIdentifier
                )
            }
            .sorted { lhs, rhs in
                reclaimableSize(for: lhs, fileSizes: fileSizes) > reclaimableSize(for: rhs, fileSizes: fileSizes)
            }
    }

    static func suggestedKeeper(in assets: [PHAsset], fileSizes: [String: Int]) -> PHAsset {
        assets.max { lhs, rhs in
            keeperScore(lhs, fileSizes: fileSizes) < keeperScore(rhs, fileSizes: fileSizes)
        } ?? assets[0]
    }

    static func reclaimableSize(for group: SimilarGroup, fileSizes: [String: Int]) -> Int {
        group.assets.reduce(0) { total, asset in
            guard asset.localIdentifier != group.keeperID else { return total }
            return total + (fileSizes[asset.localIdentifier] ?? 0)
        }
    }

    private static func keeperScore(_ asset: PHAsset, fileSizes: [String: Int]) -> Int {
        var score = asset.pixelWidth * asset.pixelHeight
        score += (fileSizes[asset.localIdentifier] ?? 0) / 1024
        if asset.isFavorite {
            score += 1_000_000_000
        }
        if asset.representsBurst {
            score += 50_000
        }
        return score
    }

    private static func thumbnail(for asset: PHAsset, manager: PHCachingImageManager) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false

        return await withCheckedContinuation { continuation in
            let resumeOnce = AnalyzerResumeOnce()
            manager.requestImage(
                for: asset,
                targetSize: analysisTargetSize(for: asset),
                contentMode: .aspectFit,
                options: options
            ) { image, info in
                let cancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
                if cancelled {
                    resumeOnce.run { continuation.resume(returning: nil) }
                    return
                }
                resumeOnce.run { continuation.resume(returning: image) }
            }
        }
    }

    private static func analysisTargetSize(for asset: PHAsset) -> CGSize {
        let width = CGFloat(max(asset.pixelWidth, 1))
        let height = CGFloat(max(asset.pixelHeight, 1))
        let longest = max(width, height)
        let scale = thumbnailSize.width / longest
        return CGSize(width: max(width * scale, 1), height: max(height * scale, 1))
    }

    private static func videoFrames(for asset: PHAsset) async -> [UIImage] {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .fastFormat

        let avAsset: AVAsset? = await withCheckedContinuation { continuation in
            let resumeOnce = AnalyzerResumeOnce()
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { asset, _, _ in
                resumeOnce.run { continuation.resume(returning: asset) }
            }
        }

        guard let avAsset else {
            if let image = await thumbnail(for: asset, manager: PHCachingImageManager()) {
                return [image]
            }
            return []
        }

        let duration = (try? await avAsset.load(.duration).seconds) ?? asset.duration
        let fractions: [Double] = duration < 1 ? [0.5] : [0.15, 0.38, 0.62, 0.85]
        let generator = AVAssetImageGenerator(asset: avAsset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = thumbnailSize
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.15, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.15, preferredTimescale: 600)

        var frames: [UIImage] = []
        for fraction in fractions {
            let time = CMTime(seconds: max(duration * fraction, 0), preferredTimescale: 600)
            if let cgImage = try? await generator.image(at: time).image {
                frames.append(UIImage(cgImage: cgImage))
            }
        }
        return frames
    }

    private static func featurePrint(from image: UIImage) -> VNFeaturePrintObservation? {
        guard let cgImage = uprightImage(image) else { return nil }
        let request = VNGenerateImageFeaturePrintRequest()
        request.revision = VNGenerateImageFeaturePrintRequestRevision2
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
        do {
            try handler.perform([request])
            return request.results?.first
        } catch {
            return nil
        }
    }

    private static func visionDistance(
        _ lhs: VNFeaturePrintObservation?,
        _ rhs: VNFeaturePrintObservation?
    ) -> Float? {
        guard let lhs, let rhs else { return nil }
        var distance: Float = 0
        do {
            try lhs.computeDistance(&distance, to: rhs)
            return distance
        } catch {
            return nil
        }
    }

    private static func uprightImage(_ image: UIImage) -> CGImage? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image.cgImage }

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.cgImage
    }

    private static func differenceHash(from image: UIImage) -> UInt64? {
        guard let cgImage = uprightImage(image) else { return nil }

        let width = 9
        let height = 8
        var pixels = [UInt8](repeating: 0, count: width * height)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var hash: UInt64 = 0
        for y in 0..<height {
            for x in 0..<(width - 1) {
                hash <<= 1
                if pixels[y * width + x] > pixels[y * width + x + 1] {
                    hash |= 1
                }
            }
        }
        return hash
    }

    private static func averageColor(from image: UIImage) -> AverageColor? {
        guard let cgImage = uprightImage(image) else { return nil }

        let width = 8
        let height = 8
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var red = 0.0
        var green = 0.0
        var blue = 0.0
        let count = Double(width * height)
        for index in 0..<(width * height) {
            let offset = index * 4
            red += Double(pixels[offset])
            green += Double(pixels[offset + 1])
            blue += Double(pixels[offset + 2])
        }
        return AverageColor(r: red / count, g: green / count, b: blue / count)
    }

    private static func colorDistance(_ lhs: AverageColor, _ rhs: AverageColor) -> Double {
        let dr = lhs.r - rhs.r
        let dg = lhs.g - rhs.g
        let db = lhs.b - rhs.b
        return (dr * dr + dg * dg + db * db).squareRoot()
    }

    private static func averageHash(from image: UIImage) -> UInt64? {
        guard let cgImage = uprightImage(image) else { return nil }

        let width = 8
        let height = 8
        var pixels = [UInt8](repeating: 0, count: width * height)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        let average = pixels.reduce(0) { $0 + Int($1) } / pixels.count
        var hash: UInt64 = 0
        for pixel in pixels {
            hash <<= 1
            if Int(pixel) >= average {
                hash |= 1
            }
        }
        return hash
    }

    private static func colorHistogram(from image: UIImage) -> [Double]? {
        guard let cgImage = uprightImage(image) else { return nil }

        let width = 32
        let height = 32
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var bins = [Double](repeating: 0, count: 24)
        for index in 0..<(width * height) {
            let offset = index * 4
            bins[Int(pixels[offset]) / 32] += 1
            bins[8 + Int(pixels[offset + 1]) / 32] += 1
            bins[16 + Int(pixels[offset + 2]) / 32] += 1
        }
        let total = bins.reduce(0, +)
        guard total > 0 else { return nil }
        return bins.map { $0 / total }
    }

    private static func structureSignature(from image: UIImage) -> [Double]? {
        guard let cgImage = uprightImage(image) else { return nil }

        let width = 16
        let height = 16
        var pixels = [UInt8](repeating: 0, count: width * height)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        let values = pixels.map(Double.init)
        let mean = values.reduce(0, +) / Double(values.count)
        return values.map { $0 - mean }
    }

    private static func structureCorrelation(_ lhs: [Double], _ rhs: [Double]) -> Double {
        histogramCorrelation(lhs, rhs)
    }

    private static func histogramCorrelation(_ lhs: [Double], _ rhs: [Double]) -> Double {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return 0 }
        let count = Double(lhs.count)
        let leftMean = lhs.reduce(0, +) / count
        let rightMean = rhs.reduce(0, +) / count
        var numerator = 0.0
        var leftVariance = 0.0
        var rightVariance = 0.0
        for index in lhs.indices {
            let left = lhs[index] - leftMean
            let right = rhs[index] - rightMean
            numerator += left * right
            leftVariance += left * left
            rightVariance += right * right
        }
        let denominator = (leftVariance * rightVariance).squareRoot()
        guard denominator > 0 else { return 0 }
        return numerator / denominator
    }

    private static func hamming(_ lhs: UInt64, _ rhs: UInt64) -> Int {
        (lhs ^ rhs).nonzeroBitCount
    }
}

struct SimilarGroup: Identifiable {
    let id: String
    var assets: [PHAsset]
    var keeperID: String
}

nonisolated private struct AverageColor {
    let r: Double
    let g: Double
    let b: Double
}

nonisolated private struct MediaFingerprint {
    let asset: PHAsset
    let hash: UInt64
    let averageHash: UInt64
    let color: AverageColor
    let histogram: [Double]
    let structure: [Double]
    let print: VNFeaturePrintObservation?
    let extraHashes: [UInt64]
    let extraAverageHashes: [UInt64]
    let extraColors: [AverageColor]
    let extraHistograms: [[Double]]
    let extraStructures: [[Double]]
    let extraPrints: [VNFeaturePrintObservation]
    let creationDate: Date?
    let duration: TimeInterval
}

nonisolated private struct UnionFind {
    private var parent: [Int]
    private var rank: [Int]

    init(count: Int) {
        parent = Array(0..<count)
        rank = Array(repeating: 0, count: count)
    }

    mutating func find(_ index: Int) -> Int {
        if parent[index] != index {
            parent[index] = find(parent[index])
        }
        return parent[index]
    }

    mutating func union(_ lhs: Int, _ rhs: Int) {
        let left = find(lhs)
        let right = find(rhs)
        guard left != right else { return }
        if rank[left] < rank[right] {
            parent[left] = right
        } else if rank[left] > rank[right] {
            parent[right] = left
        } else {
            parent[right] = left
            rank[left] += 1
        }
    }
}

nonisolated private final class AnalyzerResumeOnce: @unchecked Sendable {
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
