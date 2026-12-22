//
//  ContentView.swift
//  Optimo
//
//  Created by EVYATAR DAYAN on 2026-12-22.
//

import Photos
import PhotosUI
import SwiftUI
import UIKit

struct ContentView: View {
    @Environment(PhotoLibraryStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: LibraryTab = .photos
    @State private var sortOrder: LibrarySort = .none
    @State private var viewerSession: ViewerSession?
    @State private var sharePayload: SharePayload?
    @State private var isSelecting = false
    @State private var selectedIDs: Set<String> = []
    @State private var showDeleteConfirm = false
    @State private var deleteFreedSpaceMessage = ""

    var body: some View {
        NavigationStack {
            Group {
                switch store.authorizationStatus {
                case .authorized, .limited:
                    libraryContent
                case .denied, .restricted:
                    permissionDeniedView
                case .notDetermined:
                    permissionRequestView
                @unknown default:
                    permissionRequestView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemBackground))
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(.systemBackground), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                if store.hasAccess {
                    libraryTabs
                }
            }
            .toolbar {
                if store.hasAccess {
                    ToolbarItem(placement: .topBarLeading) {
                        selectButton
                    }
                    .sharedBackgroundVisibility(.hidden)

                    ToolbarItem(placement: .topBarTrailing) {
                        if isSelecting, !selectedIDs.isEmpty {
                            deleteButton
                        } else {
                            sortMenu
                        }
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
            }
        }
        .fullScreenCover(item: $viewerSession) { session in
            FullScreenMediaView(
                assets: session.assets,
                startID: session.id
            )
        }
        .sheet(item: $sharePayload) { payload in
            ShareSheet(items: payload.items)
        }
        .alert(deleteConfirmationMessage, isPresented: $showDeleteConfirm) {
            Button("Delete", role: .destructive) {
                Task { await deleteSelected() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(deleteFreedSpaceMessage)
        }
        .onChange(of: selectedTab) { _, _ in
            exitSelection()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.refreshAuthorization()
            }
        }
        .task(id: sortOrder) {
            if sortOrder != .none {
                await store.loadFileSizesIfNeeded()
            }
        }
    }

    @ViewBuilder
    private var libraryContent: some View {
        if store.isLoading || (sortOrder != .none && !store.areFileSizesReady) {
            ProgressView(store.isLoading ? "Loading library…" : "Sorting…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if visibleAssets.isEmpty {
            ContentUnavailableView(
                emptyTitle,
                systemImage: emptySystemImage,
                description: Text(emptyLibraryMessage)
            )
        } else {
            ScrollView {
                if store.authorizationStatus == .limited {
                    limitedAccessBanner
                }

                PhotoGridView(
                    assets: visibleAssets,
                    columnsPerRow: 3,
                    isSelecting: isSelecting,
                    selectedIDs: selectedIDs,
                    onOpen: { asset in
                        viewerSession = ViewerSession(
                            id: asset.localIdentifier,
                            assets: visibleAssets
                        )
                    },
                    onToggleSelection: { asset in
                        toggleSelection(asset)
                    },
                    onSelectionChange: { ids in
                        selectedIDs = ids
                    },
                    onShare: { asset in
                        Task { await share(asset) }
                    },
                    onDelete: { asset in
                        Task { await delete(asset) }
                    }
                )
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 36)
            }
            .background(Color(.systemBackground))
        }
    }

    private var libraryTabs: some View {
        Picker("Library", selection: $selectedTab) {
            ForEach(LibraryTab.allCases) { tab in
                Text(tab.title).tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color(.systemBackground))
    }

    private var selectButton: some View {
        Button {
            if isSelecting {
                exitSelection()
            } else {
                isSelecting = true
            }
        } label: {
            if isSelecting {
                Image(systemName: "xmark")
            } else {
                Text("Select")
            }
        }
        .buttonStyle(.plain)
        .lineLimit(1)
        .fixedSize()
        .disabled(!isSelecting && visibleAssets.isEmpty)
        .accessibilityLabel(isSelecting ? "Cancel" : "Select")
    }

    private var deleteButton: some View {
        Button {
            Task { await presentDeleteConfirmation() }
        } label: {
            Image(systemName: "trash")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Delete")
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort", selection: $sortOrder) {
                ForEach(LibrarySort.allCases) { sort in
                    Text(sort.title).tag(sort)
                }
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sort")
    }

    private var deleteConfirmationMessage: String {
        let count = selectedIDs.count
        if count == 1 {
            return "Are you sure, 1 item will be deleted"
        }
        return "Are you sure, \(count) items will be deleted"
    }

    private func presentDeleteConfirmation() async {
        let assets = visibleAssets.filter { selectedIDs.contains($0.localIdentifier) }
        guard !assets.isEmpty else { return }
        let sizeText = await store.formattedTotalFileSize(for: assets)
        deleteFreedSpaceMessage = "This will free \(sizeText) from your device"
        showDeleteConfirm = true
    }

    private var visibleAssets: [PHAsset] {
        let assets: [PHAsset]
        switch selectedTab {
        case .photos:
            assets = store.photos
        case .videos:
            assets = store.videos
        }

        switch sortOrder {
        case .none:
            return assets
        case .largest:
            return assets.sorted {
                (store.cachedFileSize(for: $0) ?? -1) > (store.cachedFileSize(for: $1) ?? -1)
            }
        case .smallest:
            return assets.sorted {
                (store.cachedFileSize(for: $0) ?? .max) < (store.cachedFileSize(for: $1) ?? .max)
            }
        }
    }

    private var permissionRequestView: some View {
        ContentUnavailableView {
            Label("Photo Library", systemImage: "photo.on.rectangle.angled")
        } description: {
            Text("Allow access so Optimo can show your photos and help you free up storage.")
        } actions: {
            Button("Allow Access") {
                Task {
                    await store.requestAccess()
                }
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var permissionDeniedView: some View {
        ContentUnavailableView {
            Label("Access Needed", systemImage: "lock.fill")
        } description: {
            Text("Photo library access is turned off. Enable it in Settings to see your photos.")
        } actions: {
            Button("Open Settings") {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var limitedAccessBanner: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 6) {
                Text("Limited Photo Access")
                    .font(.subheadline.weight(.semibold))
                Text("Optimo can only see the photos you selected. Choose more photos to get a full view of your library.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Manage Selection") {
                    guard let controller = UIApplication.shared.connectedScenes
                        .compactMap({ $0 as? UIWindowScene })
                        .flatMap(\.windows)
                        .first(where: \.isKeyWindow)?
                        .rootViewController
                    else { return }

                    PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: controller)
                }
                .font(.footnote.weight(.semibold))
            }

            Spacer(minLength: 0)
        }
        .padding()
        .background(.orange.opacity(0.12))
    }

    private var emptyTitle: String {
        selectedTab == .photos ? "No Photos" : "No Videos"
    }

    private var emptySystemImage: String {
        selectedTab == .photos ? "photo.on.rectangle.angled" : "video"
    }

    private var emptyLibraryMessage: String {
        if store.authorizationStatus == .limited {
            return selectedTab == .photos
                ? "No selected photos are available. Choose photos to show them here."
                : "No selected videos are available. Choose videos to show them here."
        }
        return selectedTab == .photos
            ? "Photos from your library will appear here."
            : "Videos from your library will appear here."
    }

    private func share(_ asset: PHAsset) async {
        let items = await store.shareItems(for: asset)
        guard !items.isEmpty else { return }
        sharePayload = SharePayload(items: items)
    }

    private func delete(_ asset: PHAsset) async {
        try? await store.deleteAssets([asset])
    }

    private func toggleSelection(_ asset: PHAsset) {
        if selectedIDs.contains(asset.localIdentifier) {
            selectedIDs.remove(asset.localIdentifier)
        } else {
            selectedIDs.insert(asset.localIdentifier)
        }
    }

    private func exitSelection() {
        isSelecting = false
        selectedIDs = []
    }

    private func deleteSelected() async {
        let assets = visibleAssets.filter { selectedIDs.contains($0.localIdentifier) }
        guard !assets.isEmpty else { return }
        do {
            try await store.deleteAssets(assets)
            exitSelection()
        } catch {
            // Keep the current selection if the system delete prompt is cancelled.
        }
    }
}

private struct ViewerSession: Identifiable {
    let id: String
    let assets: [PHAsset]
}

private enum LibraryTab: String, CaseIterable, Identifiable {
    case photos
    case videos

    var id: String { rawValue }

    var title: String {
        switch self {
        case .photos: "Photos"
        case .videos: "Videos"
        }
    }
}

private enum LibrarySort: String, CaseIterable, Identifiable {
    case none
    case largest
    case smallest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "None"
        case .largest: "Largest"
        case .smallest: "Smallest"
        }
    }
}

#Preview {
    ContentView()
        .environment(PhotoLibraryStore())
}
