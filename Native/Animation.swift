import Foundation
import simd

typealias Joint = SIMD3<Double>
typealias Point = SIMD2<Double>

extension Point {
  var cg: CGPoint { CGPoint(x: x, y: y) }
  var length: Double { simd_length(self) }
}

struct Skeleton {
  var points: [Joint]
  var pelvis: Joint { points[0] }
  var spine: Joint { points[1] }
  var chest: Joint { points[2] }
  var neck: Joint { points[3] }
  var head: Joint { points[4] }
  func face(_ x: Double, _ y: Double, _ z: Double) -> Joint {
    head + points[5] * x + points[6] * y + points[7] * z
  }
  func ear(_ side: Int) -> (Joint, Joint) {
    let start = 8 + side * 2
    return (points[start], points[start + 1])
  }
  func leg(_ index: Int) -> ArraySlice<Joint> {
    let start = 12 + index * 5
    return points[start..<(start + 5)]
  }
  var tail: ArraySlice<Joint> { points[32..<45] }
  var eyes: Joint { points[45] }
  var expression: Joint { points[46] }
  var effects: Joint { points[47] }
  var shadow: Joint { points[48] }

  var root: Joint { points[49] }
  var upright: Double { points[50].x }
  var roll: Double { points[50].y }
  var gaze: Joint { points[51] }
  static let shapeOffset = 59

  func blended(with other: Skeleton, weight: Double) -> Skeleton {
    var result = self
    for i in points.indices { result.points[i] += (other.points[i] - points[i]) * weight }
    return result
  }
}

struct Rig: Decodable {
  let legs: LegDimensions
  let sitAt, riseAt: Double
  let scale: Double
  let skull: Joint
  struct Section: Decodable {
    let part, start, end, rim: Int
    var indices: ClosedRange<Int> { start...end }
  }
  let sections: [Section]
  let cheeks: [Joint]?
  let earMelt: Double
  let eye: Joint
  let headScale: Double
  let tail: Point
  private let clips: [String: Clip]

  private struct Clip: Decodable {
    let duration: Double
    let loop: Bool
    let frames: [[Joint]]
  }

  static func load(_ name: String, from directory: URL) throws -> Rig {
    let file = directory.appendingPathComponent(name + ".json")
    let rig = try JSONDecoder().decode(Rig.self, from: Data(contentsOf: file))
    let hasMuzzle = ["dog", "dachshund", "pug"].contains(name)
    guard rig.legs.lengths.count == 2, rig.legs.back.count == 2,
          let last = rig.sections.last, last.end >= (hasMuzzle ? 59 : 46), last.end < 150,
          rig.sections.filter({ $0.part == 0 && $0.start > 46 }).count <= 2,
          Set(rig.sections.map(\.part)) == Set(0...8),
          rig.sections.filter({ $0.rim == 3 }).map(\.part) == [7,8],
          rig.sections.filter({ (1...4).contains($0.part) }).count == 4,
          rig.sections.allSatisfy({ !(1...4).contains($0.part) || $0.end - $0.start == 5 }),
          rig.sections.allSatisfy({ $0.start >= 0 && $0.start <= $0.end && $0.end <= last.end }),
          (0...1).contains(rig.sitAt), rig.riseAt > 0, rig.riseAt <= 1,
          rig.scale > 0, Motion.allCases.allSatisfy({ motion in
      guard let clip = rig.clips[motion.rawValue] else { return false }
      return clip.duration > 0 && clip.frames.count > 1 && clip.frames.allSatisfy { $0.count == Skeleton.shapeOffset + 3 * (last.end + 1) }
    }) else { throw CocoaError(.fileReadCorruptFile) }
    return rig
  }

  func duration(_ motion: Motion) -> Double { clips[motion.rawValue]!.duration }

