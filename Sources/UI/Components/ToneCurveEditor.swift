import SwiftUI

struct ToneCurveEditor: View {
    @Binding var points: [CurvePoint]
    var onCommit: (() -> Void)? = nil

    @State private var activePointID: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Gradationskurve")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DarkroomColor.textSecondary)

                Spacer()

                Button("Zurücksetzen") {
                    withAnimation(.easeOut(duration: 0.16)) {
                        points = CurvePoint.defaultPoints
                    }
                    onCommit?()
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DarkroomColor.accent)
            }

            GeometryReader { geo in
                let size = geo.size
                ZStack {
                    // Grid & diagonal reference
                    Canvas { context, canvasSize in
                        for i in 1...3 {
                            let fx = canvasSize.width * CGFloat(i) / 4.0
                            let fy = canvasSize.height * CGFloat(i) / 4.0

                            var vLine = Path()
                            vLine.move(to: CGPoint(x: fx, y: 0))
                            vLine.addLine(to: CGPoint(x: fx, y: canvasSize.height))
                            context.stroke(vLine, with: .color(DarkroomColor.hairline.opacity(0.6)), lineWidth: 0.5)

                            var hLine = Path()
                            hLine.move(to: CGPoint(x: 0, y: fy))
                            hLine.addLine(to: CGPoint(x: canvasSize.width, y: fy))
                            context.stroke(hLine, with: .color(DarkroomColor.hairline.opacity(0.6)), lineWidth: 0.5)
                        }

                        var diagonal = Path()
                        diagonal.move(to: CGPoint(x: 0, y: canvasSize.height))
                        diagonal.addLine(to: CGPoint(x: canvasSize.width, y: 0))
                        context.stroke(
                            diagonal,
                            with: .color(DarkroomColor.textTertiary.opacity(0.45)),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                        )

                        let sorted = points.sorted { $0.x < $1.x }
                        guard sorted.count >= 2 else { return }
                        var curve = Path()
                        for (idx, pt) in sorted.enumerated() {
                            let cg = CGPoint(
                                x: CGFloat(pt.x) * canvasSize.width,
                                y: (1.0 - CGFloat(pt.y)) * canvasSize.height
                            )
                            if idx == 0 {
                                curve.move(to: cg)
                            } else {
                                curve.addLine(to: cg)
                            }
                        }
                        context.stroke(curve, with: .color(DarkroomColor.textPrimary), lineWidth: 1.75)
                    }

                    // Draggable control nodes
                    ForEach(points.indices, id: \.self) { index in
                        let pt = points[index]
                        let px = CGFloat(pt.x) * size.width
                        let py = (1.0 - CGFloat(pt.y)) * size.height
                        let isActive = activePointID == pt.id

                        Circle()
                            .fill(isActive ? DarkroomColor.accent : DarkroomColor.textPrimary)
                            .frame(width: isActive ? 14 : 11, height: isActive ? 14 : 11)
                            .overlay(
                                Circle()
                                    .stroke(DarkroomColor.canvas, lineWidth: 1.5)
                            )
                            .position(x: px, y: py)
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { gesture in
                                        activePointID = pt.id
                                        let ny = 1.0 - Double(min(max(gesture.location.y / max(size.height, 1), 0), 1))
                                        // Keep X ordered cleanly for endpoints & anchors
                                        var nx = pt.x
                                        if index > 0 && index < points.count - 1 {
                                            let prevX = points[index - 1].x + 0.04
                                            let nextX = points[index + 1].x - 0.04
                                            let rawX = Double(gesture.location.x / max(size.width, 1))
                                            nx = min(nextX, max(prevX, rawX))
                                        }
                                        points[index].x = nx
                                        points[index].y = ny
                                    }
                                    .onEnded { _ in
                                        activePointID = nil
                                        onCommit?()
                                    }
                            )
                    }
                }
                .background(DarkroomColor.canvas)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(DarkroomColor.hairline, lineWidth: 1)
                )
            }
            .frame(height: 156)
        }
    }
}
