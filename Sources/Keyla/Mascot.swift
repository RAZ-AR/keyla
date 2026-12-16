import Cocoa
import SwiftUI

/// The Keyla mascot: a spiky one-eyed star on two legs. Flips on a layout switch, walks ahead of the caret.
/// Geometry lives in a 100×100 box, y down. Design reference: design/mascot/index.html.
enum Mascot {
    enum Eye { case open, closed, up }

    /// Whole-body transform, in box units around the centre (50, 50).
    struct Pose { var dy: CGFloat = 0, angle: CGFloat = 0, sx: CGFloat = 1, sy: CGFloat = 1, alpha: CGFloat = 1 }

    struct Parts { let body: CGPath, legL: CGPath, legR: CGPath, pupilR: CGFloat }

    private static func polygon(_ pts: [CGFloat]) -> CGPath {
        let p = CGMutablePath()
        p.addLines(between: stride(from: 0, to: pts.count, by: 2).map { CGPoint(x: pts[$0], y: pts[$0 + 1]) })
        p.closeSubpath()
        return p
    }

    private static func star(_ radii: [CGFloat], inner: CGFloat) -> CGPath {
        let n = radii.count
        var pts: [CGFloat] = []
        for i in 0..<(n * 2) {
            let a = -CGFloat.pi / 2 + CGFloat(i) * .pi / CGFloat(n)
            let r = i % 2 == 0 ? radii[i / 2] : inner
            pts += [50 + r * cos(a), 40 + r * sin(a)]
        }
        return polygon(pts)
    }

    static let full = Parts(
        body: star([33, 30, 34, 29, 33, 31, 34, 30, 33, 29, 32, 31], inner: 22.5),
        legL: polygon([42, 56, 53, 59, 41, 73, 38, 86, 20, 89, 24, 82, 30, 81, 31, 71]),
        legR: polygon([52, 59, 62, 55, 74, 71, 68, 84, 81, 86, 79, 91, 58, 91, 61, 82, 63, 72]),
        pupilR: 7.5)
    /// For 16 pt: fewer, blunter spikes and short legs, or the silhouette turns into a blot.
    static let simple = Parts(
        body: star([34, 31, 34, 32, 34, 31, 34, 32, 33], inner: 24),
        legL: polygon([38, 56, 50, 58, 44, 76, 30, 82, 28, 76, 36, 72]),
        legR: polygon([52, 58, 63, 56, 64, 72, 74, 80, 70, 86, 58, 74]),
        pupilR: 8.5)