  func pose(_ motion: Motion, at time: Double) -> Skeleton {
    let clip = clips[motion.rawValue]!
    let frames = clip.frames
    let t = max(time, 0) / clip.duration
    let phase = clip.loop ? t - floor(t) : min(1, t)
    let index = phase * Double(clip.loop ? frames.count : frames.count - 1)
    let base = Int(index) % frames.count
    let a = Skeleton(points: frames[base])
    let b = Skeleton(points: frames[(base + 1) % frames.count])
    return a.blended(with: b, weight: index - floor(index))
  }
}

enum Motion: String, CaseIterable {
  case idle, walk, run, sit, lieDown, sleep, wake, pawLeft, pawRight, pawBoth
  case spinFall, purr360, stretch, roll
}

// On stopping, the original controller walks the heading around the pointer
// at 95 model units/s and lets the body catch up before it can sit.
private struct RestTurn {
  static let reach = 41.8
  private let target: Double
  private var heading: Double
  private var velocity = 0.0
  private(set) var turning: Bool

  init(yaw: Double, point: Point, bounds: Point, scale: Double) {
    let angle = yaw.remainder(dividingBy: 2 * .pi)
    heading = angle
    func penalty(_ a: Double) -> Double {
      let x = point.x / scale - Self.reach * sin(a)
      let y = point.y / scale - Self.reach * cos(a) * Camera.sinElevation
      let edge = max(0, 20 - x, x - (bounds.x / scale - 20))
      return 0.06 * edge + (y > 60 && y < bounds.y / scale ? 0 : 50)
    }
    var best = angle
    if !(-1.35 < angle && angle < -0.5 && penalty(angle) == 0) {
      var cost = Double.infinity
      for i in -20...20 {
        let a = Double(i) * .pi / 20
        let turn = (a - angle).remainder(dividingBy: 2 * .pi)
        let score = abs(turn) + 3 * abs(a - min(-0.75, max(-1.1, a))) + penalty(a)
        if score < cost { best = angle + turn; cost = score }
      }
    }
    turning = abs(best - angle) > 0.25
    target = turning ? best : angle
  }

  mutating func advance(yaw: inout Double, dt: Double) {
    guard turning else { return }
    if abs((target - yaw).remainder(dividingBy: 2 * .pi)) < 0.03 {
      turning = false
      return
    }
    yaw = heading + (yaw - heading).remainder(dividingBy: 2 * .pi)
    let count = max(1, Int(ceil(dt / 0.006)))
    let step = dt / Double(count)
    let limit = 95 / Self.reach * step
    for _ in 0..<count {
      heading += min(limit, max(-limit, target - heading))
      let acceleration = 21 * 21 * (heading - yaw) - 42 * velocity
      velocity = min(17, max(-17, velocity + acceleration * step))
      yaw += velocity * step
    }
  }
}

// Coordinates are in display points, measured from the top left of the active screen.
struct Animator {
  let rig: Rig
  private(set) var position: Point
  private(set) var yaw = -Double.pi / 4
  private(set) var motion = Motion.idle
  private(set) var pose: Skeleton
  private var previous: Point
  private var lastMove: Double
  private var lastFrame: Double
  static let speedProjection = pow(Camera.sinElevation, 0.62)
  private static let faceAfter = 0.5, sitAfter = 1.0, lieAfter = 2.2
  private var restTurn: RestTurn?
  private var turnSteps: TurnSteps?
  private var phase = 0.0
  var isSleeping: Bool { motion == .sleep && transition == nil }
  var sleepPhase: Double { phase.truncatingRemainder(dividingBy:rig.duration(.sleep)) }
  private var hindStep = 0.0
  private var transition: Skeleton?
  var isTransitioning: Bool { transition != nil || restTurn?.turning == true || turnSteps?.moving == true }
  private var blendStart = 0.0
  private var blendDuration = 0.0
  private var action: Motion?
  private var actionEnd = 0.0
  private static let fastWakeDuration = 0.26
  private var fastWake = false
  private var wakeOrigin = Point.zero
  private var wakeSamples: [(time: Double, point: Point)] = []
  private var direction = 0.0
  private var strokeStart: Point
  private var lastTurn = -Double.infinity
  private var turns = 0
  private var cooldown = 0.0

