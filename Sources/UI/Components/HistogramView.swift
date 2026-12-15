import SwiftUI

struct HistogramView: View {
    let data: HistogramData

    var body: some View {
        Canvas { context, size in
            guard size.width > 4, size.height > 4 else { return }

            // Subtle quadrant gridlines
            for step in 1...3 {
                let x = size.width * CGFloat(step) / 4.0
                var grid = Path()
                grid.move(to: CGPoint(x: x, y: 0))
                grid.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(grid, with: .color(DarkroomColor.hairline.opacity(0.6)), lineWidth: 0.5)
            }

            drawChannel(data.red, color: Color(hex: 0xEF4444).opacity(0.65), in: &context, size: size)
            drawChannel(data.green, color: Color(hex: 0x22C55E).opacity(0.55), in: &context, size: size)
            drawChannel(data.blue, color: Color(hex: 0x3B82F6).opacity(0.65), in: &context, size: size)
        }
        .frame(width: 148, height: 54)
        .padding(8)
        .background(DarkroomColor.canvas.opacity(0.84))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(DarkroomColor.hairline, lineWidth: 1)
        )
    }

    private func drawChannel(
        _ bins: [Float],
        color: Color,
        in context: inout GraphicsContext,
        size: CGSize
    ) {
        guard bins.count > 1 else { return }
        var fillPath = Path()
        var strokePath = Path()

        fillPath.move(to: CGPoint(x: 0, y: size.height))

        for index in bins.indices {
            let x = CGFloat(index) / CGFloat(bins.count - 1) * size.width
            let y = size.height - CGFloat(min(max(bins[index], 0), 1)) * size.height
            let pt = CGPoint(x: x, y: y)
            fillPath.addLine(to: pt)
            if index == 0 {
                strokePath.move(to: pt)
            } else {
                strokePath.addLine(to: pt)
            }
        }

        fillPath.addLine(to: CGPoint(x: size.width, y: size.height))
        fillPath.closeSubpath()

        context.fill(fillPath, with: .color(color.opacity(0.32)))
        context.stroke(strokePath, with: .color(color), lineWidth: 1)
    }
}
