//
//  SimilarMediaView.swift
//  Optimo
//

import Photos
import SwiftUI

struct SimilarMediaView: View {
    let kind: SimilarMediaKind
    var isEmbedded = false

    @Environment(\.dismiss) private var dismiss
    @Environment(PhotoLibraryStore.self) private var store
    @Environment(AnalyzeStore.self) private var analyzeStore
    @Environment(SettingsStore.self) private var settingsStore
    @State private var selectedIDs: Set<String> = []
    @State private var viewerSession: AnalyzeViewerSession?
    @State private var showDeleteConfirm = false
    @State private var deleteFreedSpaceMessage = ""
    @State private var reclaimableSummary: String?
    @State private var assetsPendingDeletion: [PHAsset] = []

    var body: some View {
        Group {
            if analyzeStore.isScanning(kind) {
                scanningView
            } else if !analyzeStore.didScan(kind) {
                scanPrompt
            } else if groups.isEmpty {
                emptyResults
            } else {
                resultsList
            }
        }
        .navigationTitle(isEmbedded ? "Analyze" : kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(!isEmbedded)
        .toolbar {
            if !isEmbedded {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Back") {
                        dismiss()
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                }
                .sharedBackgroundVisibility(.hidden)
            }

            ToolbarItem(placement: .topBarTrailing) {
                if !selectedIDs.isEmpty {
                    Button {
                        Task { await presentDeleteConfirmation(for: selectedAssets) }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Delete")
                } else {
                    Button("Scan") {
                        if analyzeStore.didScan(kind) {
                            selectedIDs = []
                            analyzeStore.invalidateScan(for: kind)
                        } else {
                            Task { await startScan() }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(analyzeStore.isScanning(kind))
                    .accessibilityLabel(kind == .photos ? "Scan Photos" : "Scan Videos")
                }
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .fullScreenCover(item: $viewerSession) { session in
            FullScreenMediaView(assets: session.assets, startID: session.id)
        }
        .alert(deleteConfirmationMessage, isPresented: $showDeleteConfirm) {
            Button("Delete", role: .destructive) {
                Task { await deleteSelected() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(deleteFreedSpaceMessage)
        }
        .onChange(of: settingsStore.similarityLevel(for: kind)) { _, _ in
            selectedIDs = []
            analyzeStore.invalidateScan(for: kind)
        }
    }

    private var groups: [SimilarGroup] {
        analyzeStore.groups(for: kind)
    }

    private var scanningView: some View {
        let progress = analyzeStore.progress(for: kind)
        return VStack(spacing: 16) {
            ProgressView(value: progress.fraction)
                .padding(.horizontal, 40)
            Text(scanningTitle(progress))
                .font(.headline)
            Text(progress.total == 0 ? "Preparing…" : "\(progress.completed) of \(progress.total)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var scanPrompt: some View {
        VStack(spacing: 28) {
            Image(systemName: kind == .photos ? "photo.on.rectangle.angled" : "video")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(scanPromptTitle)
                .font(.title2.weight(.semibold))
            Text(scanPromptMessage)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            similarityPicker
            scanButton
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyResults: some View {
        VStack(spacing: 28) {
            Image(systemName: kind == .photos ? "photo.on.rectangle.angled" : "video")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(emptyTitle)
                .font(.title2.weight(.semibold))
            Text(emptyMessage)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            scanButton
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var similarityPicker: some View {
        Picker("Similarity", selection: levelBinding) {
            ForEach(SimilarityLevel.allCases) { option in
                Text(option.buttonTitle).tag(option)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityLabel(kind == .photos ? "Photos similarity level" : "Videos similarity level")
    }

    private var scanButton: some View {
        Button {
            Task { await startScan() }
        } label: {
            Text("Scan")
                .font(.headline)
                .padding(.horizontal, 28)
                .padding(.vertical, 4)
        }
        .buttonStyle(.borderedProminent)
    }

    private var levelBinding: Binding<SimilarityLevel> {
        Binding(
            get: { settingsStore.similarityLevel(for: kind) },
            set: { newValue in
                guard newValue != settingsStore.similarityLevel(for: kind) else { return }
                settingsStore.setSimilarityLevel(newValue, for: kind)
            }
        )
    }

    private var resultsList: some View {
        VStack(alignment: .leading, spacing: 0) {
            summaryHeader
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.systemBackground))
                .task(id: reclaimableSummaryID) {
                    let extras = groups.flatMap { group in
                        group.assets.filter { $0.localIdentifier != group.keeperID }
                    }
                    reclaimableSummary = await store.formattedTotalFileSize(for: extras)
                }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(groups) { group in
                        SimilarGroupCard(
                            group: group,
                            selectedIDs: selectedIDs,
                            onOpen: { asset in
                                viewerSession = AnalyzeViewerSession(
                                    id: asset.localIdentifier,
                                    assets: group.assets
                                )
                            },
                            onToggleSelection: { asset in
                                toggleSelection(asset, in: group)
                            },
                            onKeep: { asset in
                                keep(asset, in: group)
                            },
                            onSelectExtras: {
                                selectExtras(in: group)
                            },
                            onDeleteSelected: {
                                let assets = group.assets.filter { selectedIDs.contains($0.localIdentifier) }
                                Task { await presentDeleteConfirmation(for: assets) }
                            }
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 36)
            }
        }
    }

    private var summaryHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(groups.count == 1 ? "Found 1 group" : "Found \(groups.count) groups")
                .font(.headline)
            Text(reclaimableSummary.map { "You can free up to \($0)" } ?? "You can free up to…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var reclaimableSummaryID: String {
        groups.map { "\($0.id):\($0.keeperID):\($0.assets.count)" }.joined(separator: "|")
    }

    private func scanningTitle(_ progress: ScanProgress) -> String {
        if progress.total > 0, progress.completed >= progress.total {
            return kind == .photos ? "Grouping similar photos…" : "Grouping similar videos…"
        }
        return kind == .photos ? "Scanning photos…" : "Scanning videos…"
    }

    private var scanPromptTitle: String {
        kind == .photos ? "Scan Photos" : "Scan Videos"
    }

    private var scanPromptMessage: String {
        kind == .photos
            ? "Tap Scan to find photos that look the same or almost the same."
            : "Tap Scan to find videos that look the same or almost the same."
    }

    private var emptyTitle: String {
        kind == .photos ? "No Similar Photos" : "No Similar Videos"
    }

    private var emptyMessage: String {
        kind == .photos
            ? "Optimo did not find photos that look the same or almost the same."
            : "Optimo did not find videos that look the same or almost the same."
    }

    private var deleteConfirmationMessage: String {
        let count = assetsPendingDeletion.isEmpty ? selectedIDs.count : assetsPendingDeletion.count
        if count == 1 {
            return "Are you sure, 1 item will be deleted"
        }
        return "Are you sure, \(count) items will be deleted"
    }

    private func startScan() async {
        if analyzeStore.didScan(kind) {
            await rescan()
            return
        }
        switch kind {
        case .photos:
            await analyzeStore.scanPhotosIfNeeded(using: store, level: settingsStore.similarityLevel(for: .photos))
        case .videos:
            await analyzeStore.scanVideosIfNeeded(using: store, level: settingsStore.similarityLevel(for: .videos))
        }
    }

    private func rescan() async {
        selectedIDs = []
        switch kind {
        case .photos:
            await analyzeStore.rescanPhotos(using: store, level: settingsStore.similarityLevel(for: .photos))
        case .videos:
            await analyzeStore.rescanVideos(using: store, level: settingsStore.similarityLevel(for: .videos))
        }
    }

    private func toggleSelection(_ asset: PHAsset, in group: SimilarGroup) {
        guard asset.localIdentifier != group.keeperID else { return }
        if selectedIDs.contains(asset.localIdentifier) {
            selectedIDs.remove(asset.localIdentifier)
        } else {
            selectedIDs.insert(asset.localIdentifier)
        }
    }

    private func keep(_ asset: PHAsset, in group: SimilarGroup) {
        analyzeStore.setKeeper(asset.localIdentifier, in: group.id, kind: kind)
        selectedIDs.remove(asset.localIdentifier)
    }

    private func selectExtras(in group: SimilarGroup) {
        for asset in group.assets where asset.localIdentifier != group.keeperID {
            selectedIDs.insert(asset.localIdentifier)
        }
    }

    private func presentDeleteConfirmation(for assets: [PHAsset]) async {
        guard !assets.isEmpty else { return }
        assetsPendingDeletion = assets
        let sizeText = await store.formattedTotalFileSize(for: assets)
        deleteFreedSpaceMessage = "This will free \(sizeText) from your device"
        showDeleteConfirm = true
    }

    private var selectedAssets: [PHAsset] {
        groups.flatMap(\.assets).filter { selectedIDs.contains($0.localIdentifier) }
    }

    private func deleteSelected() async {
        let assets = assetsPendingDeletion.isEmpty ? selectedAssets : assetsPendingDeletion
        guard !assets.isEmpty else { return }
        do {
            try await store.deleteAssets(assets)
            let deletedIDs = Set(assets.map(\.localIdentifier))
            analyzeStore.removeDeletedAssets(deletedIDs)
            analyzeStore.resetIfLibraryChanged(store.assets)
            selectedIDs.subtract(deletedIDs)
            assetsPendingDeletion = []
        } catch {
            // Keep the current selection if the system delete prompt is cancelled.
        }
    }
}

private struct SimilarGroupCard: View {
    let group: SimilarGroup
    let selectedIDs: Set<String>
    let onOpen: (PHAsset) -> Void
    let onToggleSelection: (PHAsset) -> Void
    let onKeep: (PHAsset) -> Void
    let onSelectExtras: () -> Void
    let onDeleteSelected: () -> Void

    @Environment(PhotoLibraryStore.self) private var store
    @State private var reclaimableText: String?

    private var selectedCount: Int {
        group.assets.filter { selectedIDs.contains($0.localIdentifier) }.count
    }

    private var groupTitle: String {
        if selectedCount == 0 {
            return group.assets.count == 1 ? "1 item" : "\(group.assets.count) similar items"
        }
        return selectedCount == 1 ? "Delete 1 item" : "Delete \(selectedCount) items"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(groupTitle)
                            .font(.subheadline.weight(.semibold))
                        if selectedCount > 0 {
                            Button(action: onDeleteSelected) {
                                Image(systemName: "trash")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(groupTitle)
                        }
                    }
                    .frame(height: 22)
                    if let reclaimableText {
                        Text("Can free \(reclaimableText)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                Button("Select Extras", action: onSelectExtras)
                    .font(.caption.weight(.semibold))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(group.assets, id: \.localIdentifier) { asset in
                        SimilarAssetTile(
                            asset: asset,
                            isKeeper: asset.localIdentifier == group.keeperID,
                            isSelected: selectedIDs.contains(asset.localIdentifier),
                            onOpen: { onOpen(asset) },
                            onToggleSelection: { onToggleSelection(asset) },
                            onKeep: { onKeep(asset) }
                        )
                    }
                }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .task(id: group.id + group.keeperID) {
            let extras = group.assets.filter { $0.localIdentifier != group.keeperID }
            reclaimableText = await store.formattedTotalFileSize(for: extras)
        }
    }
}

private struct SimilarAssetTile: View {
    let asset: PHAsset
    let isKeeper: Bool
    let isSelected: Bool
    let onOpen: () -> Void
    let onToggleSelection: () -> Void
    let onKeep: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            PhotoThumbnailView(asset: asset)
                .frame(width: 108, height: 108)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            if isSelected {
                Color.white.opacity(0.5)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.accentColor)
                    .padding(6)
            }

            keepBadge
                .padding(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 108, height: 108)
        .contentShape(Rectangle())
        .onTapGesture {
            if isKeeper {
                onOpen()
            } else {
                onToggleSelection()
            }
        }
        .onLongPressGesture {
            onOpen()
        }
    }

    private var keepBadge: some View {
        Button {
            if !isKeeper {
                onKeep()
            }
        } label: {
            HStack(spacing: 3) {
                Text("Keep")
                if isKeeper {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 8, weight: .bold))
                }
            }
            .font(.caption2.weight(.bold))
            .foregroundStyle(isKeeper ? Color.white : Color.white.opacity(0.72))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(isKeeper ? Color.green.opacity(0.9) : Color.gray.opacity(0.62), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isKeeper ? "Keeping" : "Keep this")
    }
}

private struct AnalyzeViewerSession: Identifiable {
    let id: String
    let assets: [PHAsset]
}