  init(rig: Rig, point: Point, now: Double, scale: Double) {
    self.rig = rig
    position = point + Point(27, -10) * scale
    previous = point
    strokeStart = point
    lastMove = now
    lastFrame = now
    pose = rig.pose(.idle, at: 0)
  }

  // Limit settled poses to 30 Hz, without skipping the tick that starts
  // a turn, sit or lie-down, or counting a skipped tick in the blend.
  func canDeferRest(at now: Double) -> Bool {
    guard !isTransitioning, now - lastFrame < 1.0 / 30 - 0.001 else { return false }
    let deadline: Double
    switch motion {
    case .idle: deadline = restTurn == nil ? Self.faceAfter : Self.sitAfter
    case .sit: deadline = Self.lieAfter
    default: return false
    }
    return now - lastMove < deadline
  }

  mutating func play(_ next: Motion, now: Double) {
    if next == .roll && action == .roll && now < actionEnd { return }
    action = next
    actionEnd = now + rig.duration(next)
    lastMove = now
    if motion == next { phase = 0 }
  }

  private mutating func detectShake(_ point: Point, now: Double, scale: Double) {
    let delta = point - previous
    guard abs(delta.x) > 1.5, abs(delta.x) > abs(delta.y), now >= cooldown else { return }
    let sign = delta.x.sign == .minus ? -1.0 : 1.0
    if direction == 0 || now - lastTurn > 0.4 {
      strokeStart = previous
      lastTurn = now
      turns = 0
    } else if direction != sign {
      let distance = abs(previous.x - strokeStart.x) / scale
      let elapsed = now - lastTurn
      turns = distance >= 12 && elapsed < 0.38 ? turns + 1 : 0
      if turns >= 4 {
        play(distance > 55 && elapsed < 0.19 ? .spinFall : .purr360, now: now)
        cooldown = actionEnd + 0.5
        turns = 0
      }
      lastTurn = now
      strokeStart = previous
    }
    direction = sign
  }

  // A gentle nudge plays the full stretch. On a larger or faster move the
  // original plays just the rise, preserving progress if already waking.
  private mutating func updateWake(_ point: Point, now: Double) {
    let lying = motion == .lieDown && phase >= (rig.sitAt + 0.12) * rig.duration(.lieDown)
    if action == nil && (motion == .sleep || lying) {
      wakeOrigin = previous
      wakeSamples.removeAll(keepingCapacity: true)
      fastWake = false
      play(.wake, now: now)
    }
    guard action == .wake && !fastWake else { return }
    wakeSamples.removeAll { now - $0.time > 0.05 + 1e-8 }
    let speed = (point - (wakeSamples.first?.point ?? point)).length / 0.05
    wakeSamples.append((now, point))
    let distance = (point - wakeOrigin).length
    if distance > 26 || (distance > 8 && speed > 260) {
      fastWake = true
      let progress = motion == .wake ? phase / (rig.duration(.wake) * rig.riseAt) : 0
      actionEnd = now + Self.fastWakeDuration * max(0, 1 - progress)
      if progress >= 1 { action = nil }
    }
  }