    static let eye: CGPath = {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 28, y: 40))
        p.addQuadCurve(to: CGPoint(x: 72, y: 40), control: CGPoint(x: 50, y: 22))
        p.addQuadCurve(to: CGPoint(x: 28, y: 40), control: CGPoint(x: 50, y: 58))
        p.closeSubpath()
        return p
    }()

    // MARK: Motion — shared by the menu bar glyph (timer frames) and SwiftUI views (TimelineView)

    static let flipDuration = 0.56, stepDuration = 0.22, blinkDuration = 0.14

    private static let flipKeys: [(CGFloat, Pose)] = [
        (0, Pose()),
        (0.14, Pose(dy: 5, sx: 1.06, sy: 0.86)),                    // crouch
        (0.5, Pose(dy: -34, angle: -200)),                          // airborne
        (0.8, Pose(dy: -6, angle: -345)),
        (0.9, Pose(dy: 3, angle: -360, sx: 1.08, sy: 0.88)),        // landing squash
        (1, Pose(angle: -360)),
    ]

    /// `t` 0…1 through the somersault. With Reduce Motion: a short fade instead of a spin.
    static func flipPose(_ t: CGFloat, reduce: Bool = K.reduceMotion) -> Pose {
        let t = min(max(t, 0), 1)
        if reduce { let d = sin(.pi * t); return Pose(sx: 1 - 0.1 * d, sy: 1 - 0.1 * d, alpha: 1 - 0.75 * d) }
        guard let i = flipKeys.lastIndex(where: { $0.0 <= t }), i + 1 < flipKeys.count else { return Pose() }
        let (t0, a) = flipKeys[i], (t1, b) = flipKeys[i + 1]
        var u = (t - t0) / (t1 - t0)
        u = u * u * (3 - 2 * u)                                     // ease each segment
        func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * u }
        return Pose(dy: mix(a.dy, b.dy), angle: mix(a.angle, b.angle), sx: mix(a.sx, b.sx), sy: mix(a.sy, b.sy))
    }

    /// One step: 0 → 1 → 0 over the step.
    static func stepWave(_ t: CGFloat) -> CGFloat { t <= 0 || t >= 1 ? 0 : sin(.pi * t) }

    // MARK: Drawing

    struct Style {
        var body: CGColor
        var eye: CGColor?            // nil = the eye is a hole (menu bar: shows whatever is behind)
        var pupil: CGColor
        var simple = false
        var eyeState: Eye = .open
    }

    /// Draws the mascot into `rect` of a y-down context.
    /// `step` −1…1 swings the legs (sign picks which leg goes forward), `blink` 0…1 closes the eye.
    static func draw(_ ctx: CGContext, in rect: CGRect, style s: Style, pose: Pose = Pose(), step: CGFloat = 0, blink: CGFloat = 0) {
        let parts = s.simple ? simple : full
        ctx.saveGState()
        ctx.setAlpha(pose.alpha)
        ctx.translateBy(x: rect.minX, y: rect.minY)
        ctx.scaleBy(x: rect.width / 100, y: rect.height / 100)
        ctx.translateBy(x: 50, y: 50 + pose.dy)
        ctx.rotate(by: pose.angle * .pi / 180)
        ctx.scaleBy(x: pose.sx, y: pose.sy)
        ctx.translateBy(x: -50, y: -50)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)              // so a hole-eye cuts only the mascot

        func leg(_ path: CGPath, hip: CGPoint, deg: CGFloat) {
            ctx.saveGState()
            ctx.translateBy(x: hip.x, y: hip.y); ctx.rotate(by: deg * .pi / 180); ctx.translateBy(x: -hip.x, y: -hip.y)
            ctx.addPath(path); ctx.fillPath()
            ctx.restoreGState()
        }
        let w = abs(step), forward = step >= 0
        ctx.setFillColor(s.body)
        leg(parts.legL, hip: CGPoint(x: 44, y: 60), deg: forward ? -24 * w : 16 * w)
        leg(parts.legR, hip: CGPoint(x: 56, y: 60), deg: forward ? 16 * w : -24 * w)

        ctx.translateBy(x: 0, y: -3 * w)                            // body bobs on each step
        ctx.addPath(parts.body)
        ctx.setStrokeColor(s.body); ctx.setLineWidth(1.5); ctx.setLineJoin(.round)
        ctx.drawPath(using: .fillStroke)

        if s.eye == nil { ctx.setBlendMode(.clear) }
        let eyeColor = s.eye ?? CGColor(gray: 0, alpha: 1)
        let open = s.eyeState != .closed ? max(0.08, 1 - 0.92 * blink) : 0
        if open > 0 {
            ctx.saveGState()
            ctx.translateBy(x: 0, y: 40); ctx.scaleBy(x: 1, y: open); ctx.translateBy(x: 0, y: -40)
            ctx.addPath(eye); ctx.setFillColor(eyeColor); ctx.fillPath()
            ctx.setBlendMode(.normal)
            let py: CGFloat = s.eyeState == .up ? 35 : 40
            ctx.setFillColor(s.pupil)
            ctx.fillEllipse(in: CGRect(x: 50 - parts.pupilR, y: py - parts.pupilR, width: parts.pupilR * 2, height: parts.pupilR * 2))
            ctx.restoreGState()
        } else {                                                     // closed: a flat lid line
            ctx.move(to: CGPoint(x: 32, y: 40)); ctx.addQuadCurve(to: CGPoint(x: 68, y: 40), control: CGPoint(x: 50, y: 45))
            ctx.setStrokeColor(eyeColor); ctx.setLineWidth(5); ctx.setLineCap(.round); ctx.strokePath()
        }
        ctx.setBlendMode(.normal)
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }
}

// MARK: - SwiftUI

/// Drives a MascotView: bump the triggers, the view plays the motion.
final class MascotMotion: ObservableObject {
    @Published private(set) var flipAt: Date?
    @Published private(set) var stepAt: Date?
    @Published private(set) var blinkAt: Date?
    private(set) var stepSide = false
    private var idle: Timer?

