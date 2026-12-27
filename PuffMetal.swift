import Foundation
import Metal
import simd

// Each row is a Metal float4. Coordinates run from -1 to +1 with Y down.
struct Pose {
    var frame = SIMD4<Float>(0, 500, 0, 0)   // seconds, pixels, horizontal offset, elevation
    var figure = SIMD4<Float>(0, 0, 0, 0)   // squash, inclination, yaw, pitch
    var face = SIMD4<Float>(1, 0, 0, 0)     // openness, smile, gaze x/y
    var paw = SIMD4<Float>(0, 0, 0, 0)      // contact position, pressure, brush direction
    var motion = SIMD4<Float>(0, 0, 0, 0)   // wind, sleep, warmth, airy bounce
    var first = SIMD4<Float>.zero           // most recent swatch, strength
    var second = SIMD4<Float>.zero          // previous swatch, strength
    var effects = SIMD4<Float>.zero         // heart phase, twinkle phase
}

final class FurPipeline {
    let base: MTLRenderPipelineState
    let hair: MTLRenderPipelineState
    let eyes: MTLRenderPipelineState
    let resolve: MTLRenderPipelineState
    private var silk: MTLTexture?
    let device: MTLDevice

    init(_ device: MTLDevice, source: String) throws {
        self.device = device
        let library = try device.makeLibrary(source: source,options: nil)
        func state(_ vertex: String,_ fragment: String) throws -> MTLRenderPipelineState {
            let p = MTLRenderPipelineDescriptor()
            p.vertexFunction = library.makeFunction(name: vertex)
            p.fragmentFunction = library.makeFunction(name: fragment)
            let blend = p.colorAttachments[0]!
            blend.pixelFormat = .bgra8Unorm
            blend.isBlendingEnabled = true
            blend.sourceRGBBlendFactor = .one
            blend.sourceAlphaBlendFactor = .one
            blend.destinationRGBBlendFactor = .oneMinusSourceAlpha
            blend.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor:p)
        }
        base = try state("coverScreen","undercoat")
        hair = try state("comb","threadColor")
        eyes = try state("coverScreen","eyes")
        resolve = try state("coverScreen","downsample")
    }

    func encode(_ buffer: MTLCommandBuffer, to texture: MTLTexture, pose: Pose) {
        // Keep feathered edges stable below one display pixel. Render small
        // windows at twice the backing resolution before compositing.
        let factor=texture.width<=542 ? 2:1
        if factor>1 && (silk?.width != factor*texture.width || silk?.height != factor*texture.height) {
            let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:texture.width*factor,height:texture.height*factor,mipmapped:false)
            desc.storageMode = .private
            desc.usage = [.renderTarget,.shaderRead]
            silk=device.makeTexture(descriptor:desc)
        }
        let highRes = factor==2 ? silk:nil
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = highRes ?? texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,0)
        pass.colorAttachments[0].storeAction = .store
        guard let e = buffer.makeRenderCommandEncoder(descriptor:pass) else { return }
        var u = pose
        u.frame.y = Float(highRes?.width ?? texture.width)
        e.setVertexBytes(&u,length:MemoryLayout<Pose>.stride,index:0)
        e.setFragmentBytes(&u,length:MemoryLayout<Pose>.stride,index:0)
        e.setRenderPipelineState(base)
        e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
        e.setRenderPipelineState(hair)
        e.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:22,instanceCount:29800)
        e.setRenderPipelineState(eyes)
        e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
        e.endEncoding()
        if let highRes {
            pass.colorAttachments[0].texture=texture
            guard let post=buffer.makeRenderCommandEncoder(descriptor:pass) else {return}
            post.setRenderPipelineState(resolve)
            post.setFragmentTexture(highRes,index:0)
            post.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
            post.endEncoding()
        }
    }
}
