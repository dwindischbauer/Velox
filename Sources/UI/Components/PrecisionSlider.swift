import SwiftUI
import UIKit

struct PrecisionSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var defaultValue: Double = 0
    var step: Double? = nil
    var isBipolar: Bool = true
    var unitSuffix: String = ""
    var decimals: Int = 0
    var onEditingEnded: (() -> Void)? = nil

    @State private var lastCrossedZero = false
    private let haptic = UIImpactFeedbackGenerator(style: .soft)

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(label)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isModified ? DarkroomColor.textPrimary : DarkroomColor.textSecondary)

                Spacer()

                Text(formattedValue)
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(isModified ? DarkroomColor.accent : DarkroomColor.textSecondary)
            }

            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                let norm = CGFloat(normalized(value))
                let zeroNorm = CGFloat(normalized(defaultValue))
                let thumbX = norm * width
                let zeroX = zeroNorm * width

                ZStack(alignment: .leading) {
                    // Subtle ruler ticks
                    HStack(spacing: 0) {
                        ForEach(0..<21, id: \.self) { idx in
                            Rectangle()
                                .fill(idx == 10 && isBipolar ? DarkroomColor.textTertiary : DarkroomColor.hairline)
                                .frame(width: 1, height: idx % 5 == 0 ? 8 : 4)
                            if idx < 20 {
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .frame(height: 24)

                    // Base track
                    Capsule()
                        .fill(DarkroomColor.surfaceElevated)
                        .frame(height: 3)

                    // Active fill
                    if isBipolar {
                        let startX = min(thumbX, zeroX)
                        let fillW = abs(thumbX - zeroX)
                        Capsule()
                            .fill(DarkroomColor.accent)
                            .frame(width: max(fillW, 2), height: 3)
                            .offset(x: startX)

                        // Center tick marker
                        Rectangle()
                            .fill(DarkroomColor.textSecondary)
                            .frame(width: 1.5, height: 10)
                            .offset(x: zeroX - 0.75)
                    } else {
                        Capsule()
                            .fill(DarkroomColor.accent)
                            .frame(width: max(thumbX, 2), height: 3)
                    }

                    // Thumb
                    Circle()
                        .fill(DarkroomColor.textPrimary)
                        .frame(width: 16, height: 16)
                        .overlay(
                            Circle()
                                .stroke(DarkroomColor.canvas, lineWidth: 1.5)
                        )
                        .offset(x: min(max(thumbX - 8, 0), width - 16))
                }
                .frame(height: 28)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            let ratio = Double(min(max(gesture.location.x / width, 0), 1))
                            var raw = range.lowerBound + ratio * (range.upperBound - range.lowerBound)
                            if let step, step > 0 {
                                raw = (raw / step).rounded() * step
                            }

                            // Soft haptic detent near defaultValue
                            let snapSpan = (range.upperBound - range.lowerBound) * 0.015
                            if isBipolar && abs(raw - defaultValue) < snapSpan {
                                raw = defaultValue
                                if !lastCrossedZero {
                                    haptic.impactOccurred(intensity: 0.6)
                                    lastCrossedZero = true
                                }
                            } else {
                                lastCrossedZero = false
                            }

                            value = min(range.upperBound, max(range.lowerBound, raw))
                        }
                        .onEnded { _ in
                            lastCrossedZero = false
                            onEditingEnded?()
                        }
                )
                .onTapGesture(count: 2) {
                    haptic.impactOccurred(intensity: 0.7)
                    withAnimation(.easeOut(duration: 0.16)) {
                        value = defaultValue
                    }
                    onEditingEnded?()
                }
            }
            .frame(height: 28)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(formattedValue)
    }

    private var isModified: Bool {
        abs(value - defaultValue) > (decimals > 0 ? 0.01 : 0.4)
    }

    private func normalized(_ v: Double) -> Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return min(1, max(0, (v - range.lowerBound) / span))
    }

    private var formattedValue: String {
        if decimals > 0 {
            let sign = (isBipolar && value > 0.005) ? "+" : ""
            return "\(sign)\(String(format: "%.\(decimals)f", value))\(unitSuffix)"
        } else {
            let rounded = Int(value.rounded())
            let sign = (isBipolar && rounded > 0 && defaultValue == 0) ? "+" : ""
            return "\(sign)\(rounded)\(unitSuffix)"
        }
    }
}