    func flip() { flipAt = Date(); settle(Mascot.flipDuration) }
    func step() {
        guard !K.reduceMotion else { return }
        stepSide.toggle(); stepAt = Date(); settle(Mascot.stepDuration)
    }
    func blink() { blinkAt = Date(); settle(Mascot.blinkDuration) }

    /// Blinks every few seconds while something shows the mascot.
    func startBlinking() {
        guard idle == nil else { return }
        idle = Timer.scheduledTimer(withTimeInterval: 2.6, repeats: true) { [weak self] _ in
            if Bool.random() || Bool.random() { self?.blink() }
        }
    }
    func stopBlinking() { idle?.invalidate(); idle = nil }

    var animating: Bool {
        let now = Date()
        func live(_ d: Date?, _ len: Double) -> Bool { d.map { now.timeIntervalSince($0) < len } ?? false }
        return live(flipAt, Mascot.flipDuration) || live(stepAt, Mascot.stepDuration) || live(blinkAt, Mascot.blinkDuration)
    }

    /// Re-render once the motion is over so the TimelineView pauses again.
    private func settle(_ after: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + after + 0.02) { [weak self] in self?.objectWillChange.send() }
    }
}

struct MascotView: View {
    @ObservedObject var motion: MascotMotion
    var body_: Color = K.ink
    var eye: Color = .white
    var eyeState: Mascot.Eye = .open
    var blinks = true

    var body: some View {
        TimelineView(.animation(paused: !motion.animating)) { tl in
            Canvas { ctx, size in
                let now = tl.date
                func t(_ d: Date?, _ len: Double) -> CGFloat { d.map { CGFloat(now.timeIntervalSince($0) / len) } ?? 1 }
                let flip = t(motion.flipAt, Mascot.flipDuration)
                let pose = flip < 1 ? Mascot.flipPose(flip) : Mascot.Pose()
                let step = Mascot.stepWave(t(motion.stepAt, Mascot.stepDuration)) * (motion.stepSide ? 1 : -1)
                let blink = Mascot.stepWave(t(motion.blinkAt, Mascot.blinkDuration))
                ctx.withCGContext { cg in
                    Mascot.draw(cg, in: CGRect(origin: .zero, size: size),
                                style: .init(body: NSColor(body_).cgColor, eye: NSColor(eye).cgColor,
                                             pupil: K.nsSignal.cgColor, eyeState: eyeState),
                                pose: pose, step: step, blink: blink)
                }
            }
        }
        .onAppear { if blinks { motion.startBlinking() } }
        .onDisappear { motion.stopBlinking() }
        .accessibilityHidden(true)
    }
}

// MARK: - Menu bar glyph

enum MenuGlyph {
    enum State { case normal, paused, needsAccess, secure }

    /// Drawn at display time so the body follows the menu bar (black on light, white on dark);
    /// the eye is a hole and only the pupil carries the signal colour.
    static func image(height: CGFloat = 16, pose: Mascot.Pose = Mascot.Pose(), state: State = .normal) -> NSImage {
        let img = NSImage(size: NSSize(width: height, height: height), flipped: true) { r in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            var body = dark ? NSColor.white : NSColor.black
            if state == .paused { body = body.withAlphaComponent(0.45) }
            let eyeState: Mascot.Eye = state == .needsAccess ? .up : (state == .paused || state == .secure ? .closed : .open)
            Mascot.draw(ctx, in: r, style: .init(body: body.cgColor, eye: nil, pupil: K.nsSignal.cgColor,
                                                 simple: true, eyeState: eyeState), pose: pose)
            return true
        }
        img.cacheMode = .never
        img.accessibilityDescription = "Keyla"
        return img
    }
}

// MARK: - Walks ahead of the caret

/// A 36 pt mascot standing on the text line right after the caret: steps on each key, flips on a switch,
/// blinks in a pause, leaves after a few idle seconds. Never takes clicks, never covers typed text.
/// A mascot as tall as the letters, standing on the text line right after the caret: steps on each key,
/// flips on a switch, blinks in a pause, leaves after a few idle seconds. Never takes clicks or covers text.
final class CaretMascot {
    static let shared = CaretMascot()

