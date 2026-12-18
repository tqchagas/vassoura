import CleanMyMacCore
import SwiftUI

struct SunburstCanvasView: View {
    let layout: SunburstLayout
    let engine: SunburstLayoutEngine
    let canGoUp: Bool
    @Binding var hoveredArc: SunburstArc?
    let onSelectArc: (SunburstArc) -> Void
    let onGoUp: () -> Void

    private static let palette: [Color] = [
        Color(red: 0.22, green: 0.52, blue: 0.96), // Blue
        Color(red: 0.12, green: 0.70, blue: 0.72), // Teal
        Color(red: 0.42, green: 0.40, blue: 0.92), // Indigo
        Color(red: 0.67, green: 0.36, blue: 0.88), // Purple
        Color(red: 0.92, green: 0.34, blue: 0.56), // Pink
        Color(red: 0.96, green: 0.49, blue: 0.24), // Orange
        Color(red: 0.92, green: 0.71, blue: 0.18), // Amber
        Color(red: 0.24, green: 0.75, blue: 0.45), // Green
        Color(red: 0.20, green: 0.78, blue: 0.65), // Mint
        Color(red: 0.24, green: 0.66, blue: 0.88)  // Cyan
    ]

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let maxRadius = max(20, (size / 2) - 10)
            let innerHoleRadius = maxRadius * layout.innerHoleRatio

            ZStack {
                Canvas { context, _ in
                    for arc in layout.arcs {
                        let innerR = max(0, arc.innerRadiusFraction * maxRadius + 1.2)
                        let outerR = max(innerR + 1, arc.outerRadiusFraction * maxRadius - 1.2)

                        var path = Path()
                        path.addArc(
                            center: center,
                            radius: outerR,
                            startAngle: .radians(arc.startAngle),
                            endAngle: .radians(arc.endAngle),
                            clockwise: false
                        )
                        path.addArc(
                            center: center,
                            radius: innerR,
                            startAngle: .radians(arc.endAngle),
                            endAngle: .radians(arc.startAngle),
                            clockwise: true
                        )
                        path.closeSubpath()

                        let isHovered = hoveredArc?.id == arc.id
                        let fillColor = color(for: arc, isHovered: isHovered)
                        context.fill(path, with: .color(fillColor))

                        let strokeWidth: CGFloat = isHovered ? 2.0 : 0.75
                        let strokeColor: Color = isHovered ? .white.opacity(0.95) : .black.opacity(0.14)
                        context.stroke(path, with: .color(strokeColor), lineWidth: strokeWidth)
                    }
                }
                .drawingGroup()
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        let hit = engine.hitTest(
                            point: location,
                            center: center,
                            maxRadius: maxRadius,
                            layout: layout
                        )
                        switch hit {
                        case .arc(let arc):
                            hoveredArc = arc
                        case .center, .none:
                            hoveredArc = nil
                        }
                    case .ended:
                        hoveredArc = nil
                    }
                }
                .gesture(
                    SpatialTapGesture()
                        .onEnded { value in
                            let hit = engine.hitTest(
                                point: value.location,
                                center: center,
                                maxRadius: maxRadius,
                                layout: layout
                            )
                            switch hit {
                            case .center:
                                if canGoUp { onGoUp() }
                            case .arc(let arc):
                                onSelectArc(arc)
                            case .none:
                                break
                            }
                        }
                )

                // Center hub
                centerHub(diameter: innerHoleRadius * 1.92)
                    .position(center)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    @ViewBuilder
    private func centerHub(diameter: CGFloat) -> some View {
        let displayTitle = hoveredArc?.name ?? layout.focusedName
        let displayBytes = hoveredArc?.sizeBytes ?? layout.focusedSizeBytes
        let displayItems = hoveredArc?.itemCount ?? layout.focusedItemCount

        Button {
            if canGoUp { onGoUp() }
        } label: {
            VStack(spacing: 4) {
                if canGoUp && hoveredArc == nil {
                    Image(systemName: "chevron.up")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                } else if hoveredArc?.isProtected == true {
                    Image(systemName: "lock.shield.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                }

                Text(DiskFormatting.bytes(displayBytes))
                    .font(.system(size: min(20, max(13, diameter * 0.14)), weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                Text(displayTitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: diameter * 0.78)

                if displayItems > 0 {
                    Text("\(displayItems.formatted()) itens")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: diameter, height: diameter)
            .contentShape(Circle())
            .glassEffect(.regular, in: .circle)
        }
        .buttonStyle(.plain)
        .help(canGoUp ? "Clique para subir um nível" : "Pasta raiz atual")
    }

    private func color(for arc: SunburstArc, isHovered: Bool) -> Color {
        if arc.isAggregatedOther {
            return Color.gray.opacity(isHovered ? 0.55 : 0.32)
        }
        let base = Self.palette[abs(arc.colorIndex) % Self.palette.count]
        let depthFade = max(0.42, 1.0 - Double(arc.depth - 1) * 0.16)
        return base.opacity(isHovered ? min(1.0, depthFade + 0.18) : depthFade)
    }
}
