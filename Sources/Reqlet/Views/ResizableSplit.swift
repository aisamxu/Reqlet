import AppKit
import SwiftUI

enum SplitAxis: Equatable {
    case horizontal
    case vertical
}

/// 带可拖动分隔条的两栏容器。
/// 用自定义 Layout 固定“第一栏 / 手柄 / 第二栏”三个子视图的位置，
/// 切换横纵布局时两侧内容的身份不变，URL 焦点、滚动位置和内部状态都能保留。
struct ResizableSplit<First: View, Second: View>: View {
    let axis: SplitAxis
    @Binding var ratio: Double
    let minFirst: CGFloat
    let minSecond: CGFloat
    private let first: First
    private let second: Second

    /// 拖动期间用本地比例，松手才写回 AppStorage，避免高频持久化。
    @State private var liveRatio: Double?
    @State private var dragStartRatio: Double?
    @State private var didPushCursor = false

    init(
        axis: SplitAxis,
        ratio: Binding<Double>,
        minFirst: CGFloat,
        minSecond: CGFloat,
        @ViewBuilder first: () -> First,
        @ViewBuilder second: () -> Second
    ) {
        self.axis = axis
        self._ratio = ratio
        self.minFirst = minFirst
        self.minSecond = minSecond
        self.first = first()
        self.second = second()
    }

    private var cursor: NSCursor {
        axis == .horizontal ? .resizeLeftRight : .resizeUpDown
    }

    var body: some View {
        GeometryReader { geometry in
            let available = max(
                1,
                (axis == .horizontal ? geometry.size.width : geometry.size.height) - Metrics.splitHandle
            )
            let displayedRatio = liveRatio ?? clamped(ratio, available: available)

            SplitLayout(
                axis: axis,
                ratio: displayedRatio,
                minFirst: minFirst,
                minSecond: minSecond,
                handle: Metrics.splitHandle
            ) {
                first
                handle(available: available)
                second
            }
        }
    }

    private func handle(available: CGFloat) -> some View {
        ZStack {
            Color.clear
            Rectangle()
                .fill(Theme.separator)
                .frame(
                    width: axis == .horizontal ? 1 : nil,
                    height: axis == .vertical ? 1 : nil
                )
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                guard !didPushCursor else { return }
                cursor.push()
                didPushCursor = true
            } else if didPushCursor {
                cursor.pop()
                didPushCursor = false
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if dragStartRatio == nil {
                        dragStartRatio = liveRatio ?? clamped(ratio, available: available)
                    }
                    let start = dragStartRatio ?? 0.5
                    let delta = axis == .horizontal ? value.translation.width : value.translation.height
                    liveRatio = clamped(start + Double(delta / available), available: available)
                }
                .onEnded { _ in
                    if let liveRatio {
                        ratio = liveRatio
                    }
                    liveRatio = nil
                    dragStartRatio = nil
                }
        )
        .onChange(of: axis) {
            liveRatio = nil
            dragStartRatio = nil
            if didPushCursor {
                NSCursor.pop()
                didPushCursor = false
            }
        }
        .onDisappear {
            if didPushCursor {
                NSCursor.pop()
                didPushCursor = false
            }
        }
        .accessibilityLabel("Resize panes")
    }

    /// 把比例限制在两侧最小尺寸允许的范围内；总宽度不够时退回比例分割。
    private func clamped(_ value: Double, available: CGFloat) -> Double {
        guard value.isFinite else { return 0.5 }
        let minRatio = Double(minFirst / available)
        let maxRatio = 1 - Double(minSecond / available)
        guard minRatio <= maxRatio else { return min(1, max(0, value)) }
        return min(max(value, minRatio), maxRatio)
    }
}

private struct SplitLayout: Layout {
    let axis: SplitAxis
    let ratio: Double
    let minFirst: CGFloat
    let minSecond: CGFloat
    let handle: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let total = axis == .horizontal ? bounds.width : bounds.height
        let available = max(0, total - handle)

        var firstLength = available * ratio
        if available >= minFirst + minSecond {
            firstLength = min(max(firstLength, minFirst), available - minSecond)
        }
        let secondLength = max(0, available - firstLength)

        switch axis {
        case .horizontal:
            subviews[0].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: firstLength, height: bounds.height)
            )
            subviews[1].place(
                at: CGPoint(x: bounds.minX + firstLength, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: handle, height: bounds.height)
            )
            subviews[2].place(
                at: CGPoint(x: bounds.minX + firstLength + handle, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: secondLength, height: bounds.height)
            )
        case .vertical:
            subviews[0].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: bounds.width, height: firstLength)
            )
            subviews[1].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY + firstLength),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: bounds.width, height: handle)
            )
            subviews[2].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY + firstLength + handle),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: bounds.width, height: secondLength)
            )
        }
    }
}
