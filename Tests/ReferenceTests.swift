import Foundation
import CoreGraphics

private struct Sample: Decodable {
  let pet, name: String
  let t, yaw: Double
  struct Foot: Decodable { let x, y, z, curl: Double }
  let feet: [Foot]?
  let paths: [[[Point]]]
}

// Compare the actual quadratic control points, including any separate loops
// between feet. The tolerance is in model coordinates before screen scaling.
@main
struct ReferenceTests {
  static func raster(_ path: CGPath, _ scale: Double) -> [UInt8] {
    let size = 512
    let ctx = CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:size,
                        space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0)!
    ctx.translateBy(x:256,y:180)
    ctx.scaleBy(x:scale,y:-scale)
    ctx.setFillColor(gray:1,alpha:1)
    ctx.addPath(path)
    ctx.fillPath()
    return Array(UnsafeBufferPointer(start:ctx.data!.assumingMemoryBound(to:UInt8.self),count:size*size))
  }

  static func main() throws {
    let directory = URL(fileURLWithPath: "Assets/Poses")
    var surfaces = [String:Contour]()
    var maximumError = 0.0
    var count = 0, changed = 0, covered = 0
    while let line = readLine() {
      let sample = try JSONDecoder().decode(Sample.self, from: Data(line.utf8))
      let name = ["orange","black"].contains(sample.pet) ? "cat" : sample.pet
      if surfaces[name] == nil { surfaces[name] = Contour(try Rig.load(name, from:directory)) }
      let surface = surfaces[name]!
      let rig = surface.rig
      let motion = Motion(rawValue:sample.name)!
      var pose = rig.pose(motion, at:sample.t * rig.duration(motion))
      if let feet = sample.feet {
        precondition(feet.count == 4)
        for (i, foot) in feet.enumerated() {
          pose.placeFoot(i, at: Joint(foot.x, foot.y, foot.z), curl: foot.curl, rig: rig)
        }
      }
      surface.update(pose,Camera(sample.yaw),pixelsPerUnit:2.32)
      for layer in 0...1 {
        let loops = surface.loops(surface.field, level:layer == 0 ? 3.1 : 0, passes:layer == 0 ? 6 : 1)
        let ref = sample.paths[layer]
        let label = "\(sample.pet) \(motion) phase \(sample.t) layer \(layer)"
        precondition(!ref.isEmpty && loops.map(\.count) == ref.map(\.count), "different contours: \(label)")
        for (a,b) in zip(loops.joined(),ref.joined()) {
          let error = (a-b).length
          precondition(error < 0.001, "\(label) deviated by \(error)")
          maximumError = max(maximumError,error)
        }
        let original = CGMutablePath()
        for loop in ref {
          original.move(to: ((loop.last! + loop[0])*0.5).cg)
          for (i,p) in loop.enumerated() {
            original.addQuadCurve(to: ((p+loop[(i+1)%loop.count])*0.5).cg,control:p.cg)
          }
          original.closeSubpath()
        }
        let native = surface.path(surface.field,level:layer == 0 ? 3.1 : 0,passes:layer == 0 ? 6 : 1)
        for s in [0.55,0.78,1.16] {
          let scale = s*rig.scale*2
          let expected = raster(original,scale), actual = raster(native,scale)
          for i in expected.indices where expected[i] != 0 || actual[i] != 0 {
            covered += 1
            if expected[i] != actual[i] { changed += 1 }
          }
        }
        count += 1
      }
    }
    precondition(count == 2 * (3038 + 7 * (Motion.allCases.count * 3 + 10)))
    print("Different antialias coverage: \(changed) / \(covered) pixels")
    precondition(covered > 0 && changed == 0, "reference silhouette mismatch")
    print("\(count) reference contours matched, maximum control point error \(maximumError)")
  }
}
