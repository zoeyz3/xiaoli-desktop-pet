import Foundation

private func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let r = min(1, max(0,(x-a)/(b-a)))
    return r*r*(3-2*r)
}
private func damp(_ a: Float, _ b: Float, _ tau: Float, _ dt: Float) -> Float {
    a + (b-a)*(1-exp(-dt/tau))
}

// Motion only sees events which land on the puff. A slow pass follows the
// pointer. More than one direction of a stroke is needed for a nuzzle.
struct Motion {
    var pose = Pose()
    var elapsed: Float = 0
    var roaming = true
    private var target = SIMD2<Float>(0,0)
    private var lastTouch: Float = -9, lastMove: Float = -9
    private var petUntil: Float = -9, sleepUntil: Float = 0.52
    private var nextNap: Float = 80, nextBlink: Float = 3.7
    private var nextLook: Float = 3.1, nextWalk: Float = 5.7
    private var look = SIMD2<Float>(0.12,0)
    private var direction: Float = 0, extreme: Float = 0, origin: Float = 0
    private var strokeStart: Float = -4
    private var hover = false, held = false, dragging = false
    private var brush: Float = 0, leaning: Float = 0, content: Float = 0
    private var offset: Float = 0, heading: Float = -1
    private var launch: Float = 2.1, distance: Float = 0, travel: Float = 0
    private var lift: Float = 0.166, landing: Float = -5
    private var stepCount = 0
    private var seed: UInt32 = 123
    // Reversing a stroke counts at most once per visit. Crossing the
    // whole head has no side preference.
    private(set) var preference = 0
    private var learnedThisVisit = false
    private var lastWelcome: Float = -10, heartAt: Float = -10, sparkleAt: Float = -10
    private var tickleAt: Float = -10, fedAt: Float = -10
    private var heldClose = false
    private var playing = false, returning = false, sniffing = false
    private var ballSide: Float = 1, throwAt: Float = -10
    private var chatting = false, thinking = false
    private var curiousUntil: Float = -10
    private var coat = [SIMD3<Float>]()
    private var coatBefore = SIMD4<Float>.zero
    private var otherBefore = SIMD4<Float>.zero
    init(seed: UInt32 = 123) {
        self.seed = seed
        pose.figure.x=0.27
        pose.figure.y = -0.047
        pose.motion.y=1
        pose.face.x=0
    }
    private mutating func random(_ a: Float, _ b: Float) -> Float {
        seed = seed &* 1664525 &+ 1013904223
        return a+(b-a)*(Float(seed>>8)/16777216)
    }
    var desiredFPS: Int {
        if elapsed < 2 || held || sniffing || elapsed-lastMove < 0.44 || elapsed-petUntil < 0.5 ||
            elapsed-heartAt<1.5 || elapsed-sparkleAt<1.4 || elapsed-tickleAt<1 ||
            (playing && elapsed-throwAt<1.1) ||
            (elapsed>launch-0.19 && elapsed<launch+0.77) || elapsed-landing<0.55 {return 60}
        if elapsed<sleepUntil-0.1 && pose.motion.y>0.98 {return 12}
        return 30
    }
    private mutating func spring(peak: Float, span: Float = 0) {
        launch=elapsed+0.12
        travel=0
        distance=span
        lift=peak
    }
    private mutating func wake(){
        sleepUntil = -2
        nextNap=elapsed+random(65,100)
    }
    private mutating func rest(_ duration: Float) {
        sleepUntil=elapsed+duration
        nextNap=sleepUntil+random(60,100)
        petUntil = -9
        nextWalk=sleepUntil+4
        distance=0
        stepCount=0
        launch = -10
        heartAt = -10
        sparkleAt = -10
        tickleAt = -10
    }

