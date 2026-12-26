import Foundation
import simd

struct LegDimensions: Decodable {
  let lengths: [Point]
  let front: Point
  let back: [Point]
  let paw, hindLift: Double
  let foot: Joint
}

private func unit(_ v: Joint, fallback: Joint = Joint(0, 0, 1)) -> Joint {
  let length = simd_length(v)
  return length > 1e-6 ? v / length : fallback
}

// Two-link IK used by CatRig for a paw placed independently of the torso.
// The slight extension keeps the knee bent even at the end of a long step.
private func solveLeg(hip: Joint, target: Joint, bend: Joint, lengths: Point) -> (Joint, Joint) {
  let delta = target - hip
  let distance = simd_length(delta)
  let reach = (lengths.x + lengths.y) * 0.985
  let bones = lengths * min(1.7, max(1, distance / reach))
  let axis = unit(delta, fallback: Joint(0, -1, 0))
  let length = min(distance, reach * 1.7)
  let paw = distance > length ? hip + axis * length : target
  let d = max(length, abs(bones.x - bones.y) + 0.5)
  var normal = bend - axis * simd_dot(bend, axis)
  let up = Joint(0, 1, 0)
  if simd_length(normal) < 0.05 { normal = up - axis * axis.y }
  let along = (bones.x*bones.x - bones.y*bones.y + d*d) / (2*d)
  let x = min(bones.x, max(-bones.x, along))
  let y = sqrt(max(0, bones.x*bones.x - x*x))
  return (hip + axis * x + unit(normal, fallback: up) * y, paw)
}

extension Skeleton {
  // Rebuild only the affected chain. Updating landmarks alone would leave
  // the silhouette, occlusion, markings and shadow in the original pose.
  mutating func placeFoot(_ index: Int, at goal: Joint, curl: Double, rig: Rig) {
    let front = index < 2
    var floor = goal
    if !front && floor.y > 0 { floor.y *= rig.legs.hindLift }
    let sign = index.isMultiple(of: 2) ? 1.0 : -1.0
    let base = leg(index).startIndex
    let hip = points[base]
    let spine = chest - pelvis
    let forward = unit(Joint(spine.x, 0, max(spine.z, -6) + 9 + 6 * upright))
    let side = Joint(forward.z, 0, -forward.x)
    let up = Joint(0, 1, 0)
    let target = floor + up * 4.6
    let axis = unit(target - hip, fallback: -up)
    let lateral = simd_dot(axis, side)
    let bias = simd_cross(axis, side) + (front ? up : forward) * (0.7 * lateral * lateral)
    let bend = (front ? -bias : bias) + side * (0.28 * sign)
    let dims = rig.legs
    let (knee, paw) = solveLeg(hip: hip, target: target, bend: bend, lengths: dims.lengths[front ? 0 : 1])
    let toe = unit(Joint(0.1 * sign, 0, 1) + forward * 0.6)
    let lifted = unit(unit(paw - knee, fallback: -up) + forward * (front ? 0.9 : 0))
    let t = min(1, max(0, (floor.y - 4) / 12))
    let tilt = unit(toe + (lifted - toe) * (0.85 * t*t*(3-2*t)), fallback: toe)
    let dir = unit(tilt + (Joint(0,-1,-0.25) - tilt) * (0.8 * curl), fallback: toe)
    let foot = paw + dir * 1.8 - up * 0.2
    points[base+1] = knee
    points[base+2] = paw
    points[base+3] = foot
    points[base+4] = foot + dir * 6.5
    points[55+index] = dir

    let start = hip + ((front ? chest : pelvis) - hip) * 0.22
    let control = knee * 1.7 - (hip + paw) * 0.35
    let radii = front ? dims.front : Point(dims.back[0].x, dims.back[1].x) * (1-upright)
      + Point(dims.back[0].y, dims.back[1].y) * upright
    for section in rig.sections where section.part == index + 1 {
      for i in section.start..<section.end {
        let u = Double(i-section.start) / Double(section.end-section.start-1)
        let a = (1-u)*(1-u), b = 2*u*(1-u), c = u*u
        let center = start * a + control * b + paw * c
        let r = radii.x * a + radii.y * b + dims.paw * c
        setShape(i, center, Joint(repeating: r*r), .zero)
      }
      let across = unit(simd_cross(up, dir), fallback: Joint(1,0,0))
      let squared = dims.foot * dims.foot
      let along = squared.y - squared.x, width = squared.z - squared.x
      let diagonal = Joint(repeating: squared.x) + dir * dir * along + across * across * width
      func products(_ v: Joint) -> Joint { Joint(v.x*v.y, v.x*v.z, v.y*v.z) }
      setShape(section.end, foot, diagonal, products(dir) * along + products(across) * width)
    }
    // The rabbit's extra hind pads are separate body sections.
    if !front {
      var side = 2
      for pad in rig.sections where pad.part == 0 && pad.start > 46 {
        if side != index { side += 1; continue }
        setShape(pad.start, foot - dir, Joint(repeating: 4.4*4.4), .zero)
        setShape(pad.end, foot + dir * 7, Joint(repeating: 3.9*3.9), .zero)
        break
      }
    }
  }

