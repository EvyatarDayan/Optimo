//
//  PhotoGridView.swift
//  Optimo
//

import Photos
import SwiftUI

struct PhotoGridView: View {
    let assets: [PHAsset]
    let columnsPerRow: Int
    var isSelecting: Bool = false
    var selectedIDs: Set<String> = []
    let onOpen: (PHAsset) -> Void
    var onToggleSelection: (PHAsset) -> Void = { _ in }
    var onSelectionChange: (Set<String>) -> Void = { _ in }
    let onShare: (PHAsset) -> Void
    let onDelete: (PHAsset) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var gridWidth: CGFloat = 0
    @State private var isDragSelecting = false

    private let dividerWidth: CGFloat = 1
    private let gridCornerRadius: CGFloat = 14

    private var dividerColor: Color {
        colorScheme == .dark ? Color(white: 0.12) : Color.black
    }

    private var columnCount: Int {
        max(columnsPerRow, 1)
    }

    private var rowCount: Int {
        Int(ceil(Double(max(assets.count, 1)) / Double(columnCount)))
    }

    private var cellSide: CGFloat {
        guard gridWidth > 0 else { return 0 }
        return gridWidth / CGFloat(columnCount)
    }

    private var gridHeight: CGFloat {
        max(cellSide * CGFloat(rowCount), 1)
    }

    var body: some View {
        let outline = PhotoBulkOutline(
            imageCount: assets.count,
            columns: columnCount,
            cornerRadius: gridCornerRadius
        )

        LazyVStack(spacing: 0) {
            ForEach(0..<rowCount, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<columnCount, id: \.self) { column in
                        let index = row * columnCount + column
                        if index < assets.count {
                            gridCell(for: assets[index])
                                .frame(width: cellSide, height: cellSide)
                                .overlay(alignment: .trailing) {
                                    if showsInternalTrailingDivider(at: index) {
                                        Rectangle()
                                            .fill(dividerColor)
                                            .frame(width: dividerWidth)
                                            .allowsHitTesting(false)
                                    }
                                }
                                .overlay(alignment: .bottom) {
                                    if showsInternalBottomDivider(at: index) {
                                        Rectangle()
                                            .fill(dividerColor)
                                            .frame(height: dividerWidth)
                                            .allowsHitTesting(false)
                                    }
                                }
                                .clipped()
                                .contentShape(Rectangle())
                        } else {
                            Color.clear
                                .frame(width: cellSide, height: cellSide)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: gridHeight)
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { gridWidth = geo.size.width }
                    .onChange(of: geo.size.width) { _, newWidth in
                        gridWidth = newWidth
                    }
            }
        }
        .clipShape(outline)
        .overlay {
            outline
                .strokeBorder(dividerColor, lineWidth: dividerWidth)
                .allowsHitTesting(false)
        }
        .background {
            if isSelecting {
                GridDragSelectInstaller(
                    isSelecting: isSelecting,
                    itemCount: assets.count,
                    columns: columnCount,
                    cellSide: cellSide,
                    selectedIDs: selectedIDs,
                    itemID: { assets[$0].localIdentifier },
                    onSelectionChange: onSelectionChange,
                    onDragActiveChange: { isDragSelecting = $0 }
                )
            }
        }
    }

    private func row(for index: Int) -> Int { index / columnCount }
    private func column(for index: Int) -> Int { index % columnCount }
    private var lastRowIndex: Int { (assets.count - 1) / columnCount }

    private func showsInternalTrailingDivider(at index: Int) -> Bool {
        let column = column(for: index)
        guard column < columnCount - 1 else { return false }
        return index + 1 < assets.count
    }

    private func showsInternalBottomDivider(at index: Int) -> Bool {
        row(for: index) < lastRowIndex
    }

    private func gridCell(for asset: PHAsset) -> some View {
        let isSelected = selectedIDs.contains(asset.localIdentifier)

        return Button {
            if isSelecting {
                guard !isDragSelecting else { return }
                onToggleSelection(asset)
            } else {
                onOpen(asset)
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                PhotoThumbnailView(asset: asset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if isSelecting, isSelected {
                    Color.white.opacity(0.5)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)

                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color.white, Color.blue)
                        .font(.title3)
                        .padding(6)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .contextMenu {
            if !isSelecting {
                Button("Share", systemImage: "square.and.arrow.up") {
                    onShare(asset)
                }
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) {
                    onDelete(asset)
                }
            }
        }
    }
}

/// Outer silhouette of the photo bulk, including stepped incomplete last rows,
/// with continuous rounded corners on the outer extremes.
private struct PhotoBulkOutline: InsettableShape {
    var imageCount: Int
    var columns: Int
    var cornerRadius: CGFloat
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let cols = max(columns, 1)
        let count = max(imageCount, 0)
        guard count > 0, rect.width > 0, rect.height > 0 else { return Path() }

        let cell = rect.width / CGFloat(cols)
        let lastRow = (count - 1) / cols
        let lastRowCount = count - lastRow * cols
        let lastRowWidth = CGFloat(lastRowCount) * cell
        let height = CGFloat(lastRow + 1) * cell

        let bounds = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: height)
            .insetBy(dx: insetAmount, dy: insetAmount)
        guard bounds.width > 0, bounds.height > 0 else { return Path() }

        let radius = min(
            max(cornerRadius - insetAmount, 0),
            min(bounds.width, bounds.height, lastRowWidth - insetAmount * 2) / 2
        )

        if lastRow == 0 || lastRowCount == cols {
            return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: bounds)
        }

        let top = bounds.minY
        let left = bounds.minX
        let right = bounds.maxX
        let midY = rect.minY + CGFloat(lastRow) * cell + insetAmount
        let bottom = bounds.maxY
        let stepRight = rect.minX + lastRowWidth - insetAmount

        var path = Path()
        path.move(to: CGPoint(x: left + radius, y: top))
        path.addLine(to: CGPoint(x: right - radius, y: top))
        path.addQuadCurve(
            to: CGPoint(x: right, y: top + radius),
            control: CGPoint(x: right, y: top)
        )
        path.addLine(to: CGPoint(x: right, y: midY))
        path.addLine(to: CGPoint(x: stepRight, y: midY))
        path.addLine(to: CGPoint(x: stepRight, y: bottom - radius))
        path.addQuadCurve(
            to: CGPoint(x: stepRight - radius, y: bottom),
            control: CGPoint(x: stepRight, y: bottom)
        )
        path.addLine(to: CGPoint(x: left + radius, y: bottom))
        path.addQuadCurve(
            to: CGPoint(x: left, y: bottom - radius),
            control: CGPoint(x: left, y: bottom)
        )
        path.addLine(to: CGPoint(x: left, y: top + radius))
        path.addQuadCurve(
            to: CGPoint(x: left + radius, y: top),
            control: CGPoint(x: left, y: top)
        )
        path.closeSubpath()
        return path
    }

    func inset(by amount: CGFloat) -> PhotoBulkOutline {
        PhotoBulkOutline(
            imageCount: imageCount,
            columns: columns,
            cornerRadius: cornerRadius,
            insetAmount: insetAmount + amount
        )
    }
}
