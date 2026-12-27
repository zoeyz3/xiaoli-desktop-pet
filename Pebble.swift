import AppKit

private final class PebblePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class PebbleView: NSView {
    var pass: (() -> Void)?
    var spin: CGFloat = 0
    var lift: CGFloat = 0
    private var press: NSPoint?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        press = window?.convertPoint(toScreen: event.locationInWindow)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let press, let p = window?.convertPoint(toScreen: event.locationInWindow),
              hypot(press.x - p.x, press.y - p.y) >= 3 else { return }
        self.press = nil
        pass?()
    }
    override func mouseUp(with event: NSEvent) {
        guard press != nil else { return }
        press = nil
        pass?()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.clear(bounds)
        let radius = (bounds.width - 10) / 2
        context.translateBy(x: bounds.midX, y: bounds.midY)
        context.scaleBy(x: radius, y: radius)
        func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSBezierPath {
            NSBezierPath(ovalIn: NSRect(x: x, y: y, width: w, height: h))
        }
        if lift < 1 {
            context.saveGState()
            context.translateBy(x: 0, y: -0.97)
            context.scaleBy(x: 1, y: 0.2)
            let shadow = NSColor(srgbRed: 0.05, green: 0.13, blue: 0.28, alpha: 0.38 * (1 - lift))
            NSGradient(starting: shadow, ending: shadow.withAlphaComponent(0))?
                .draw(in: oval(-1.1, -1.1, 2.2, 2.2), relativeCenterPosition: .zero)
            context.restoreGState()
        }
        let sphere = oval(-1, -1, 2, 2)
        NSGradient(colors: [
            NSColor(srgbRed: 0.88, green: 1, blue: 1, alpha: 1),
            NSColor(srgbRed: 0.39, green: 0.85, blue: 1, alpha: 1),
            NSColor(srgbRed: 0.19, green: 0.52, blue: 0.91, alpha: 1),
            NSColor(srgbRed: 0.12, green: 0.30, blue: 0.67, alpha: 1)
        ])?.draw(in: sphere, relativeCenterPosition: NSPoint(x: 0.21, y: -0.57))
        // Tiny bubbles roll inside the glass. Surface reflections stay in the light.
        context.saveGState()
        context.rotate(by: spin)
        NSColor.white.withAlphaComponent(0.72).setFill()
        oval(0.31, 0.12, 0.16, 0.16).fill()
        oval(0.27, 0.36, 0.08, 0.08).fill()
        oval(-0.46, -0.41, 0.11, 0.11).fill()
        context.restoreGState()
        NSColor.white.withAlphaComponent(0.65).setStroke()
        sphere.lineWidth = 0.065
        sphere.stroke()
        context.rotate(by: .pi / 5)
        NSColor.white.withAlphaComponent(0.94).setFill()
        oval(-0.30, 0.46, 0.57, 0.29).fill()
        oval(0.34, 0.40, 0.15, 0.15).fill()
        NSColor.white.withAlphaComponent(0.53).setFill()
        oval(-0.42, -0.86, 0.72, 0.12).fill()
    }
}

@MainActor
final class Pebble {
    var onEvent: ((String, CGFloat) -> Void)?
    var isPlaying: Bool { panel != nil }

    private enum Phase { case outgoing, waiting, incoming, holding, leaving }
    private var phase = Phase.outgoing
    private weak var host: NSPanel?
    private var panel: PebblePanel?
    private var timer: Timer?
    private var side: CGFloat = 1
    private var started: TimeInterval = 0
    private var reach: CGFloat = 0
    private var distance: CGFloat = 0
    private var height: CGFloat = 0
    private var fromDistance: CGFloat = 0
    private var fromHeight: CGFloat = 0
    private var radius: CGFloat = 0
    // The lower flanks curve inward before the fur touches the ground.
    private var contact: CGFloat { (host?.frame.width ?? 0) * 0.27 + radius }

