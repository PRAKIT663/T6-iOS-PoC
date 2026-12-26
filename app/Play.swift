import SwiftUI
import UIKit

struct PlayView: UIViewControllerRepresentable {
    let height: Int, fps: Int, close: () -> Void
    func makeUIViewController(context: Context) -> PlayController { PlayController(height: height, fps: fps, close: close) }
    func updateUIViewController(_ c: PlayController, context: Context) {}
}

final class MetalView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
}

/// The test scene on the screen, paced by the display link at 30 or 60, with the touch controls over it.
final class PlayController: UIViewController {
    private let lines: Int, fps: Int, close: () -> Void
    private let picture = MetalView(), pad = PadView(), label = UILabel()
    private var renderer: OpaquePointer?
    private var link: CADisplayLink?
    private var info = ""
    private var start: CFTimeInterval = 0, mark: CFTimeInterval = 0
    private var frames = 0, seconds = 0

    init(height: Int, fps: Int, close: @escaping () -> Void) {
        lines = height; self.fps = fps; self.close = close
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        for v in [picture, pad, label] as [UIView] { view.addSubview(v) }
        pad.backgroundColor = .clear
        pad.isMultipleTouchEnabled = true
        pad.onMenu = { [weak self] in self?.stop(); self?.close() }
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        label.textColor = .white
        label.numberOfLines = 2
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let s = PadScreen(size: view.bounds.size, insets: .init(top: view.safeAreaInsets.top, left: view.safeAreaInsets.left,
                                                                bottom: view.safeAreaInsets.bottom, right: view.safeAreaInsets.right))
        pad.frame = view.bounds
        pad.geometry = PadGeo.make(s, full: true)
        picture.frame = PadGeo.region(s).game
        picture.contentScaleFactor = view.window?.screen.nativeScale ?? 2
        label.frame = CGRect(x: picture.frame.midX - 170, y: picture.frame.minY + 50, width: 340, height: 34)
        label.textAlignment = .center
        if renderer == nil && link == nil && view.window != nil { begin() }
    }

    private func begin() {
        var b = [CChar](repeating: 0, count: 512)
        renderer = t6_renderer_create(Unmanaged.passUnretained(picture).toOpaque(), Unmanaged.passUnretained(picture.layer).toOpaque(),
                                      Bundle.main.bundlePath + "/shaders", Int32(lines), &b, 512)
        info = String(cString: b)
        label.text = info
        guard renderer != nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick))
        let f = Float(fps)
        l.preferredFrameRateRange = CAFrameRateRange(minimum: f, maximum: f, preferred: f)
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick(_ l: CADisplayLink) {
        guard let renderer else { return }
        if start == 0 { start = l.timestamp; mark = l.timestamp }
        if t6_renderer_frame(renderer, Float(l.timestamp - start), Float(pad.stick.x), Float(pad.stick.y), pad.buttons) == 1 { frames += 1 }
        let d = l.timestamp - mark
        if d >= 1 {
            let measured = Double(frames) / d
            label.text = "\(info)\n\(String(format: "%.1f", measured)) / \(fps) FPS"
            frames = 0; mark = l.timestamp; seconds += 1
            if seconds == 5 {
                let line = "PLAY \(info) target \(fps) measured \(String(format: "%.1f", measured))\n"
                try? line.write(to: Tests.documents.appendingPathComponent("play\(fps).txt"), atomically: true, encoding: .utf8)
            }
        }
    }

    private func stop() {
        link?.invalidate(); link = nil
        if let renderer { t6_renderer_destroy(renderer) }
        renderer = nil
    }
    override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); stop() }
}

/// Touch controls placed by NX2Apple's own geometry (TouchPadGeometry.swift and TouchLayout.swift, used unchanged; MIT).
/// The buttons are the Xbox 360 pad's, in XINPUT bit order, which is what ReXGlue's input layer takes.
final class PadView: UIView {
    var geometry = PadGeo() { didSet { setNeedsDisplay() } }
    var onMenu: () -> Void = {}
    private(set) var stick = CGPoint.zero
    private(set) var buttons: UInt32 = 0
    private var held: [UITouch: TouchLayout.Control] = [:]

