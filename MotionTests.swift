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

        pet=Motion()
        pet.roaming=false
        advance(100)
        // A long petting session should not outweigh several other visits.
        for session in 1...3 {
            for x:Float in [0.27,0.34,0.39,0.32,0.24,0.36,0.28,0.39,0.3] {
                pet.interact("move",x:x,y:0.43)
                advance(6)
            }
            precondition(pet.preference == -session && pet.frame.effects.x>0)
            pet.interact("leave",x:0.5,y:0.5)
            advance(160)
        }
        var restored=Motion()
        restored.restore(preference:pet.preference,colors:[])
        pet=restored
        advance(81)
        pet.interact("move",x:0.52,y:0.52)
        advance(20)
        precondition(pet.frame.effects.x>0 && pet.frame.figure.y < -0.14 && pet.frame.face.y>0.8)
        pet.interact("leave",x:0.5,y:0.5)
        advance(150)
        pet.interact("down",x:0.51,y:0.55)
        advance(54)
        precondition(pet.frame.effects.x>0.7 && pet.frame.paw.z>0.8)
        pet.interact("tap",x:0.51,y:0.55)
        peak=0
        advance(135)
        precondition(peak>0.1 && pet.frame.effects.x==0)
        pet.interact("tickle",x:0.5,y:0.6)
        advance(4)
        precondition(abs(pet.frame.motion.x)>0.5 && pet.frame.effects.y>0)
        advance(95)
        precondition(pet.frame.effects.y==0)
        print("Passed · preference across visits, nuzzle, hold, release, tickle")

        pet.interact("leave",x:0.5,y:0.5)
        pet.interact("serve",x:0,y:0.8)
        let paused=travelled
        advance(960)
        precondition(travelled==paused && pet.frame.face.z < -0.8)
        pet.interact("returning",x:0,y:0.8)
        advance(17)
        precondition(pet.frame.face.w<0)
        pet.interact("catch",x:0,y:0.8)
        advance(14)
        precondition(pet.frame.effects.x>0 && pet.frame.face.y>0.8)
        pet.interact("end",x:0,y:0.8)
        advance(525)
        precondition(travelled>paused)
        print("Passed · stop walking, track ball, catch, resume walking")

        let ocean=SIMD3<Float>(0.05,0.39,0.91)
        let woods=SIMD3<Float>(0.24,0.60,0.11)
        pet.interact("sniff",x:0.67,y:0.4)
        advance(32)
        precondition(pet.frame.frame.w>0.05 && pet.frame.face.z>0.42 && pet.colors.isEmpty)
        pet.interact("sniffEnd",x:0.5,y:0.5)
        advance(30)
        precondition(pet.frame.frame.w<0.01 && pet.colors.isEmpty)
        pet.taste(ocean)
        advance(20)
        precondition(pet.frame.first.w>0 && pet.frame.first.w<0.5)
        advance(240)
        pet.taste(woods)
        advance(240)
        precondition(pet.colors==[woods,ocean] && pet.frame.second.w>0.5)
        precondition(pet.frame.first.y>pet.frame.first.z && pet.frame.second.z>pet.frame.second.y)
        pet.taste(SIMD3(1,0,0))
        precondition(pet.colors.count==2 && pet.colors[1]==woods)
        pet.taste(nil)
        advance(220)
        precondition(pet.colors.isEmpty && pet.frame.first.w==0 && pet.frame.second.w==0)
        print("Passed · coat transition, two recent colours only, restore cream")
    }
}