  private mutating func setShape(_ i: Int, _ center: Joint, _ diagonal: Joint, _ cross: Joint) {
    let offset = Self.shapeOffset + 3*i
    points[offset] = center
    // CatRig flattens grounded ellipsoids and widens them slightly.
    let ratio = min(1, max(0.3, (center.y - root.y) / sqrt(diagonal.y)))
    let spread = ratio < 1 ? pow(ratio, -0.22) : 1
    points[offset+1] = diagonal * Joint(spread*spread, ratio*ratio, spread*spread)
    points[offset+2] = cross * Joint(ratio*spread, spread*spread, ratio*spread)
  }
}

// Foot targets live in the horizontal ground plane. A planted foot stays
// put while the torso moves around it, until it needs to take a step.
struct TurnSteps {
  private struct Step {
    let from: Point
    let height, duration: Double
    var target: Point?
    var progress = 0.0
  }
  private struct Foot {
    var position: Point
    var step: Step?
    var lift = 0.0
    var curl = 0.0
  }
  private var feet: [Foot]
  let scale: Double
  var moving: Bool { feet.contains { $0.step != nil } }

  private static func rotate(_ p: Point, _ c: Double, _ s: Double) -> Point {
    Point(p.x*c + p.y*s, p.y*c - p.x*s)
  }

  private static func ground(_ p: Point, scale: Double) -> Point {
    Point(p.x, p.y / Camera.sinElevation) / scale
  }

  private static func stance(_ pose: Skeleton, _ i: Int) -> Joint {
    let leg = pose.leg(i)
    return leg[leg.startIndex + 2] - Joint(0, 4.6, 0)
  }

  init(pose: Skeleton, scale: Double, position: Point, yaw: Double) {
    self.scale = scale
    let center = Self.ground(position, scale: scale)
    feet = (0..<4).map { i in
      let p = Self.stance(pose, i)
      return Foot(position: center + Self.rotate(Point(p.x,p.z), cos(yaw), sin(yaw)))
    }
  }

  mutating func advance(pose: inout Skeleton, rig: Rig, position: Point, yaw: Double,
                        displacement: Point, rotation: Double, dt: Double) {
    guard dt > 0 else { return }
    let velocity = Self.ground(displacement, scale: scale) / dt
    let angularSpeed = abs(rotation) / dt
    let projection = Animator.speedProjection
    let speed = hypot(velocity.x, velocity.y * projection)
    let duration = min(0.17, max(0.09, 0.17 - (speed + 20 * angularSpeed) * 0.0002))
    let threshold = speed < 14 && angularSpeed < 0.6 ? 2.2 : 9.0
    let center = Self.ground(position, scale: scale)
    let c = cos(yaw), s = sin(yaw)
    var active = feet.reduce(0) { $0 + ($1.step == nil ? 0 : 1) }
    var candidates: [(index: Int, distance: Double)] = []
    for i in feet.indices {
      let base = Self.stance(pose, i)
      let neutral = center + Self.rotate(Point(base.x,base.z), c, s)
      // Let the clip control paws that are already airborne.
      if base.y > 0.9 {
        feet[i] = Foot(position: neutral)
        continue
      }
      if var step = feet[i].step {
        step.progress = min(1, step.progress + dt / step.duration)
        let t = step.progress
        // Predict a landing point while lifting, then lock it before touchdown.
        let lead = simd_clamp(velocity * (step.duration * 0.6), Point(repeating:-14), Point(repeating:14))
        let goal = neutral + lead
        let lock = min(1, max(0, (t-0.35)/0.35))
        let target = goal + ((step.target ?? goal) - goal) * (lock*lock*(3-2*lock))
        step.target = target
        feet[i].position = step.from + (target - step.from) * (t*t*(3-2*t))
        let arc = t < 1 ? sin(.pi*t) : 0
        feet[i].lift = step.height * arc
        feet[i].curl = 0.5 * arc
        feet[i].step = t < 1 ? step : nil
      } else {
        let delta = feet[i].position - neutral
        let distance = hypot(delta.x, delta.y * projection)
        if distance > threshold { candidates.append((i, distance)) }
      }
      let local = Self.rotate(feet[i].position - center, c, -s)
      let goal = Joint(local.x, base.y + feet[i].lift, local.y)
      pose.placeFoot(i, at: goal, curl: feet[i].curl, rig: rig)
    }

    // Prefer the foot furthest out of place. Keep one support per
    // pair of legs unless a leg would stretch beyond the controller's step limit.
    for (i, distance) in candidates.sorted(by: { $0.distance > $1.distance }) {
      let urgent = distance > 17
      guard urgent || (active < 2 && feet[i ^ 1].step == nil) else { continue }
      feet[i].step = Step(from: feet[i].position, height: min(9, 3 + 0.35 * distance),
                          duration: urgent ? duration * 0.75 : duration)
      active += 1
    }
  }
}
