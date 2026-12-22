//
//  GridDragSelect.swift
//  Optimo
//

import SwiftUI
import UIKit

struct GridDragSelectInstaller: UIViewRepresentable {
    var isSelecting: Bool
    var itemCount: Int
    var columns: Int
    var cellSide: CGFloat
    var selectedIDs: Set<String>
    var itemID: (Int) -> String
    var onSelectionChange: (Set<String>) -> Void
    var onDragActiveChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> InstallerView {
        let view = InstallerView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        context.coordinator.installerView = view
        view.onHierarchyChange = { [weak coordinator = context.coordinator] in
            coordinator?.attachIfNeeded()
        }
        return view
    }

    func updateUIView(_ uiView: InstallerView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.attachIfNeeded()
        context.coordinator.pan?.isEnabled = isSelecting
        if !isSelecting {
            context.coordinator.cancelDrag()
        }
    }

    static func dismantleUIView(_ uiView: InstallerView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: GridDragSelectInstaller
        weak var installerView: InstallerView?
        weak var scrollView: UIScrollView?
        var pan: UIPanGestureRecognizer?

        private var snapshot: Set<String> = []
        private var anchorIndex: Int?
        private var shouldSelect = true
        private var lastAppliedRange: ClosedRange<Int>?
        private var displayLink: CADisplayLink?
        private var lastFingerInScrollView: CGPoint = .zero
        private let haptics = UIImpactFeedbackGenerator(style: .light)

        init(parent: GridDragSelectInstaller) {
            self.parent = parent
        }

        func attachIfNeeded() {
            guard let installerView else { return }
            guard let scrollView = Self.findScrollView(from: installerView) else { return }

            if self.scrollView !== scrollView {
                detach()
                self.scrollView = scrollView
            }

            if pan == nil {
                let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
                pan.delegate = self
                pan.maximumNumberOfTouches = 1
                pan.cancelsTouchesInView = true
                scrollView.addGestureRecognizer(pan)
                self.pan = pan
            }

            pan?.isEnabled = parent.isSelecting
        }

        func detach() {
            cancelDrag()
            if let pan, let scrollView {
                scrollView.removeGestureRecognizer(pan)
            }
            pan = nil
            scrollView = nil
        }

        func cancelDrag() {
            stopAutoScroll()
            scrollView?.isScrollEnabled = true
            anchorIndex = nil
            lastAppliedRange = nil
            parent.onDragActiveChange(false)
        }

        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            guard parent.isSelecting, parent.cellSide > 0, parent.itemCount > 0 else { return }
            guard let installerView, let scrollView else { return }

            let locationInGrid = recognizer.location(in: installerView)
            lastFingerInScrollView = recognizer.location(in: scrollView)

            switch recognizer.state {
            case .began:
                guard let index = index(at: locationInGrid) else { return }
                snapshot = parent.selectedIDs
                anchorIndex = index
                shouldSelect = !parent.selectedIDs.contains(parent.itemID(index))
                lastAppliedRange = nil
                scrollView.isScrollEnabled = false
                parent.onDragActiveChange(true)
                haptics.prepare()
                applyRange(to: index)
                startAutoScroll()
            case .changed:
                guard let index = index(at: locationInGrid) else { return }
                applyRange(to: index)
            case .ended, .cancelled, .failed:
                cancelDrag()
            default:
                break
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard parent.isSelecting, parent.cellSide > 0, let pan, let installerView else { return false }

            let start = pan.location(in: installerView)
            guard index(at: start) != nil else { return false }

            let velocity = pan.velocity(in: installerView)
            let translation = pan.translation(in: installerView)
            let dx = abs(velocity.x) > abs(translation.x) ? velocity.x : translation.x
            let dy = abs(velocity.y) > abs(translation.y) ? velocity.y : translation.y

            // Photos starts multi-select with a sideways drag; a vertical swipe still scrolls.
            return abs(dx) > abs(dy)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }

        private func applyRange(to currentIndex: Int) {
            guard let anchorIndex else { return }
            let range = min(anchorIndex, currentIndex)...max(anchorIndex, currentIndex)
            guard range != lastAppliedRange else { return }
            lastAppliedRange = range

            var next = snapshot
            for index in range {
                let id = parent.itemID(index)
                if shouldSelect {
                    next.insert(id)
                } else {
                    next.remove(id)
                }
            }
            parent.onSelectionChange(next)
            haptics.impactOccurred()
        }

        private func index(at point: CGPoint) -> Int? {
            let columns = max(parent.columns, 1)
            let cell = parent.cellSide
            guard cell > 0, parent.itemCount > 0 else { return nil }

            let width = cell * CGFloat(columns)
            let rows = Int(ceil(Double(parent.itemCount) / Double(columns)))
            let height = cell * CGFloat(rows)
            guard point.x >= 0, point.y >= 0, point.x <= width, point.y <= height else { return nil }

            let column = min(max(Int(point.x / cell), 0), columns - 1)
            let row = min(max(Int(point.y / cell), 0), rows - 1)
            let index = row * columns + column
            if index < parent.itemCount {
                return index
            }
            return parent.itemCount - 1
        }

        private func startAutoScroll() {
            stopAutoScroll()
            let link = CADisplayLink(target: self, selector: #selector(handleAutoScroll))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        private func stopAutoScroll() {
            displayLink?.invalidate()
            displayLink = nil
        }

        @objc private func handleAutoScroll() {
            guard let scrollView, let installerView, anchorIndex != nil else { return }

            let edge: CGFloat = 78
            let minY = scrollView.adjustedContentInset.top
            let maxY = scrollView.bounds.height - scrollView.adjustedContentInset.bottom
            let y = lastFingerInScrollView.y
            var delta: CGFloat = 0

            if y < minY + edge {
                let intensity = min(max((minY + edge - y) / edge, 0), 1)
                delta = -(4 + intensity * 16)
            } else if y > maxY - edge {
                let intensity = min(max((y - (maxY - edge)) / edge, 0), 1)
                delta = 4 + intensity * 16
            }

            guard delta != 0 else { return }

            let minOffset = -scrollView.adjustedContentInset.top
            let maxOffset = max(
                minOffset,
                scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom
            )
            let nextY = min(max(scrollView.contentOffset.y + delta, minOffset), maxOffset)
            guard nextY != scrollView.contentOffset.y else { return }

            scrollView.contentOffset.y = nextY

            let fingerInGrid = installerView.convert(lastFingerInScrollView, from: scrollView)
            if let index = index(at: fingerInGrid) {
                applyRange(to: index)
            }
        }

        private static func findScrollView(from view: UIView) -> UIScrollView? {
            var current: UIView? = view.superview
            while let candidate = current {
                if let scrollView = candidate as? UIScrollView {
                    return scrollView
                }
                current = candidate.superview
            }
            return nil
        }
    }
}

final class InstallerView: UIView {
    var onHierarchyChange: (() -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onHierarchyChange?()
    }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        onHierarchyChange?()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        onHierarchyChange?()
    }
}
