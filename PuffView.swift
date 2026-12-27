import AppKit
import MetalKit

@MainActor
final class PuffView: MTKView, MTKViewDelegate {
    private let pipe: FurPipeline
    private let queue: MTLCommandQueue
    private var motion=Motion(seed: .random(in: 1...UInt32.max))
    private let prefs=UserDefaults.standard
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
        let saved=prefs.array(forKey:"coatColors") as? [[Float]] ?? []
        let colors=saved.compactMap { values -> SIMD3<Float>? in
            guard values.count==3,values.allSatisfy({(0...1).contains($0)}) else {return nil}
            return SIMD3(values)
        }
        motion.restore(preference:prefs.integer(forKey:"preferredSide"), colors:colors)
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
    var hasColors: Bool { !motion.colors.isEmpty }
    func taste(_ color:SIMD3<Float>?) {
        motion.taste(color)
        if hasColors {
            prefs.set(motion.colors.map{[$0.x,$0.y,$0.z]},forKey:"coatColors")
        } else {
            prefs.removeObject(forKey:"coatColors")
        }
        preferredFramesPerSecond=60
    }
    func interact(_ event:String,x:CGFloat,y:CGFloat) {
        let before=motion.preference
        motion.interact(event,x:Float(x),y:Float(y))
        if before != motion.preference {prefs.set(motion.preference,forKey:"preferredSide")}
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
