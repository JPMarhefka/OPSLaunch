// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import OPSLaunchRangeRenderSupport

/// Shared native camera glyph used by the compact Range camera row.
/// The payload badge is placed in the safe camera body rect supplied by the
/// renderer-neutral layout helper, leaving the SF video lens unobstructed.
struct RangeCameraIcon: View {
    let option: RangeCameraOption
    let size: CGFloat
    let tint: Color

    var body: some View {
        let layout = RangeCameraIconLayout(size: Double(size))
        ZStack {
            if option == .follow || option == .landing {
                Image(systemName: "arrow.up.right.video")
                    .font(.system(size: size * 0.82, weight: .semibold))
                    .foregroundStyle(tint)
                    .scaleEffect(y: option == .landing ? -1 : 1)
                    .frame(width: size * 0.88, height: size * 0.84)
                    .position(x: CGFloat(layout.canvasCenterX), y: size / 2)
            } else {
                Image(systemName: "video")
                    .font(.system(size: size * 0.84, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: size * 0.90, height: size * 0.84)
                    .position(x: CGFloat(layout.canvasCenterX), y: size / 2)
            }
            badge
                .foregroundStyle(tint)
                .frame(width: CGFloat(layout.payloadWidth), height: CGFloat(layout.payloadHeight))
                .position(x: CGFloat(layout.payloadCenterX), y: CGFloat(layout.payloadCenterY))
        }
        .frame(width: CGFloat(layout.canvasSize), height: size)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var badge: some View {
        switch option {
        case .tee:
            GolfBallTeeMark(tint: tint, size: size)
        case .follow, .landing:
            EmptyView()
        case .overhead:
            Image(systemName: "bird.fill")
                .resizable()
                .scaledToFit()
                .frame(width: size * 0.34, height: size * 0.34)
        case .hole:
            Image(systemName: "flag.fill")
                .resizable()
                .scaledToFit()
                .frame(width: size * 0.34, height: size * 0.34)
        }
    }
}

private struct GolfBallTeeMark: View {
    let tint: Color
    let size: CGFloat

    var body: some View {
        ZStack {
            GolfBallCutoutShape()
                .fill(tint, style: FillStyle(eoFill: true))
            GolfTeeShape()
                .fill(tint)
        }
    }
}

private struct GolfBallCutoutShape: Shape {
    func path(in rect: CGRect) -> Path {
        let ballDiameter = min(rect.width * 0.78, rect.height * 0.64)
        let ballRect = CGRect(x: rect.midX - ballDiameter / 2, y: rect.minY + 1, width: ballDiameter, height: ballDiameter)
        var path = Path()
        path.addEllipse(in: ballRect)
        let dimpleWidth = max(0.9, ballDiameter * 0.11)
        let dimpleHeight = max(0.55, ballDiameter * 0.06)
        let dimpleCenters = [
            CGPoint(x: ballRect.minX + ballDiameter * 0.25, y: ballRect.minY + ballDiameter * 0.59),
            CGPoint(x: ballRect.minX + ballDiameter * 0.70, y: ballRect.minY + ballDiameter * 0.32)
        ]
        for center in dimpleCenters {
            path.addEllipse(in: CGRect(x: center.x - dimpleWidth / 2, y: center.y - dimpleHeight / 2,
                                       width: dimpleWidth, height: dimpleHeight))
        }
        return path
    }
}

private struct GolfTeeShape: Shape {
    func path(in rect: CGRect) -> Path {
        let ballDiameter = min(rect.width * 0.78, rect.height * 0.64)
        let ballBottom = rect.minY + 1 + ballDiameter
        let cupY = ballBottom + rect.height * 0.015
        let cupHalfWidth = rect.width * 0.24
        let stemHalfWidth = rect.width * 0.075
        let cupBottomY = cupY + rect.height * 0.09
        let shaftPoint = CGPoint(x: rect.midX, y: rect.maxY - rect.height * 0.07)
        var path = Path()
        path.move(to: CGPoint(x: rect.midX - cupHalfWidth, y: cupY))
        path.addLine(to: CGPoint(x: rect.midX + cupHalfWidth, y: cupY))
        path.addLine(to: CGPoint(x: rect.midX + stemHalfWidth, y: cupBottomY))
        path.addLine(to: CGPoint(x: shaftPoint.x + stemHalfWidth, y: shaftPoint.y))
        path.addLine(to: shaftPoint)
        path.addLine(to: CGPoint(x: shaftPoint.x - stemHalfWidth, y: shaftPoint.y))
        path.addLine(to: CGPoint(x: rect.midX - stemHalfWidth, y: cupBottomY))
        path.closeSubpath()
        return path
    }
}