  mutating func advance(to input: Point, now: Double, bounds: Point, scale: Double, dragging: Bool) {
    let dt = max(0, min(0.1, now - lastFrame))
    lastFrame = now
    if now >= actionEnd || dragging {
      if action == .wake { lastMove = now }
      action = nil
    }
    // Measure accumulated displacement from the resting pointer, so a
    // series of small trackpad events can still wake the pet.
    let threshold = motion == .sit ? 3.5 : (motion == .sleep || motion == .lieDown ? 5.0 : 0)
    let point = !dragging && action == nil && threshold > 0 && (input - previous).length <= threshold
      ? previous : input
    if point != previous || dragging || motion == .stretch {
      if !dragging {
        updateWake(point, now: now)
        detectShake(point, now: now, scale: scale)
      }
      lastMove = now
    }
    let movement = point - previous
    previous = point
    let quiet = now - lastMove
    // Measure heading in the ground plane. Raised paws are above the feet,
    // so the cursor's screen position alone would steer a drag straight up.
    let ground = point + Point(0, dragging ? 28 * scale : 0)
    let delta = ground - position
    let oldYaw = yaw, oldPosition = position
    let interrupted = turnSteps != nil && (turnSteps?.scale != scale || movement != .zero || action != nil || dragging)
    if interrupted {
      turnSteps = nil
    }
    let stretching = action == .wake && !fastWake
    if stretching {
      restTurn = nil
    } else if quiet > Self.faceAfter && action == nil && !dragging {
      if restTurn == nil {
        restTurn = RestTurn(yaw: yaw, point: point, bounds: bounds, scale: scale)
      }
      if restTurn?.turning == true && turnSteps == nil && motion == .idle {
        turnSteps = TurnSteps(pose: pose, scale: scale, position: position, yaw: yaw)
      }
      restTurn?.advance(yaw: &yaw, dt: dt)
    } else {
      restTurn = nil
      var targetAngle = yaw
      if dragging && movement.length > 0.1 {
        targetAngle = atan2(movement.x, movement.y / Camera.sinElevation)
      } else if delta.length > 5 * scale {
        // Look ahead along a moving pointer so the resting turn starts
        // from the direction of travel instead of a lagging heading.
        var aim = Point(delta.x, delta.y / Camera.sinElevation)
        if !dragging && dt > 0 && movement != .zero {
          let v = Point(movement.x, movement.y / Camera.sinElevation) / dt
          let speed = Point(v.x, v.y * Self.speedProjection).length / scale
          let t = min(1, max(0, (speed - 150) / 270))
          let lead = 0.045 + 0.07 * t*t*(3-2*t)
          aim += v * min(lead, 1.6 * RestTurn.reach * scale / v.length)
        }
        targetAngle = atan2(aim.x, aim.y)
      }
      let turn = (targetAngle - yaw).remainder(dividingBy: 2 * .pi)
      yaw += min(dt * 17, max(-dt * 17, turn * (1 - exp(-21 * dt))))
    }
    // Settle at the same radius used to compute the turn speed.
    let gap = dragging ? 56.0 : 36.0 + (RestTurn.reach - 36) * min(1, quiet / 0.12)
    var target = ground - Point(sin(yaw), cos(yaw) * Camera.sinElevation) * gap * scale
    let padding = Point(34, 82) * scale
    target = simd_clamp(target, padding, simd_max(padding, bounds - Point(34, 16) * scale))
    let offset = target - position
    let rate = dragging ? 30.0 : 15.0
    if turnSteps != nil && restTurn != nil { position = target }
    else if !stretching { position += offset * (1 - exp(-rate * dt)) }
    let speed = offset.length * rate / scale

    let next: Motion
    if dragging { next = .stretch }
    else if let action { next = action }
    else if restTurn?.turning == true { next = .idle }
    else if quiet > Self.lieAfter && motion == .sleep { next = .sleep }
    else if quiet > Self.lieAfter && motion == .lieDown {
      next = phase + dt >= rig.duration(.lieDown) ? .sleep : .lieDown
    }
    else if quiet > Self.lieAfter && motion == .sit { next = .lieDown }
    else if quiet > Self.sitAfter { next = .sit }
    else if restTurn != nil { next = .idle }
    else if speed > (motion == .run ? 130 : 185) { next = .run }
    else if speed > (motion == .walk ? 9 : 20) { next = .walk }
    else { next = .idle }

    // Carry the last walking stance through deceleration. Some paws may
    // still be settling when the turn starts half a second after input.
    if next == .idle && (motion == .walk || motion == .run) && quiet > 0.05 && turnSteps == nil {
      turnSteps = TurnSteps(pose: pose, scale: scale, position: oldPosition, yaw: oldYaw)
    }
    let changed = next != motion
    if changed || (interrupted && motion == .idle) {
      // Apply the foot constraints once, after blending the underlying clips.
      if next == .sit && turnSteps != nil {
        transition = rig.pose(.idle, at: phase)
      } else {
        transition = pose
      }
      blendStart = motion == .sleep ? now : now - dt
      switch next {
      case .sit: blendDuration = 0.34
      case .lieDown: blendDuration = 0.12
      case .sleep: blendDuration = 0.05
      case .wake: blendDuration = motion == .sleep ? 0.05 : 0.12
      case .idle: blendDuration = 0.17
      case .walk, .run: blendDuration = motion == .idle ? 0.13 : 0.11
      default: blendDuration = 0.105
      }
      // The clip begins standing. Continue from the seated pose instead
      // of replaying the first part and making the pet stand up again.
      phase = next == .lieDown ? rig.sitAt * rig.duration(.lieDown) : 0
      motion = next
    }
    switch motion {
    case .run, .walk:
      let stride = motion == .run ? 100.0 : 40.0
      phase += dt * rig.duration(motion) * min(4.6, max(0.8, speed / stride))
    case .wake:
      if !changed {
        phase += fastWake ? dt * rig.duration(.wake) * rig.riseAt / Self.fastWakeDuration : dt
      }
    case .sit, .lieDown, .sleep: if !changed { phase += dt }
    default: phase += dt
    }
    pose = rig.pose(motion, at: phase)
    if dragging && speed > 1 {
      // Keep the front paws on the ball while the hind legs walk.
      hindStep += dt * min(3.5, speed / 40) * rig.duration(.walk)
      let walk = rig.pose(.walk, at: hindStep)
      let amount = min(1, speed / 90)
      func blend(_ range: Range<Int>) {
        for i in range { pose.points[i] += (walk.points[i] - pose.points[i]) * amount }
      }
      blend(pose.leg(2).startIndex..<pose.leg(3).endIndex)
      for section in rig.sections where section.part == 3 || section.part == 4 {
        let start = Skeleton.shapeOffset + 3 * section.start
        blend(start..<(start + 3 * section.indices.count))
      }
    }
    if let old = transition { blend(from: old, elapsed: now - blendStart) }
    if motion == .idle || motion == .sit {
      let rotation = (yaw - oldYaw).remainder(dividingBy: 2 * .pi)
      turnSteps?.advance(pose: &pose, rig: rig, position: position, yaw: yaw,
                         displacement: position - oldPosition, rotation: rotation, dt: dt)
    } else {
      turnSteps = nil
    }
  }

