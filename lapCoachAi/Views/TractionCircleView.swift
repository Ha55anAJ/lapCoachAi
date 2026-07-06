// TractionCircleView.swift
// LapCoachAI (SP3b) — G-G traction diagram: the session's (latG, lonG) cloud with the fitted grip
// envelope. TractionCircleModel (pure) builds the plot data; the view draws it. Spec §6.

import SwiftUI
import Charts

struct GGPoint: Equatable { let lat: Double; let lon: Double }

enum TractionCircleModel {
    static func cloud(_ dyn: [DynSample], maxPoints: Int = 400) -> [GGPoint] {
        let pts = dyn.compactMap { d -> GGPoint? in
            guard let lon = d.lonG else { return nil }
            return GGPoint(lat: d.latG, lon: lon)
        }
        guard pts.count > maxPoints else { return pts }
        let stride = Int((Double(pts.count) / Double(maxPoints)).rounded(.up))
        return pts.enumerated().filter { $0.offset % stride == 0 }.map { $0.element }
    }

    static func envelopePolygon(_ fit: TractionFit) -> [GGPoint] {
        guard fit.covered, fit.binCount > 0 else { return [] }
        var poly: [GGPoint] = []
        for i in 0..<fit.binCount {
            let a = (Double(i) + 0.5) / Double(fit.binCount) * 2 * .pi
            let r = fit.binLimits[i]
            poly.append(GGPoint(lat: r * sin(a), lon: r * cos(a)))
        }
        if let first = poly.first { poly.append(first) }   // close the loop
        return poly
    }

    static func gripText(_ cd: CornerDynamics) -> String {
        guard let u = cd.peakGripUsage else { return "—" }
        return "\(Int((u * 100).rounded()))% used"
    }
}

struct TractionCircleView: View {
    let dyn: [DynSample]
    let fit: TractionFit?
    /// Optional limiting-corner dynamics; when present, surfaces the grip-usage readout.
    var cd: CornerDynamics? = nil

    /// -1.5…1.5 g on both axes. `static` so it never joins the synthesized memberwise init.
    private static let domain: CGFloat = 1.5

    var body: some View {
        let cloud = TractionCircleModel.cloud(dyn)
        let envelope = fit.map { TractionCircleModel.envelopePolygon($0) } ?? []
        let grip = cd.map(TractionCircleModel.gripText) ?? "—"

        VStack(alignment: .leading, spacing: Theme.Space.md) {
            HStack(alignment: .firstTextBaseline) {
                Text("TRACTION (G-G)").microlabel()
                Spacer(minLength: Theme.Space.sm)
                HStack(spacing: Theme.Space.xs) {
                    Text("GRIP USED").microlabel()
                    Text(grip)
                        .font(Theme.Typo.mono(12, .semibold))
                        .foregroundStyle(cd == nil ? Theme.Palette.faint : Theme.Palette.text)
                }
            }

            if cloud.isEmpty {
                VStack(spacing: Theme.Space.sm) {
                    Image(systemName: "circle.dotted")
                        .font(.system(size: 26, weight: .regular))
                        .foregroundStyle(Theme.Palette.faint)
                    Text("No G data")
                        .font(Theme.Typo.body(13))
                        .foregroundStyle(Theme.Palette.muted)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 200)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                        .fill(Theme.Palette.elevated.opacity(0.4))
                )
            } else {
                GGCircle(cloud: cloud, envelope: envelope, domain: Self.domain)
                    .frame(maxWidth: .infinity)
                    .frame(height: 248)

                HStack(spacing: Theme.Space.lg) {
                    legendDot(Theme.Palette.accent, "Grip envelope")
                    legendDot(Theme.Palette.live, "Your G's")
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lcCard(padding: Theme.Space.md)
    }

    private func legendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: Theme.Space.xs) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label)
                .font(Theme.Typo.body(11, .semibold))
                .foregroundStyle(Theme.Palette.muted)
        }
    }
}

