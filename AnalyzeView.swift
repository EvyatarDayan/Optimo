//
//  AnalyzeView.swift
//  Optimo
//

import Photos
import PhotosUI
import SwiftUI
import UIKit

struct AnalyzeView: View {
    @Environment(PhotoLibraryStore.self) private var store
    @Environment(AnalyzeStore.self) private var analyzeStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedKind: SimilarMediaKind = .photos

    var body: some View {
        NavigationStack {
            Group {
                switch store.authorizationStatus {
                case .authorized, .limited:
                    analyzeHome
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
            .navigationTitle("Analyze")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(.systemBackground), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                if store.hasAccess {
                    analyzeTabs
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.refreshAuthorization()
            }
        }
        .onChange(of: store.assets.count) { _, _ in
            analyzeStore.resetIfLibraryChanged(store.assets)
        }
    }

    private var analyzeHome: some View {
        VStack(spacing: 0) {
            if store.authorizationStatus == .limited {
                limitedAccessBanner
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
            }

            SimilarMediaView(kind: selectedKind, isEmbedded: true)
                .id(selectedKind)
        }
    }

    private var analyzeTabs: some View {
        Picker("Analyze", selection: $selectedKind) {
            Text("Photos").tag(SimilarMediaKind.photos)
            Text("Videos").tag(SimilarMediaKind.videos)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color(.systemBackground))
    }

    private var permissionRequestView: some View {
        ContentUnavailableView {
            Label("Photo Library", systemImage: "photo.on.rectangle.angled")
        } description: {
            Text("Allow access so Optimo can find similar photos and videos.")
        } actions: {
            Button("Allow Access") {
                Task { await store.requestAccess() }
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var permissionDeniedView: some View {
        ContentUnavailableView {
            Label("Access Needed", systemImage: "lock.fill")
        } description: {
            Text("Photo library access is turned off. Enable it in Settings to analyze your library.")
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
                Text("Optimo can only analyze the photos you selected. Choose more photos for a fuller scan.")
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
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
