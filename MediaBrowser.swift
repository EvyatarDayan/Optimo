//
//  MediaBrowser.swift
//  Optimo
//

import AVFoundation
import Photos
import SwiftUI
import UIKit

struct VerticalMediaBrowser: UIViewControllerRepresentable {
    let assets: [PHAsset]
    @Binding var currentID: String?
    let loadImage: (PHAsset) async -> UIImage?
    let loadPlayerItem: (PHAsset) async -> AVPlayerItem?
    let onSingleTap: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> VerticalMediaBrowserController {
        let controller = VerticalMediaBrowserController(
            assets: assets,
            currentID: currentID ?? assets.first?.localIdentifier,
            loadImage: loadImage,
            loadPlayerItem: loadPlayerItem,
            onSingleTap: onSingleTap,
            onCurrentIDChange: { id in
                DispatchQueue.main.async {
                    context.coordinator.parent.currentID = id
                }
            }
        )
        context.coordinator.controller = controller
        return controller
    }

    func updateUIViewController(_ controller: VerticalMediaBrowserController, context: Context) {
        context.coordinator.parent = self
        controller.loadImage = loadImage
        controller.loadPlayerItem = loadPlayerItem
        controller.onSingleTap = onSingleTap
        controller.updateAssets(assets, preferredID: currentID)
    }

    final class Coordinator {
        var parent: VerticalMediaBrowser
        weak var controller: VerticalMediaBrowserController?

        init(parent: VerticalMediaBrowser) {
            self.parent = parent
        }
    }
}

