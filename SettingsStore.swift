//
//  SettingsStore.swift
//  Optimo
//

import Foundation

@Observable
final class SettingsStore {
    static let photoSimilarityLevelKey = "photoSimilarityLevel"
    static let videoSimilarityLevelKey = "videoSimilarityLevel"
    static let legacySimilarityLevelKey = "similarityLevel"
    static let darkModeEnabledKey = "darkModeEnabled"

    var darkModeEnabled: Bool {
        didSet {
            guard darkModeEnabled != oldValue else { return }
            UserDefaults.standard.set(darkModeEnabled, forKey: Self.darkModeEnabledKey)
        }
    }

    var photoSimilarityLevel: SimilarityLevel {
        didSet {
            guard photoSimilarityLevel != oldValue else { return }
            UserDefaults.standard.set(photoSimilarityLevel.rawValue, forKey: Self.photoSimilarityLevelKey)
        }
    }

    var videoSimilarityLevel: SimilarityLevel {
        didSet {
            guard videoSimilarityLevel != oldValue else { return }
            UserDefaults.standard.set(videoSimilarityLevel.rawValue, forKey: Self.videoSimilarityLevelKey)
        }
    }

    init() {
        let legacy = SimilarityLevel(rawValue: UserDefaults.standard.string(forKey: Self.legacySimilarityLevelKey) ?? "")
        photoSimilarityLevel = Self.storedLevel(forKey: Self.photoSimilarityLevelKey) ?? legacy ?? .normal
        videoSimilarityLevel = Self.storedLevel(forKey: Self.videoSimilarityLevelKey) ?? legacy ?? .normal
        darkModeEnabled = UserDefaults.standard.bool(forKey: Self.darkModeEnabledKey)
    }

    func similarityLevel(for kind: SimilarMediaKind) -> SimilarityLevel {
        switch kind {
        case .photos: photoSimilarityLevel
        case .videos: videoSimilarityLevel
        }
    }

    func setSimilarityLevel(_ level: SimilarityLevel, for kind: SimilarMediaKind) {
        switch kind {
        case .photos:
            photoSimilarityLevel = level
        case .videos:
            videoSimilarityLevel = level
        }
    }

    private static func storedLevel(forKey key: String) -> SimilarityLevel? {
        SimilarityLevel(rawValue: UserDefaults.standard.string(forKey: key) ?? "")
    }
}