    var colors: [SIMD3<Float>] { coat }
    mutating func restore(preference: Int, colors: [SIMD3<Float>]) {
        self.preference = min(5,max(-5,preference))
        coat = Array(colors.prefix(2))
        pose.first = coat.isEmpty ? .zero : SIMD4(coat[0],0.81)
        pose.second = coat.count<2 ? .zero : SIMD4(coat[1],0.57)
    }
    mutating func taste(_ color: SIMD3<Float>?) {
        sniffing=false
        coatBefore=pose.first
        otherBefore=pose.second
        fedAt=elapsed
        if let color {
            coat = [color] + coat.prefix(1)
            if coatBefore.w==0 {coatBefore=SIMD4(color,0)}
            if otherBefore.w==0 && coat.count==2 {otherBefore=SIMD4(coat[1],0)}
            wake()
            nextWalk=elapsed+8
            petUntil=elapsed+0.9
            leaning = -1
            sparkleAt=elapsed
            spring(peak:0.12)
        } else {
            coat.removeAll()
        }
    }
    private mutating func shiftColors(_ age: Float) {
        // The first tint blossoms over the crown. The earlier one settles
        // on the other cheek so the two hues never average into grey.
        let a=smooth(0,1.45,age)
        let b=smooth(0.18,2.4,age)
        let bloom=1-smooth(1.45,3.7,age)
        var first=coatBefore
        var second=otherBefore
        first.w=0
        second.w=0
        if let newest=coat.first {first=SIMD4(newest,0.81+0.19*bloom)}
        if coat.count==2 {second=SIMD4(coat[1],0.57)}
        pose.first = coatBefore + (first-coatBefore)*a
        pose.second = otherBefore + (second-otherBefore)*b
    }

    mutating func interact(_ action:String, x:Float, y:Float) {
        let p=SIMD2<Float>(x*2-1,y*2-1)
        switch action {
        case "listen", "think", "calm", "happy", "curious", "comfort", "shy":
            wake()
            chatting=true
            thinking=action=="think"
            stepCount=0
            distance=0
            petUntil = -9
            curiousUntil = -10
            switch action {
            case "happy":
                sparkleAt=elapsed
                petUntil=elapsed+0.68
                leaning=1
                spring(peak:0.165)
            case "comfort", "shy":
                heartAt=elapsed
                leaning=action=="comfort" ? -1:1
                petUntil=elapsed+(action=="comfort" ? 1.85:1.2)
            case "curious": curiousUntil=elapsed+1.8
            default: break
            }
        case "quiet":
            chatting=false
            thinking=false
            curiousUntil = -10
            nextWalk=elapsed+5
        case "sniff":
            if !sniffing {wake()}
            sniffing=true
            target=p
            petUntil = -9
            nextWalk=elapsed+5
            distance=0
        case "sniffEnd":
            sniffing=false
        case "leave":
            hover=false
            sniffing=false
            direction=0
            lastTouch=elapsed
        case "move":
            if !hover && elapsed-lastTouch>1.0 {
                learnedThisVisit=false
                if !playing && abs(preference)>=3 && elapsed-lastWelcome>8 {
                    leaning=preference>0 ? 1 : -1
                    lastWelcome=elapsed
                    petUntil=elapsed+0.94
                    heartAt=elapsed
                }
            }
            if !hover || elapsed-lastMove>0.58 {
                direction=0
                origin=p.x
                strokeStart=elapsed
            }
            let delta=p.x-target.x
            hover=true
            wake()
            stepCount=0
            nextWalk=elapsed+8
            lastMove=elapsed
            lastTouch=elapsed
            brush=min(1,max(-1,brush*0.52+delta*6.5))
            if direction==0 {
                if abs(p.x-origin)>0.089 {
                    direction = p.x>origin ? 1 : -1
                    extreme=p.x
                }
            } else if (p.x-extreme)*direction>0 {
                extreme=p.x
            } else if (p.x-extreme)*direction < -0.074, elapsed-strokeStart>0.06 {
                leaning=(origin+extreme)<0 ? -1:1
                if !learnedThisVisit && !playing && abs(origin+extreme)>0.24 {
                    preference=min(5,max(-5,preference+Int(leaning)))
                    learnedThisVisit=true
                }
                if elapsed-strokeStart>0.42 && elapsed-heartAt>2.5 {heartAt=elapsed}
                direction = -direction
                origin=extreme
                extreme=p.x
                petUntil=elapsed+1.25
            }
            target=p
        case "down","drag":
            wake()
            lastTouch=elapsed
            target=p
            if action=="down" {
                strokeStart=elapsed
                heldClose=false
                leaning=p.x>0 ? 1 : -1
            }
            held=true
            hover=true
            dragging=action=="drag"
            stepCount=0
            distance=0
            launch = -10
        case "tap","drop","jump","wake":
            wake()
            held=false
            dragging=false
            nextWalk=elapsed+10
            stepCount=0
            if action=="drop" {
                landing=elapsed
                offset=0
                heading = -1
            } else if action=="tap" && elapsed-strokeStart>0.62 {
                petUntil=elapsed+1.4
                leaning=p.x>0 ? 1:-1
                if !heldClose {heartAt=elapsed}
                spring(peak:0.107)
            } else if action != "wake" {
                spring(peak:action=="jump" ? 0.205:0.151)
            }
        case "tickle":
            guard !held && elapsed-tickleAt>0.85 else {break}
            wake()
            nextWalk=elapsed+6
            tickleAt=elapsed
            leaning=p.x>0 ? 1 : -1
            petUntil=elapsed+0.72
            sparkleAt=elapsed
            spring(peak:0.075)
        case "serve","returning","catch":
            wake()
            playing=true
            ballSide=p.x>0 ? 1 : -1
            stepCount=0
            distance=0
            returning=action=="returning"
            if action=="catch" {
                petUntil=elapsed+0.42
                landing=elapsed
                leaning=ballSide
                heartAt=elapsed
            } else {
                throwAt=elapsed
                petUntil = -9
                if action=="serve" {spring(peak:0.105)}
            }
        case "end":
            playing=false
            nextWalk=elapsed+6
        case "nap": rest(60)
        default: break
        }
    }

