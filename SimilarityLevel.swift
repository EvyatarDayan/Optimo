//
//  SimilarityLevel.swift
//  Optimo
//

import Foundation

nonisolated enum SimilarityLevel: String, CaseIterable, Identifiable, Sendable {
    case strict
    case normal
    case loose

    var id: String { rawValue }

    var title: String {
        switch self {
        case .strict: "Strict"
        case .normal: "Normal"
        case .loose: "Loose"
        }
    }

    var similarityPercent: Int {
        switch self {
        case .strict: 95
        case .normal: 85
        case .loose: 70
        }
    }

    var buttonTitle: String {
        "\(title) \(similarityPercent)%"
    }

    var summary: String {
        switch self {
        case .strict:
            "Finds photos and videos that are almost identical."
        case .normal:
            "Finds the same shot, including small changes in framing."
        case .loose:
            "Finds more same-scene shots, even when the framing changed more."
        }
    }

    var photoThresholds: PhotoSimilarityThresholds {
        switch self {
        case .strict:
            PhotoSimilarityThresholds(
                nearHash: 6,
                nearColor: 72,
                nearStructure: 0.88,
                visionDistance: 0.30,
                visionColor: 70,
                visionStructure: 0.70,
                visionLooseDistance: 0.34,
                visionLooseHistogram: 0.94,
                visionLooseColor: 40,
                visionLooseStructure: 0.75,
                fallbackHash: 8,
                fallbackHistogram: 0.97,
                fallbackColor: 28,
                fallbackStructure: 0.82,
                averageHash: 12,
                averageHistogram: 0.99,
                averageColor: 24,
                averageStructure: 0.78,
                sceneHistogram: nil,
                sceneColor: 0,
                sceneStructure: 0
            )
        case .normal:
            PhotoSimilarityThresholds(
                nearHash: 6,
                nearColor: 72,
                nearStructure: 0.88,
                visionDistance: 0.40,
                visionColor: 80,
                visionStructure: 0.55,
                visionLooseDistance: 0.48,
                visionLooseHistogram: 0.90,
                visionLooseColor: 50,
                visionLooseStructure: 0.60,
                fallbackHash: 10,
                fallbackHistogram: 0.94,
                fallbackColor: 40,
                fallbackStructure: 0.70,
                averageHash: 18,
                averageHistogram: 0.98,
                averageColor: 32,
                averageStructure: 0.65,
                sceneHistogram: 0.978,
                sceneColor: 22,
                sceneStructure: 0.54
            )
        case .loose:
            PhotoSimilarityThresholds(
                nearHash: 8,
                nearColor: 80,
                nearStructure: 0.82,
                visionDistance: 0.46,
                visionColor: 88,
                visionStructure: 0.50,
                visionLooseDistance: 0.54,
                visionLooseHistogram: 0.86,
                visionLooseColor: 58,
                visionLooseStructure: 0.52,
                fallbackHash: 14,
                fallbackHistogram: 0.90,
                fallbackColor: 48,
                fallbackStructure: 0.62,
                averageHash: 22,
                averageHistogram: 0.96,
                averageColor: 40,
                averageStructure: 0.58,
                sceneHistogram: 0.968,
                sceneColor: 30,
                sceneStructure: 0.50
            )
        }
    }

    var videoThresholds: VideoSimilarityThresholds {
        switch self {
        case .strict:
            VideoSimilarityThresholds(meanHash: 6, meanColor: 60, meanVision: 0.32)
        case .normal:
            VideoSimilarityThresholds(meanHash: 8, meanColor: 80, meanVision: 0.42)
        case .loose:
            VideoSimilarityThresholds(meanHash: 12, meanColor: 90, meanVision: 0.50)
        }
    }
}

nonisolated struct PhotoSimilarityThresholds: Sendable {
    let nearHash: Int
    let nearColor: Double
    let nearStructure: Double
    let visionDistance: Float
    let visionColor: Double
    let visionStructure: Double
    let visionLooseDistance: Float
    let visionLooseHistogram: Double
    let visionLooseColor: Double
    let visionLooseStructure: Double
    let fallbackHash: Int
    let fallbackHistogram: Double
    let fallbackColor: Double
    let fallbackStructure: Double
    let averageHash: Int
    let averageHistogram: Double
    let averageColor: Double
    let averageStructure: Double
    let sceneHistogram: Double?
    let sceneColor: Double
    let sceneStructure: Double
}

nonisolated struct VideoSimilarityThresholds: Sendable {
    let meanHash: Double
    let meanColor: Double
    let meanVision: Float
}