/// A true circular G-G plot: radial grid rings + crosshair, quadrant labels, the live scatter
/// cloud, and the fitted grip envelope. Everything maps the -1.5…1.5 g domain onto a centered
/// square so the presentation stays circular regardless of the surrounding card width.
private struct GGCircle: View {
    let cloud: [GGPoint]
    let envelope: [GGPoint]
    let domain: CGFloat

    var body: some View {
        Canvas { ctx, size in
            let side = min(size.width, size.height)
            let inset: CGFloat = 26                 // room for axis labels
            let plotR = side / 2 - inset
            let cx = size.width / 2
            let cy = size.height / 2

            func pt(_ lat: Double, _ lon: Double) -> CGPoint {
                CGPoint(x: cx + CGFloat(lat) / domain * plotR,
                        y: cy + CGFloat(lon) / domain * plotR)  // +lon (accel) → down
            }

            let hairline = Theme.Palette.hairline

            // Concentric grid rings: outer solid boundary (1.5 g), dashed 1.0 g & 0.5 g.
            for (g, dashed) in [(domain, false), (1.0, true), (0.5, true)] {
                let rr = g / domain * plotR
                let rect = CGRect(x: cx - rr, y: cy - rr, width: rr * 2, height: rr * 2)
                var style = StrokeStyle(lineWidth: dashed ? 1 : 1.4)
                if dashed { style.dash = [2, 4] }
                ctx.stroke(Circle().path(in: rect), with: .color(hairline), style: style)
            }

            // Crosshair.
            var cross = Path()
            cross.move(to: CGPoint(x: cx - plotR, y: cy)); cross.addLine(to: CGPoint(x: cx + plotR, y: cy))
            cross.move(to: CGPoint(x: cx, y: cy - plotR)); cross.addLine(to: CGPoint(x: cx, y: cy + plotR))
            ctx.stroke(cross, with: .color(hairline), lineWidth: 1)

            // Fitted grip envelope (accent) with a faint accent wash.
            if envelope.count > 1 {
                var poly = Path()
                poly.move(to: pt(envelope[0].lat, envelope[0].lon))
                for p in envelope.dropFirst() { poly.addLine(to: pt(p.lat, p.lon)) }
                ctx.fill(poly, with: .color(Theme.Palette.accent.opacity(0.08)))
                ctx.stroke(poly, with: .color(Theme.Palette.accent),
                           style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            }

            // The live scatter cloud (low-opacity cyan dots).
            for p in cloud {
                let c = pt(p.lat, p.lon)
                let dot = CGRect(x: c.x - 2, y: c.y - 2, width: 4, height: 4)
                ctx.fill(Circle().path(in: dot), with: .color(Theme.Palette.live.opacity(0.55)))
            }

            // Head cursor: mark the peak-grip point (max combined-G magnitude) — where the car
            // came closest to the limit — as an accent dot ringed in ink so it reads over the cloud.
            if let peak = cloud.max(by: { hypot($0.lat, $0.lon) < hypot($1.lat, $1.lon) }) {
                let c = pt(peak.lat, peak.lon)
                let ring = CGRect(x: c.x - 4.5, y: c.y - 4.5, width: 9, height: 9)
                ctx.fill(Circle().path(in: ring), with: .color(Theme.Palette.accent))
                ctx.stroke(Circle().path(in: ring), with: .color(Theme.Palette.ink), lineWidth: 1.5)
            }

            // Quadrant labels: BRAKE/ACCEL on the longitudinal axis, L/R on the lateral axis.
            func label(_ s: String, at p: CGPoint, anchor: UnitPoint) {
                var t = ctx.resolve(Text(s).font(Theme.Typo.mono(8.5, .semibold)))
                t.shading = .color(Theme.Palette.muted)
                ctx.draw(t, at: p, anchor: anchor)
            }
            label("BRAKE", at: CGPoint(x: cx, y: cy - plotR - 12), anchor: .center)
            label("ACCEL", at: CGPoint(x: cx, y: cy + plotR + 12), anchor: .center)
            label("L", at: CGPoint(x: cx - plotR - 11, y: cy), anchor: .center)
            label("R", at: CGPoint(x: cx + plotR + 11, y: cy), anchor: .center)
        }
    }
}
