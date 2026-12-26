import Foundation

@main
struct TimingTests {
  struct Sample: Decodable {
    let fps: Int
    let x, y, sit, half, seated, lieDown, sleep: Double
  }

  static func main() throws {
    let rig = try Rig.load("cat", from: URL(fileURLWithPath: "Assets/Poses"))
    var count = 0
    var worst = 0.0
    while let line = readLine() {
      let s = try JSONDecoder().decode(Sample.self, from: Data(line.utf8))
      let start = Point(550, 400)
      let scale = 0.78 * rig.scale
      var pet = Animator(rig: rig, point: start, now: 0, scale: scale)
      var sit, half, seated, lieDown, sleep: Double?
      for frame in 0..<(5 * s.fps) {
        let now = Double(frame) / Double(s.fps)
        let point = start + Point(s.x, s.y) * min(1, 2 * now)
        if now > 0.5 && pet.canDeferRest(at: now) { continue }
        pet.advance(to: point, now: now, bounds: Point(1200, 900), scale: scale, dragging: false)
        let t = now - 0.5
        if pet.motion == .sit {
          if sit == nil { sit = t }
          if pet.pose.pelvis.y < 21 && half == nil { half = t }
          if pet.pose.pelvis.y < 14.1 && seated == nil { seated = t }
        }
        if pet.motion == .lieDown && lieDown == nil { lieDown = t }
        if pet.motion == .sleep { sleep = t; break }
      }
      let actual = [sit, half, seated, lieDown, sleep].compactMap { $0 }
      let expected = [s.sit, s.half, s.seated, s.lieDown, s.sleep]
      precondition(actual.count == expected.count)
      let error = zip(actual, expected).map { abs($0 - $1) }.max()!
      // Allow one 60 Hz frame, including floating-point boundary ties.
      precondition(error <= 1.0 / 60 + 1e-8, "Timing mismatch for \(s), got \(actual)")
      worst = max(worst, error)
      count += 1
    }
    precondition(count == 14)
    print(count, "stop sequences matched, maximum timing error", worst)
  }
}
