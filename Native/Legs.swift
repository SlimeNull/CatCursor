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
