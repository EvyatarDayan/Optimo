//
//  PhotoThumbnailView.swift
//  Optimo
//

import Photos
import SwiftUI
import UIKit

struct PhotoThumbnailView: View {
    let asset: PHAsset

    @Environment(PhotoLibraryStore.self) private var store
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?
    @State private var fileSizeText: String?
    @State private var viewSize: CGSize = .zero

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color(.secondarySystemFill)

                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                }

                VStack {
                    Spacer(minLength: 0)
                    HStack(alignment: .bottom) {
                        if let fileSizeText {
                            sizeBadge(fileSizeText)
                        }

                        Spacer(minLength: 4)

                        if asset.mediaType == .video {
                            videoBadge
                        }
                    }
                    .padding(geometry.size.width < 80 ? 3 : 6)
                }
            }
            .onAppear {
                viewSize = geometry.size
            }
            .onChange(of: geometry.size) { _, newSize in
                viewSize = newSize
            }
        }
        .clipped()
        .task(id: thumbnailTaskID) {
            await loadThumbnail()
        }
        .task(id: asset.localIdentifier) {
            fileSizeText = await store.formattedFileSize(for: asset)
        }
    }

    private var thumbnailTaskID: String {
        "\(asset.localIdentifier)-\(Int(viewSize.width))x\(Int(viewSize.height))"
    }

    private func sizeBadge(_ text: String) -> some View {
        Text(text)
            .font(badgeFont)
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, badgeHorizontalPadding)
            .padding(.vertical, badgeVerticalPadding)
            .background(.black.opacity(0.55), in: Capsule())
    }

    private var videoBadge: some View {
        HStack(spacing: 3) {
            Image(systemName: "video.fill")
            Text(durationText)
                .monospacedDigit()
        }
        .font(badgeFont)
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, badgeHorizontalPadding)
        .padding(.vertical, badgeVerticalPadding)
        .background(.black.opacity(0.55), in: Capsule())
    }

    private var isCompact: Bool {
        viewSize.width > 0 && viewSize.width < 80
    }

    private var badgeFont: Font {
        isCompact ? .system(size: 8, weight: .semibold) : .caption2.weight(.semibold)
    }

    private var badgeHorizontalPadding: CGFloat { isCompact ? 4 : 6 }
    private var badgeVerticalPadding: CGFloat { isCompact ? 2 : 3 }

    private var durationText: String {
        let totalSeconds = Int(asset.duration.rounded())
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    private func loadThumbnail() async {
        guard viewSize.width > 1, viewSize.height > 1 else { return }

        let targetSize = CGSize(
            width: viewSize.width * displayScale,
            height: viewSize.height * displayScale
        )
        image = await store.thumbnail(for: asset, size: targetSize)
    }
}
