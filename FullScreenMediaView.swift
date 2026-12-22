//
//  FullScreenMediaView.swift
//  Optimo
//

import Photos
import SwiftUI
import UIKit

struct FullScreenMediaView: View {
    @Environment(PhotoLibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let assets: [PHAsset]
    @State private var currentID: String?
    @State private var showChrome = true
    @State private var sharePayload: SharePayload?
    @State private var showDeleteConfirm = false
    @State private var dragOffset: CGFloat = 0
    @State private var isClosing = false
    @State private var fileSizeText: String?

    init(assets: [PHAsset], startID: String) {
        self.assets = assets
        _currentID = State(initialValue: startID)
    }

    private var currentAsset: PHAsset? {
        guard let currentID else { return assets.first }
        return assets.first(where: { $0.localIdentifier == currentID }) ?? assets.first
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VerticalMediaBrowser(
                assets: assets,
                currentID: $currentID,
                loadImage: { asset in
                    await store.fullImage(for: asset)
                },
                loadPlayerItem: { asset in
                    await store.playerItem(for: asset)
                },
                onSingleTap: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showChrome.toggle()
                    }
                }
            )
            .ignoresSafeArea()

            if showChrome {
                VStack {
                    topBar
                    Spacer()
                    bottomBar
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: showChrome)
        .offset(x: dragOffset)
        .overlay {
            LeftEdgeBackSwipe(
                onChanged: { translation in
                    guard !isClosing else { return }
                    dragOffset = max(0, translation)
                },
                onEnded: { shouldDismiss in
                    if shouldDismiss {
                        requestClose()
                    } else {
                        withAnimation(.easeOut(duration: 0.22)) {
                            dragOffset = 0
                        }
                    }
                }
            )
            .ignoresSafeArea()
        }
        .statusBarHidden(!showChrome)
        .sheet(item: $sharePayload) { payload in
            ShareSheet(items: payload.items)
        }
        .confirmationDialog("Delete Item?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task { await deleteCurrent() }
            }
        }
        .presentationBackground(.clear)
        .onAppear {
            OrientationLock.beginFullscreenAllowingLandscape()
        }
        .onDisappear {
            OrientationLock.endFullscreen()
        }
        .task(id: currentID) {
            if let currentAsset {
                fileSizeText = await store.formattedFileSize(for: currentAsset)
            } else {
                fileSizeText = nil
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                requestClose()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back")

            Spacer(minLength: 8)

            if let fileSizeText {
                Text(fileSizeText)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.45), in: Capsule())
            }

            Spacer(minLength: 8)

            Menu {
                Button("Share", systemImage: "square.and.arrow.up") {
                    Task { await shareCurrent() }
                }
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) {
                    showDeleteConfirm = true
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
    }

    private var bottomBar: some View {
        Group {
            if let currentID,
               let index = assets.firstIndex(where: { $0.localIdentifier == currentID }) {
                Text("\(index + 1) / \(assets.count)")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 20)
            }
        }
    }

    private var closeSlideWidth: CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        return scene?.screen.bounds.width ?? 400
    }

    private func requestClose() {
        guard !isClosing else { return }
        isClosing = true
        let width = max(closeSlideWidth, dragOffset + 1)
        withAnimation(.easeOut(duration: 0.26)) {
            dragOffset = width
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(260))
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                dismiss()
            }
        }
    }

    private func shareCurrent() async {
        guard let currentAsset else { return }
        let items = await store.shareItems(for: currentAsset)
        guard !items.isEmpty else { return }
        sharePayload = SharePayload(items: items)
    }

    private func deleteCurrent() async {
        guard let currentAsset else { return }
        do {
            try await store.deleteAssets([currentAsset])
            requestClose()
        } catch {
            // Keep the viewer open if the user cancels the system delete prompt.
        }
    }
}

private struct LeftEdgeBackSwipe: UIViewRepresentable {
    var onChanged: (CGFloat) -> Void
    var onEnded: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onChanged: onChanged, onEnded: onEnded)
    }

    func makeUIView(context: Context) -> LeftEdgeHitView {
        let view = LeftEdgeHitView()
        view.backgroundColor = .clear
        view.isOpaque = false

        let pan = UIPanGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handlePan(_:))
        )
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        context.coordinator.pan = pan
        return view
    }

    func updateUIView(_ uiView: LeftEdgeHitView, context: Context) {
        context.coordinator.onChanged = onChanged
        context.coordinator.onEnded = onEnded
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onChanged: (CGFloat) -> Void
        var onEnded: (Bool) -> Void
        weak var pan: UIPanGestureRecognizer?

        init(onChanged: @escaping (CGFloat) -> Void, onEnded: @escaping (Bool) -> Void) {
            self.onChanged = onChanged
            self.onEnded = onEnded
        }

        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            let translation = recognizer.translation(in: recognizer.view)
            let velocity = recognizer.velocity(in: recognizer.view)

            switch recognizer.state {
            case .changed:
                onChanged(translation.x)
            case .ended:
                onEnded(translation.x > 70 || velocity.x > 650)
            case .cancelled, .failed:
                onEnded(false)
            default:
                break
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan else { return false }
            let location = pan.location(in: pan.view)
            let translation = pan.translation(in: pan.view)
            let velocity = pan.velocity(in: pan.view)
            let isFromLeftEdge = location.x <= 28
            let isHorizontal = abs(velocity.x) > abs(velocity.y) || abs(translation.x) > abs(translation.y)
            let isSwipingRight = translation.x >= 0 || velocity.x > 0
            return isFromLeftEdge && isHorizontal && isSwipingRight
        }
    }
}

private final class LeftEdgeHitView: UIView {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let topChromeExclusion: CGFloat = 72
        guard point.y > topChromeExclusion else { return false }
        return point.x <= 28
    }
}
