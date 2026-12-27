import Foundation
import AppKit
import Metal

func preview(_ backend: FurPipeline, poses: [Pose], side: Int, to target: String) throws {
    guard let queue=backend.device.makeCommandQueue(),
          let output=CGContext(data:nil,width:side*poses.count,height:side,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw CocoaError(.fileWriteUnknown) }
    let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:side,height:side,mipmapped:false)
    desc.storageMode = .shared
    desc.usage = .renderTarget
    let texture=backend.device.makeTexture(descriptor:desc)!
    for (i,pose) in poses.enumerated() {
        let buffer=queue.makeCommandBuffer()!
        backend.encode(buffer,to:texture,pose:pose)
        buffer.commit()
        buffer.waitUntilCompleted()
        if let error=buffer.error { throw error }
        print("render \(i): \(String(format:"%.2f",(buffer.gpuEndTime-buffer.gpuStartTime)*1000)) ms")
        var bytes=[UInt8](repeating:0,count:side*side*4)
        texture.getBytes(&bytes,bytesPerRow:side*4,from:MTLRegionMake2D(0,0,side,side),mipmapLevel:0)
        let source=CGDataProvider(data:Data(bytes) as CFData)!
        let img=CGImage(width:side,height:side,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:side*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGBitmapInfo(rawValue:CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue),provider:source,decode:nil,shouldInterpolate:true,intent:.defaultIntent)!
        output.draw(img,in:CGRect(x:side*i,y:0,width:side,height:side))
    }
    let result=NSBitmapImageRep(cgImage:output.makeImage()!)
    try result.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:target))
}

@main enum Preview {
    // Export an animated sample from the same simulation used in the app.
    // One hug, one tickle, then two swatches representing sea and forest.
    static func frames(_ renderer:FurPipeline, folder:String) throws {
        var animation=Motion()
        animation.roaming=false
        let fps=24
        let size=360
        for frame in 0..<(fps*12) {
            switch frame {
            case 26: animation.interact("down",x:0.41,y:0.32)
            case 54: animation.interact("tap",x:0.41,y:0.32)
            case 80: animation.interact("tickle",x:0.63,y:0.5)
            case 108,161: animation.interact("sniff",x:0.34,y:0.28)
            case 125: animation.taste(SIMD3(0.04,0.62,0.98))
            case 178: animation.taste(SIMD3(0.12,0.68,0.23))
            case 246:
                animation.taste(nil)
                animation.interact("nap",x:0.5,y:0.5)
            default: break
            }
            animation.update(1/Float(fps),step:{$0})
            try preview(renderer,poses:[animation.frame],side:size,
                        to:folder+String(format:"/frame%03d.png",frame))
        }
    }
    static func main() {
        do {
            guard CommandLine.arguments.count>=2 else {
                print("Usage: preview poses.png [icon.png]  OR  preview --frames existing-folder")
                exit(2)
            }
            guard let device=MTLCreateSystemDefaultDevice() else { print("Metal unavailable"); exit(1) }
            let pipe=try FurPipeline(device,source:String(contentsOfFile:"Silk.metal",encoding:.utf8))
            if CommandLine.arguments.count==3 && CommandLine.arguments[1]=="--frames" {
                try frames(pipe,folder:CommandLine.arguments[2])
                return
            }
            var awake=Pose();awake.figure.y = -0.157; awake.figure.z=0.038
            var sleeping=Pose();sleeping.figure=SIMD4(0.27,-0.048,-0.052,0);sleeping.motion.y=1;sleeping.face.x=0
            var hand=Pose();hand.figure=SIMD4(0.089,-0.31,-0.125,-0.064);hand.face=SIMD4(0,1,0,0);hand.motion.z=1;hand.paw=SIMD4(-0.25,-0.423,0.8,-0.44)
            hand.effects.x=0.55
            var snack=Motion()
            snack.restore(preference:0, colors:[SIMD3(0.04,0.62,0.98)])
            snack.taste(SIMD3(0.12,0.68,0.23))
            for _ in 0..<43 { snack.update(1/60,step:{$0}) }
            let eating=snack.frame
            for _ in 0..<218 { snack.update(1/60,step:{$0}) }
            try preview(pipe,poses:[sleeping,awake,hand,eating,snack.frame],side:380,to:CommandLine.arguments[1])
            if CommandLine.arguments.count>2 {
                try preview(pipe,poses:[awake],side:1024,to:CommandLine.arguments[2])
            }
        } catch { print(error.localizedDescription);exit(1) }
    }
}
