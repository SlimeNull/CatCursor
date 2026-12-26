import Foundation

@main
struct AnimationTests {
  static func checkRest(_ rig: Rig, fps: Int) {
    let point = Point(450, 300)
    var pet = Animator(rig: rig, point: point, now: 0, scale: rig.scale)
    var sleepStart: Double?
    for frame in 1...5*fps {
      let t = Double(frame) / Double(fps)
      pet.advance(to: point, now: t, bounds: Point(1200, 900), scale: rig.scale, dragging: false)
      if frame == fps + fps/6 {
        precondition(pet.motion == .sit && pet.isTransitioning)
        let standing = rig.pose(.idle, at: 1).pelvis.y
        let seated = rig.pose(.sit, at: 1.0/6).pelvis.y
        precondition(abs(pet.pose.pelvis.y - (standing + seated) / 2) < 1.5)
      }
      if frame == fps * 3 / 2 { precondition(pet.isTransitioning, "tail still settling") }
      if frame == fps * 2 { precondition(!pet.isTransitioning && pet.motion == .sit) }
      if frame == fps * 7 / 3 {
        precondition(pet.motion == .lieDown)
        let expected = rig.pose(.lieDown, at: rig.duration(.lieDown) * rig.sitAt + t - 2.2)
        precondition(abs(pet.pose.pelvis.y - expected.pelvis.y) < 1)
      }
      if pet.motion == .sleep && sleepStart == nil { sleepStart = t }
    }
    let expected = 2.2 + rig.duration(.lieDown) * (1 - rig.sitAt)
    precondition(abs((sleepStart ?? 0) - expected) <= 2 / Double(fps))

    for distance in [10.0, 80.0] {
      var waking = pet
      let fast = distance > 26
      let duration = fast ? 0.26 : rig.duration(.wake)
      for frame in 0...(Int(ceil(duration * Double(fps))) + 3) {
        let t = Double(frame) / Double(fps)
        let dx = frame < 3 ? Double(frame * 2) : distance
        waking.advance(to: point + Point(dx, 0), now: 5 + t, bounds: Point(1200, 900),
                       scale: rig.scale, dragging: false)
        let elapsed = Double(frame - 3) / Double(fps)
        if frame < 3 { precondition(waking.isSleeping) }
        else if elapsed < duration - 1e-8 { precondition(waking.motion == .wake) }
        if frame == 3 + fps / 5 {
          let time = fast ? elapsed * rig.duration(.wake) * rig.riseAt / duration : elapsed
          let expected = rig.pose(.wake, at: time)
          precondition(abs(waking.pose.pelvis.y - expected.pelvis.y) < 0.001)
        }
      }
      waking.advance(to: point + Point(distance, 0), now: 5 + duration + 4 / Double(fps),
                     bounds: Point(1200, 900), scale: rig.scale, dragging: false)
      precondition(waking.motion != .wake && waking.motion != .sit)
    }

    // A second, fast move can interrupt a leisurely wake.
    for (i, dx) in [7.0, 22.0].enumerated() {
      pet.advance(to: point + Point(dx, 0), now: 5 + Double(i+1)/Double(fps),
                  bounds: Point(1200, 900), scale: rig.scale, dragging: false)
      precondition(pet.motion == .wake)
    }
    pet.advance(to: point + Point(22, 0), now: 5.4, bounds: Point(1200, 900),
                scale: rig.scale, dragging: false)
    precondition(pet.motion != .wake)
  }

  static func main() throws {
    let dir = URL(fileURLWithPath: "Assets/Poses")
    for name in ["cat", "dog", "pug", "dachshund", "hamster", "rabbit"] {
      let rig = try Rig.load(name, from: dir)
      for motion in Motion.allCases {
        for step in 0...120 {
          let s = rig.pose(motion, at: Double(step) * rig.duration(motion) / 120)
          precondition(s.points.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
        }
      }
      for fps in [60, 120] {
        checkRest(rig, fps: fps)
        var now = 0.0
        var point = Point(150, 300)
        var pet = Animator(rig: rig, point: point, now: now, scale: rig.scale)
        var seen = Set<Motion>()
        func step(_ seconds: Double, dragging: Bool = false) {
          for _ in 0..<Int(seconds * Double(fps)) {
            now += 1 / Double(fps)
            pet.advance(to: point, now: now, bounds: Point(1200, 900), scale: rig.scale, dragging: dragging)
            seen.insert(pet.motion)
          }
        }
        step(0.2)
        point.x += 660
        step(0.35)
        precondition((point - pet.position).length < 60)
        step(5)
        precondition(pet.motion == .sleep)
        point.y += 100
        step(0.45)
        for paw in [Motion.pawLeft, .pawRight, .pawBoth, .roll] {
          pet.play(paw, now: now)
          step(0.2)
          precondition(pet.motion == paw)
        }
        for _ in 0..<fps {
          point.x += 100 / Double(fps)
          step(1.0 / Double(fps), dragging: true)
        }
        precondition(pet.motion == .stretch)
        precondition(sin(pet.yaw) > 0.99, "pet must face a horizontal drag")
        let ground = point + Point(0, 28 * rig.scale)
        precondition(abs(ground.y - pet.position.y) < 1)
        step(1)
        for distance in [100.0, 20.0] {
          for i in 0..<6 {
            point.x += i.isMultiple(of: 2) ? distance : -distance
            step(0.12)
          }
          step(4.5)
        }
        precondition(seen == Set(Motion.allCases), "missing \(Set(Motion.allCases).subtracting(seen))")
      }
      print(name, "all clips, 60 and 120 Hz passed")
    }
  }
}