    // The keys sit where the Switch's do: right A, bottom B, top X, left Y. The 360's: right B, bottom A, top Y, left X.
    static let keys: [(TouchLayout.Control, String, UInt32)] = [
        (.a, "B", 0x2000), (.b, "A", 0x1000), (.x, "Y", 0x8000), (.y, "X", 0x4000), (.l, "LB", 0x0100), (.r, "RB", 0x0200),
        (.zl, "LT", 0x10000), (.zr, "RT", 0x20000), (.plus, "START", 0x0010), (.minus, "BACK", 0x0020), (.l3, "L3", 0x0040), (.r3, "R3", 0x0080),
    ]
    private func radius(_ c: TouchLayout.Control) -> CGFloat {
        switch c {
        case .a, .b, .x, .y: geometry.faceR
        case .l, .r, .zl, .zr: geometry.dropR[PadGeo.dropIndex(c)]
        case .l3, .r3: geometry.clickR
        default: geometry.pill[0].height / 2
        }
    }

    override func draw(_ rect: CGRect) {
        func ring(_ c: CGPoint, _ r: CGFloat, _ on: Bool) {
            let p = UIBezierPath(arcCenter: c, radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: true)
            UIColor.white.withAlphaComponent(on ? 0.45 : 0.12).setFill(); p.fill()
            UIColor.white.withAlphaComponent(0.7).setStroke(); p.lineWidth = 1.5; p.stroke()
        }
        for (c, name, bit) in Self.keys {
            let p = geometry.anchor(c)
            ring(p, radius(c), buttons & bit != 0)
            let t = NSAttributedString(string: name, attributes: [.font: UIFont.systemFont(ofSize: name.count > 2 ? 9 : 14, weight: .semibold), .foregroundColor: UIColor.white])
            t.draw(at: CGPoint(x: p.x - t.size().width / 2, y: p.y - t.size().height / 2))
        }
        ring(geometry.stick, geometry.stickR, false)
        ring(CGPoint(x: geometry.stick.x + stick.x * geometry.stickR * 0.6, y: geometry.stick.y + stick.y * geometry.stickR * 0.6), geometry.knobR, stick != .zero)
        ring(geometry.swap, geometry.swapR, false)
        let d = geometry.dpad, a = geometry.armW, r = geometry.dpadR
        let cross = UIBezierPath(rect: CGRect(x: d.x - r, y: d.y - a, width: 2 * r, height: 2 * a))
        cross.append(UIBezierPath(rect: CGRect(x: d.x - a, y: d.y - r, width: 2 * a, height: 2 * r)))
        UIColor.white.withAlphaComponent(buttons & 0xF != 0 ? 0.35 : 0.18).setFill(); cross.fill()
    }

    private func control(at p: CGPoint) -> TouchLayout.Control? {
        func far(_ c: CGPoint) -> CGFloat { hypot(p.x - c.x, p.y - c.y) }
        if far(geometry.stick) < geometry.stickR { return .stick }
        if far(geometry.dpad) < geometry.dpadR * 1.15 { return .dpad }
        return Self.keys.map(\.0).filter { far(geometry.anchor($0)) < max(radius($0) * 1.25, 22) }.min { far(geometry.anchor($0)) < far(geometry.anchor($1)) }
    }
    private func update() {
        var b: UInt32 = 0, s = CGPoint.zero
        for (t, c) in held {
            let p = t.location(in: self)
            switch c {
            case .stick:
                let dx = (p.x - geometry.stick.x) / geometry.stickR, dy = (p.y - geometry.stick.y) / geometry.stickR, m = max(1, hypot(dx, dy))
                s = CGPoint(x: dx / m, y: dy / m)
            case .dpad:
                let dx = p.x - geometry.dpad.x, dy = p.y - geometry.dpad.y, dead = geometry.armIn
                if abs(dx) > dead || abs(dy) > dead {   // eight ways
                    if abs(dx) > abs(dy) * 0.41 { b |= dx > 0 ? 8 : 4 }
                    if abs(dy) > abs(dx) * 0.41 { b |= dy > 0 ? 2 : 1 }
                }
            default: b |= Self.keys.first { $0.0 == c }?.2 ?? 0
            }
        }
        stick = s; buttons = b
        setNeedsDisplay()
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            let p = t.location(in: self)
            if hypot(p.x - geometry.swap.x, p.y - geometry.swap.y) < max(geometry.swapR * 1.6, 22) { onMenu(); return }
            if let c = control(at: p) { held[t] = c }
        }
        update()
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { update() }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { touches.forEach { held[$0] = nil }; update() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { touchesEnded(touches, with: event) }
}