    /// The panel is the mascot box plus room around it for the somersault, all in units of the box size.
    private static let room = (left: 0.35, bottom: 0.2, width: 1.5, height: 1.7)

    final class Box: ObservableObject { @Published var size: CGFloat = 20 }
    private let box = Box()
    private struct Root: View {
        @ObservedObject var box: Box
        let motion: MascotMotion
        var body: some View {
            MascotView(motion: motion, blinks: false)
                .frame(width: box.size, height: box.size)
                .padding(.leading, box.size * CaretMascot.room.left).padding(.bottom, box.size * CaretMascot.room.bottom)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
    }

    private let motion = MascotMotion()
    private lazy var panel: NSPanel = {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 40, height: 40),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.contentView = NSHostingView(rootView: Root(box: box, motion: motion))
        return p
    }()
    private let axQueue = DispatchQueue(label: "keyla.caret-mascot")
    private var querying = false, dirty = false
    private var idleTimer: Timer?
    private var lastKey = Date.distantPast

    static var enabled: Bool { UserDefaults.standard.bool(forKey: "caretMascot") }

    /// Called on the main thread for every key that types or deletes a character.
    func typed() {
        guard Self.enabled else { hide(); return }
        lastKey = Date()
        if panel.isVisible { motion.step() }
        locate()
        armIdle()
    }

    func flip() {
        guard panel.isVisible, UserDefaults.standard.bool(forKey: "mascotFlip") else { return }
        motion.flip()
    }

    func hide() {
        idleTimer?.invalidate(); idleTimer = nil
        guard panel.isVisible else { return }
        panel.orderOut(nil)
    }

    /// AX geometry is an IPC round trip (up to ~50 ms): never on the main thread, at most one at a time.
    private func locate() {
        if querying { dirty = true; return }
        querying = true
        axQueue.asyncAfter(deadline: .now() + 0.02) { [weak self] in     // let the app draw the key first
            let r = AX.caretLineCGRect()
            DispatchQueue.main.async {
                guard let self else { return }
                self.querying = false
                self.place(at: r)
                if self.dirty { self.dirty = false; self.locate() }
            }
        }
    }

    private func place(at raw: CGRect?) {
        guard Self.enabled, Date().timeIntervalSince(lastKey) < 5, var cg = raw, !AX.isSecureFieldCached() else { hide(); return }
        if cg.height < 4 { cg.size.height = 18 }                    // empty line: no glyph to measure, assume ~18 pt
        let h = NSScreen.screens.first?.frame.height ?? 0
        // Some apps (Electron) report junk geometry: no screen under it → don't show at all.
        guard let screen = NSScreen.screens.first(where: { NSPointInRect(NSPoint(x: cg.midX, y: h - cg.midY), $0.frame) }) else { hide(); return }
        // Letter-sized: the figure (84% of its box) spans from the baseline up to the line's top.
        let line = min(max(cg.height, 10), 60)
        let s = (line * 0.8 / 0.84).rounded()
        let baseline = cg.maxY - line * 0.2                         // top-left coords; ~20% of a line is descender
        let r = Self.room
        // Box left so the figure (starts at 17% of the box) begins 2 pt after the caret; feet (91%) on the baseline.
        var origin = NSPoint(x: cg.maxX + 2 - 0.17 * s - r.left * s,
                             y: h - baseline - 0.09 * s - r.bottom * s)
        let f = screen.visibleFrame
        origin.x = min(origin.x, f.maxX - r.width * s)
        origin.y = max(origin.y, f.minY)
        if box.size != s { box.size = s }
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: r.width * s, height: r.height * s)), display: true)
        if !panel.isVisible {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
    }

    private func armIdle() {
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 1.6, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            if Date().timeIntervalSince(self.lastKey) > 5 { self.fadeOut(); t.invalidate() } else { self.motion.blink() }
        }
    }

    private func fadeOut() {
        guard panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; panel.animator().alphaValue = 0 },
                                             completionHandler: { [weak self] in
            guard let self, Date().timeIntervalSince(self.lastKey) > 5 else { return }
            self.panel.orderOut(nil); self.panel.alphaValue = 1
        })
    }
}