    mutating func update(_ seconds:Float, step:(Float)->Float) {
        let dt=max(0,min(0.085,seconds))
        elapsed+=dt
        let t=elapsed
        if t>nextNap && !held && !playing && !sniffing && !chatting && t-lastMove>6 {rest(random(15,30))}
        if held && !dragging && !heldClose && t-strokeStart>0.62 {
            heldClose=true
            heartAt=t
        }
        if t-fedAt<4 {shiftColors(t-fedAt)}
        pose.effects.x=max(0,1-(t-heartAt)/1.48)
        pose.effects.y=max(0,1-(t-sparkleAt)/1.32)
        let asleep=t<sleepUntil
        let inside=hover && t-lastMove<4.0
        let rubbing=t<petUntil || (held && !dragging && t-strokeStart>0.36)
        if t>nextLook {
            let sign:Float=random(0,1)>0.5 ? 1:-1
            look=SIMD2<Float>(sign*random(0.10,0.73),random(-0.51,0.39))
            nextLook=t+random(2.3,5.8)
        }
        if t>nextWalk && !hover && !held && !asleep && roaming && !rubbing && !playing && !sniffing && !chatting {
            if stepCount==0 {
                if abs(offset)>0.11 { heading=offset>0 ? -1:1 }
                stepCount=random(0,1)>0.3 ? 2:1
            }
            stepCount-=1
            let span=heading*random(0.135,0.216)
            spring(peak:random(0.089,0.144),span:span)
            nextWalk=t+(stepCount>0 ? 0.64:random(14,26))
        }
        let phase=(t-launch)/0.416
        let f=min(1,max(0,phase))
        let airborne=4*f*(1-f)
        let squat=smooth(-0.31,-0.09,phase)*(1-smooth(-0.09,0.12,phase))
        let since=t-landing
        let handoff=since<0.60 ? sin(since*22)*exp(-since*7.5) : 0
        let touchdown=smooth(0.85,1.10,phase)*(1-smooth(1.10,1.4,phase))
        if f>0 && f<=1 && distance != 0 && roaming && !held {
            let dest=distance*smooth(0,1,f)
            let dx=dest-travel
            if abs(dx)>0.000001 {
                let actual=step(dx)
                offset+=actual
                if abs(dx-actual)>0.0001 {heading = -heading; distance=0}
            }
            travel=dest
            if f>=1 {distance=0}
        }
        if !roaming {stepCount=0; distance=0}
        let jumping=smooth(-0.35,0.21,phase)*(1-smooth(0.67,1.21,phase))
        let drift=distance*jumping
        let focus:SIMD2<Float> = inside ? target*SIMD2<Float>(1.50,1.19) : look
        var gaze=focus
        if chatting && !inside && !held {
            gaze=SIMD2(thinking ? 0.54*sin(t*2.8) : look.x*0.45, thinking ? -0.86 : -0.45)
        }
        if playing && !held {
            let flight=min(1,(t-throwAt)/(returning ? 0.56:0.50))
            gaze=SIMD2(ballSide*0.96,0.54-0.65*sin(.pi*flight))
        }
        if sniffing { gaze=SIMD2(target.x*1.45,target.y-0.26) }
        gaze.x+=2.35*drift
        if asleep {gaze=SIMD2<Float>(0,0)}
        let z=damp(pose.motion.y,asleep ? 1:0,asleep ? 0.52:0.19,dt)
        content=damp(content,rubbing ? 1:0,rubbing ? 0.096:0.24,dt)
        let happy=content*(1-z)
        let bob=sin(t*2.02+0.19*sin(t*0.65))
        let breathing=(0.019+z*0.016)*bob+0.006*sin(t*3.98)
        var squash:Float=z*0.268+breathing+happy*0.066
        if held {squash += dragging ? -0.027:0.115}
        pose.figure.x=damp(pose.figure.x,squash,0.091,dt)
        let liftTarget:Float=sniffing ? 0.09+0.028*sin(t*14) : (dragging ? 0.105:(happy*0.033))
        pose.frame.w=damp(pose.frame.w,liftTarget,0.077,dt)
        pose.frame.z=damp(pose.frame.z,happy*leaning*0.089+gaze.x*0.023,0.155,dt)
        let idleLean:Float = -0.082 + 0.075*sin(t*0.83)+0.066*sin(t*1.75)
        let sweetLean:Float = (leaning==0 ? -1:leaning)*(0.28+0.057*sin(t*5.4))
        let tip=(idleLean+gaze.x*0.16)*(1-happy)+happy*sweetLean
        let question:Float = t<curiousUntil ? 0.36 : (thinking ? 0.18*sin(t*2.8) : 0)
        let tilt=(tip+question)*(1-z)-z*0.052+drift*1.22
        pose.figure.y=damp(pose.figure.y,tilt,0.17,dt)
        pose.figure.z=damp(pose.figure.z,gaze.x*0.218,0.121,dt)
        pose.figure.w=damp(pose.figure.w,gaze.y*0.178-happy*0.073,0.129,dt)
        let blink=1-smooth(0.008,0.109,abs(t-nextBlink))
        if t>nextBlink+0.14 { nextBlink=t+random(2.35,5.6) }
        let shut=max(happy, max(z, blink))
        pose.face=SIMD4(1-smooth(0.07,0.91,shut),happy,gaze.x,gaze.y)
        pose.paw.x=damp(pose.paw.x,target.x,0.043,dt)
        pose.paw.y=damp(pose.paw.y,target.y,0.043,dt)
        let pressing:Float=held ? 0.96:(inside && t-lastTouch<0.2 ? (rubbing ? 0.96:0.41):0)
        pose.paw.z=damp(pose.paw.z,pressing,0.118,dt)
        pose.paw.w=damp(pose.paw.w,brush,0.071,dt)
        brush*=exp(-dt*7.7)
        pose.motion=SIMD4(-drift*4.4,z,happy,airborne)
        pose.frame.x=t
        // Jump and landing are ballistic, separate from the slow breath spring.
        impulse=SIMD2(airborne*lift,0.116*squat+0.119*touchdown+0.20*handoff-0.029*airborne)
    }
    private var impulse=SIMD2<Float>(0,0)
    var frame: Pose {
        var p=pose
        p.frame.w+=impulse.x
        p.figure.x+=impulse.y
        let age=elapsed-tickleAt
        if age<0.84 {
            let wiggle=sin(age*27)*(1-smooth(0.22,0.84,age))
            p.figure.y+=0.31*wiggle
            p.frame.z+=0.073*wiggle
            p.motion.x-=0.76*wiggle
        }
        return p
    }
}