  // CatController uses a quintic ease with a longer follow-through for
  // the tail. Keep its projected ellipsoids in sync with the tail joints.
  private mutating func blend(from old: Skeleton, elapsed: Double) {
    let tailDuration = 1.6 * blendDuration
    guard elapsed < tailDuration else { transition = nil; return }
    func weight(_ duration: Double) -> Double {
      let t = min(1, max(0, elapsed / duration))
      return t*t*t*(10 + t*(-15 + 6*t))
    }
    let tailWeight = weight(tailDuration)
    let target = pose
    pose = old.blended(with: target, weight: weight(blendDuration))
    func blendTail(_ range: Range<Int>) {
      for i in range {
        pose.points[i] = old.points[i] + (target.points[i] - old.points[i]) * tailWeight
      }
    }
    blendTail(target.tail.indices)
    for section in rig.sections where section.part == 5 {
      let start = Skeleton.shapeOffset + 3 * section.start
      blendTail(start..<(start + 3 * section.indices.count))
    }
  }
}

struct Camera {
  static let sinElevation = sin(22 * Double.pi / 180)
  static let cosElevation = cos(22 * Double.pi / 180)
  let sine: Double
  let cosine: Double
  init(_ yaw: Double) { sine = sin(yaw); cosine = cos(yaw) }
  func project(_ v: Joint) -> Point {
    Point(v.x * cosine + v.z * sine,
          (v.z * cosine - v.x * sine) * Self.sinElevation - v.y * Self.cosElevation)
  }
  func depth(_ v: Joint) -> Double {
    (v.z * cosine - v.x * sine) * Self.cosElevation + v.y * Self.sinElevation
  }
}
