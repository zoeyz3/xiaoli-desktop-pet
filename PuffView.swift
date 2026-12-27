import AppKit
import MetalKit

@MainActor
final class PuffView: MTKView, MTKViewDelegate {
    private let pipe: FurPipeline
    private let queue: MTLCommandQueue
    private var motion=Motion(seed: .random(in: 1...UInt32.max))
    private var last=ProcessInfo.processInfo.systemUptime
    private(set) var frames=0
    var allowRoam: Bool {
        get { motion.roaming }
        set { motion.roaming=newValue }
    }
    var stepWindow: ((CGFloat)->CGFloat)?
    override var isOpaque: Bool { false }

    init(frame: NSRect, device: MTLDevice) {
        do {
            let shader = Bundle.main.url(forResource:"Silk",withExtension:"metal")!
            pipe = try FurPipeline(device,source:String(contentsOf:shader,encoding:.utf8))
        } catch {
            let alert=NSAlert()
            alert.messageText="毛团无法绘制"
            alert.informativeText=error.localizedDescription
            alert.runModal()
            exit(1)
        }
        queue=device.makeCommandQueue()!
        super.init(frame:frame,device:device)
        colorPixelFormat = .bgra8Unorm
        clearColor=MTLClearColorMake(0,0,0,0)
        wantsLayer=true
        layer?.backgroundColor=NSColor.clear.cgColor
        layer?.isOpaque=false
        (layer as? CAMetalLayer)?.colorspace=CGColorSpace(name:CGColorSpace.sRGB)
        autoResizeDrawable=true
        delegate=self
        preferredFramesPerSecond=60
        enableSetNeedsDisplay=false
        isPaused=false
        last=ProcessInfo.processInfo.systemUptime
    }
    required init(coder:NSCoder) {fatalError("Construct with a Metal device")}
    func interact(_ event:String,x:CGFloat,y:CGFloat) {
        motion.interact(event,x:Float(x),y:Float(y))
        if event != "leave" && preferredFramesPerSecond != 60 {preferredFramesPerSecond=60}
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        let t=ProcessInfo.processInfo.systemUptime
        let dt=Float(t-last)
        last=t
        let step=stepWindow
        // A window move can synchronously call AppKit tracking callbacks.
        // Keep the local integration step independent of reads of the view.
        var next = motion
        next.update(dt,step:{Float(step?(CGFloat($0)) ?? 0)})
        motion = next
        let rate=motion.desiredFPS
        if preferredFramesPerSecond != rate {preferredFramesPerSecond=rate}
        guard let surface=currentDrawable,let batch=queue.makeCommandBuffer() else {return}
        pipe.encode(batch,to:surface.texture,pose:motion.frame)
        batch.present(surface)
        batch.commit()
        frames+=1
    }
}