    func start(near host: NSPanel) {
        stop()
        guard let screen = host.screen else { return }
        let bounds = screen.visibleFrame
        let left = host.frame.midX - bounds.minX
        let right = bounds.maxX - host.frame.midX
        side = right >= left ? 1 : -1
        radius = min(15.5, max(9, (host.frame.width * 0.145).rounded() / 2))
        let size = radius * 2 + 10
        guard max(left, right) > host.frame.width * 0.5 + size, bounds.height > size else { return }
        self.host = host
        let rect = NSRect(x: 0, y: 0, width: size, height: size)
        let window = PebblePanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.isFloatingPanel = true
        window.becomesKeyOnlyIfNeeded = true
        window.level = host.level
        window.collectionBehavior = host.collectionBehavior
        window.isMovable = false
        let view = PebbleView(frame: rect)
        view.pass = { [weak self] in self?.sendBack() }
        window.contentView = view
        panel = window
        serve()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        guard let window = panel else { return }
        panel = nil
        host = nil
        window.orderOut(nil)
        window.close()
        onEvent?("end", side)
    }

    // A single timer drives flight, the catch pause, or the idle deadline.
    private func begin(_ next: Phase, after delay: TimeInterval = 0) {
        timer?.invalidate()
        phase = next
        started = ProcessInfo.processInfo.systemUptime
        let clock = Timer(timeInterval: delay > 0 ? delay : 1 / 60, repeats: delay == 0) { [weak self] clock in
            MainActor.assumeIsolated {
                guard let self, clock.isValid else { clock.invalidate(); return }
                self.tick()
            }
        }
        timer = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    private func serve() {
        guard let host, let panel, let area = host.screen?.visibleFrame else { stop(); return }
        let space = side > 0 ? area.maxX - host.frame.midX : host.frame.midX - area.minX
        reach = min(space - panel.frame.width / 2, host.frame.width * .random(in: 1.04...1.42))
        guard reach > contact + radius else { stop(); return }
        begin(.outgoing)
        place(contact, 0)
        panel.ignoresMouseEvents = false
        panel.orderFrontRegardless()
        onEvent?("serve", side)
    }

    private func sendBack(timeout: Bool = false) {
        guard isPlaying, phase == .waiting || phase == .outgoing else { return }
        fromDistance = distance
        fromHeight = height
        panel?.ignoresMouseEvents = true
        begin(timeout ? .leaving : .incoming)
        if !timeout { onEvent?("returning", side) }
    }

    private func tick() {
        guard let host, host.screen != nil else { stop(); return }
        let elapsed = CGFloat(ProcessInfo.processInfo.systemUptime - started)
        switch phase {
        case .outgoing:
            let t = min(1, elapsed / 1.08)
            // Constant horizontal velocity until the last bounce, then friction.
            let progress = (t - pow(max(0, t - 0.75), 2) * 2) / 0.875
            let bounce: CGFloat
            if t < 0.46 { bounce = t * (0.46 - t) }
            else if t < 0.66 { bounce = (t - 0.46) * (0.66 - t) }
            else if t < 0.75 { bounce = (t - 0.66) * (0.75 - t) }
            else { bounce = 0 }
            place(contact + (reach - contact) * progress, bounce * host.frame.height * 5.6)
            if t == 1 { begin(.waiting, after: 12) }
        case .waiting:
            sendBack(timeout: true)
        case .incoming, .leaving:
            let t = min(1, elapsed / 0.56)
            let hop = min(host.frame.height * 0.24, (fromDistance - contact) * 0.42)
            place(fromDistance + (contact - fromDistance) * t, (1 - t) * (fromHeight + 4 * hop * t))
            if t == 1 {
                if phase == .leaving {
                    onEvent?("catch", side)
                    if phase == .leaving { stop() }
                    return
                }
                begin(.holding, after: 0.48)
                onEvent?("catch", side)
            }
        case .holding:
            serve()
        }
    }

    private func place(_ x: CGFloat, _ y: CGFloat) {
        guard let panel, let host, let bounds = host.screen?.visibleFrame,
              let view = panel.contentView as? PebbleView else { return }
        distance = x
        height = y
        let half = panel.frame.width / 2
        let left = host.frame.midX + x * side - half
        let bottom = host.frame.minY + 0.125 * host.frame.height + radius + y - half
        panel.setFrameOrigin(NSPoint(
            x: max(bounds.minX, min(bounds.maxX - half * 2, left.rounded())),
            y: max(bounds.minY, min(bounds.maxY - half * 2, bottom.rounded()))
        ))
        view.spin = -side * x / radius
        view.lift = min(1, y / radius)
        view.needsDisplay = true
    }
}
