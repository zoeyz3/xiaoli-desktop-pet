import Foundation

@main enum MotionTests {
    static func main() {
        var pet = Motion()
        var travelled:Float = 0
        var peak:Float = 0
        func advance(_ count:Int) {
            for _ in 0..<count {
                pet.update(1.0/60.0){ d in travelled+=abs(d); return d }
                let pose=pet.frame
                peak=max(peak,pose.frame.w)
                precondition(pose.frame.w.isFinite && pose.motion.y.isFinite && pose.face.x.isFinite)
            }
        }
        advance(12)
        precondition(pet.frame.face.x==0)
        advance(74)
        precondition(pet.frame.face.x>0.9)
        advance(350)
        precondition(travelled>0.1 && peak>0.11)
        pet.roaming=false
        let stationary=travelled
        for x:Float in [0.27,0.38,0.50,0.56,0.63] {
            pet.interact("move",x:x,y:0.39)
            advance(5)
        }
        precondition(pet.frame.face.y<0.01)
        for x:Float in [0.52,0.39,0.27,0.54,0.34] {
            pet.interact("move",x:x,y:0.39)
            advance(6)
        }
        precondition(pet.frame.face.y>0.85 && pet.frame.paw.z>0.3)
        pet.interact("leave",x:0.5,y:0.5)
        advance(190)
        precondition(pet.frame.face.y<0.04 && pet.frame.paw.z<0.04)
        pet.interact("nap",x:0.5,y:0.5)
        advance(170)
        precondition(pet.frame.face.x<0.02 && pet.desiredFPS==12)
        pet.interact("down",x:0.48,y:0.58)
        advance(5)
        pet.interact("tap",x:0.48,y:0.58)
        peak=0
        advance(70)
        precondition(peak>0.14 && pet.frame.face.x>0.9)
        advance(7200)
        precondition(travelled==stationary)
        print("Passed · sleep, wake, hop, walk, pass, stroke, settle, pause")
    }
}