final class VerticalMediaBrowserController: UIViewController, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    private var assets: [PHAsset]
    var loadImage: (PHAsset) async -> UIImage?
    var loadPlayerItem: (PHAsset) async -> AVPlayerItem?
    var onSingleTap: () -> Void
    private let onCurrentIDChange: (String) -> Void

    private let pageController: UIPageViewController
    private var currentID: String?
    private var isPagingEnabled = true

    init(
        assets: [PHAsset],
        currentID: String?,
        loadImage: @escaping (PHAsset) async -> UIImage?,
        loadPlayerItem: @escaping (PHAsset) async -> AVPlayerItem?,
        onSingleTap: @escaping () -> Void,
        onCurrentIDChange: @escaping (String) -> Void
    ) {
        self.assets = assets
        self.currentID = currentID ?? assets.first?.localIdentifier
        self.loadImage = loadImage
        self.loadPlayerItem = loadPlayerItem
        self.onSingleTap = onSingleTap
        self.onCurrentIDChange = onCurrentIDChange
        self.pageController = UIPageViewController(
            transitionStyle: .scroll,
            navigationOrientation: .vertical,
            options: [.interPageSpacing: 0]
        )
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        pageController.dataSource = self
        pageController.delegate = self
        addChild(pageController)
        pageController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(pageController.view)
        NSLayoutConstraint.activate([
            pageController.view.topAnchor.constraint(equalTo: view.topAnchor),
            pageController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            pageController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pageController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        pageController.didMove(toParent: self)

        showPage(for: currentID, animated: false)
    }

    func updateAssets(_ assets: [PHAsset], preferredID: String?) {
        let previous = self.assets.map(\.localIdentifier)
        let next = assets.map(\.localIdentifier)
        self.assets = assets

        let target = preferredID ?? currentID ?? assets.first?.localIdentifier
        if previous != next || currentPageID() != target {
            currentID = target
            showPage(for: target, animated: false)
        }
    }

    private func showPage(for id: String?, animated: Bool) {
        guard let id, let index = assets.firstIndex(where: { $0.localIdentifier == id }) else { return }
        let page = makePage(for: assets[index])
        pageController.setViewControllers([page], direction: .forward, animated: animated)
        currentID = id
    }

    private func makePage(for asset: PHAsset) -> UIViewController {
        if asset.mediaType == .video {
            return VideoPageController(
                assetID: asset.localIdentifier,
                loadPlayerItem: { [weak self] in
                    await self?.loadPlayerItem(asset)
                },
                onSingleTap: { [weak self] in self?.onSingleTap() }
            )
        }

        return ZoomableImagePageController(
            assetID: asset.localIdentifier,
            loadImage: { [weak self] in
                await self?.loadImage(asset)
            },
            onSingleTap: { [weak self] in self?.onSingleTap() },
            onZoomedChange: { [weak self] zoomed in
                self?.setPagingEnabled(!zoomed)
            }
        )
    }

    private func currentPageID() -> String? {
        if let page = pageController.viewControllers?.first as? ZoomableImagePageController {
            return page.assetID
        }
        if let page = pageController.viewControllers?.first as? VideoPageController {
            return page.assetID
        }
        return nil
    }

    private func setPagingEnabled(_ enabled: Bool) {
        isPagingEnabled = enabled
        for subview in pageController.view.subviews {
            if let scrollView = subview as? UIScrollView {
                scrollView.isScrollEnabled = enabled
            }
        }
    }

    func pageViewController(
        _ pageViewController: UIPageViewController,
        viewControllerBefore viewController: UIViewController
    ) -> UIViewController? {
        guard isPagingEnabled, let index = index(of: viewController), index > 0 else { return nil }
        return makePage(for: assets[index - 1])
    }

    func pageViewController(
        _ pageViewController: UIPageViewController,
        viewControllerAfter viewController: UIViewController
    ) -> UIViewController? {
        guard isPagingEnabled, let index = index(of: viewController), index < assets.count - 1 else { return nil }
        return makePage(for: assets[index + 1])
    }

    func pageViewController(
        _ pageViewController: UIPageViewController,
        didFinishAnimating finished: Bool,
        previousViewControllers: [UIViewController],
        transitionCompleted completed: Bool
    ) {
        guard completed, let id = currentPageID() else { return }
        currentID = id
        onCurrentIDChange(id)
        if let page = pageViewController.viewControllers?.first as? ZoomableImagePageController {
            setPagingEnabled(page.zoomScale <= 1.01)
        } else {
            setPagingEnabled(true)
        }

        for previous in previousViewControllers {
            (previous as? VideoPageController)?.pause()
        }
    }

    private func index(of viewController: UIViewController) -> Int? {
        let id: String?
        if let page = viewController as? ZoomableImagePageController {
            id = page.assetID
        } else if let page = viewController as? VideoPageController {
            id = page.assetID
        } else {
            id = nil
        }
        guard let id else { return nil }
        return assets.firstIndex(where: { $0.localIdentifier == id })
    }
}

final class ZoomableImagePageController: UIViewController, UIScrollViewDelegate {
    let assetID: String
    private let loadImage: () async -> UIImage?
    private let onSingleTap: () -> Void
    private let onZoomedChange: (Bool) -> Void

    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private var hasLaidOut = false

    var zoomScale: CGFloat { scrollView.zoomScale }

    init(
        assetID: String,
        loadImage: @escaping () async -> UIImage?,
        onSingleTap: @escaping () -> Void,
        onZoomedChange: @escaping (Bool) -> Void
    ) {
        self.assetID = assetID
        self.loadImage = loadImage
        self.onSingleTap = onSingleTap
        self.onZoomedChange = onZoomedChange
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        scrollView.delegate = self
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 4
        scrollView.bouncesZoom = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.backgroundColor = .black
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delaysContentTouches = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        imageView.backgroundColor = .black
        scrollView.addSubview(imageView)

        scrollView.isScrollEnabled = false
        scrollView.panGestureRecognizer.isEnabled = false

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(singleTap)

        Task { [weak self] in
            guard let self else { return }
            self.imageView.image = await self.loadImage()
            self.layoutImageForFit()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard view.bounds.width > 1, view.bounds.height > 1 else { return }
        let needsFitLayout = !hasLaidOut
            || (imageView.frame.size != view.bounds.size && scrollView.zoomScale <= 1.01)
        if needsFitLayout {
            hasLaidOut = true
            layoutImageForFit()
        }
    }

    private func layoutImageForFit() {
        scrollView.zoomScale = 1
        let bounds = scrollView.bounds
        imageView.frame = CGRect(origin: .zero, size: bounds.size)
        scrollView.contentSize = bounds.size
        scrollView.contentOffset = .zero
        scrollView.isScrollEnabled = false
        scrollView.panGestureRecognizer.isEnabled = false
        centerImage()
        onZoomedChange(false)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerImage()
        let zoomed = scrollView.zoomScale > 1.01
        scrollView.isScrollEnabled = zoomed
        scrollView.panGestureRecognizer.isEnabled = zoomed
        onZoomedChange(zoomed)
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        if scale < 1.01 {
            scrollView.setZoomScale(1, animated: true)
            scrollView.isScrollEnabled = false
            scrollView.panGestureRecognizer.isEnabled = false
            centerImage()
            onZoomedChange(false)
        } else {
            scrollView.isScrollEnabled = true
            scrollView.panGestureRecognizer.isEnabled = true
            onZoomedChange(true)
        }
    }

    private func centerImage() {
        let boundsSize = scrollView.bounds.size
        var frame = imageView.frame

        if frame.width < boundsSize.width {
            frame.origin.x = (boundsSize.width - frame.width) / 2
        } else {
            frame.origin.x = 0
        }

        if frame.height < boundsSize.height {
            frame.origin.y = (boundsSize.height - frame.height) / 2
        } else {
            frame.origin.y = 0
        }

        imageView.frame = frame
    }

    @objc private func handleSingleTap() {
        onSingleTap()
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        if scrollView.zoomScale > 1.01 {
            scrollView.setZoomScale(1, animated: true)
            onZoomedChange(false)
            return
        }

        let targetScale: CGFloat = 2.5
        let point = recognizer.location(in: imageView)
        let size = scrollView.bounds.size
        let width = max(size.width / targetScale, 1)
        let height = max(size.height / targetScale, 1)
        let zoomRect = CGRect(
            x: point.x - width / 2,
            y: point.y - height / 2,
            width: width,
            height: height
        )
        scrollView.zoom(to: zoomRect, animated: true)
    }
}

final class VideoPageController: UIViewController {
    let assetID: String
    private let loadPlayerItem: () async -> AVPlayerItem?
    private let onSingleTap: () -> Void
    private var player: AVPlayer?
    private let playerLayer = AVPlayerLayer()

    init(
        assetID: String,
        loadPlayerItem: @escaping () async -> AVPlayerItem?,
        onSingleTap: @escaping () -> Void
    ) {
        self.assetID = assetID
        self.loadPlayerItem = loadPlayerItem
        self.onSingleTap = onSingleTap
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        playerLayer.videoGravity = .resizeAspect
        view.layer.addSublayer(playerLayer)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        view.addGestureRecognizer(tap)

        Task { [weak self] in
            guard let self, let item = await self.loadPlayerItem() else { return }
            let player = AVPlayer(playerItem: item)
            self.player = player
            self.playerLayer.player = player
            player.play()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        playerLayer.frame = view.bounds
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        pause()
    }

    func pause() {
        player?.pause()
    }

    @objc private func handleTap() {
        onSingleTap()
    }
}
