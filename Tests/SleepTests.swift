import CoreGraphics
import Foundation

@main
struct SleepTests {
  static func main() throws {
    let side = 640
    let bitmap = CGContext(data:nil,width:side,height:side,bitsPerComponent:8,
      bytesPerRow:4*side,space:CGColorSpaceCreateDeviceRGB(),
      bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    let brush = Painter(ctx:bitmap)
    func snapshot(_ scale: Double, draw: () -> Void) -> Data {
      bitmap.clear(CGRect(x:0,y:0,width:side,height:side))
      bitmap.saveGState()
      bitmap.translateBy(x:320,y:320)
      bitmap.scaleBy(x:scale,y:-scale)
      draw()
      bitmap.restoreGState()
      return Data(bytes:bitmap.data!,count:4*side*side)
    }
    for pet in Pet.allCases {
      let rig = try Rig.load(pet.rigName, from: URL(fileURLWithPath:"Assets/Poses"))
      let surface = Contour(rig)
      let camera = Camera(-Double.pi/4)
      let duration = rig.duration(.sleep)
      let count = Int((duration*12).rounded())
      for size in [0.55,0.78,1.16] {
        let cycle = SleepCycle(pet:pet,size:size,start:100,camera:camera,duration:duration)
        for factor in [1.0,2.0] {
          let scale = factor * size * rig.scale
          for n in 0..<count {
            let phase = duration*Double(n)/Double(count)
            let t = 100+phase
            precondition(cycle.index(at:t+duration+0.001)==n)
            let direct = snapshot(scale) {
              PetDrawing(pet:pet,surface:surface,pose:rig.pose(.sleep,at:phase),
                         camera:camera,time:t,brush:brush).draw()
            }
            let first = snapshot(scale) { cycle.draw(n,on:brush,surface:surface) }
            let cached = snapshot(scale) { cycle.draw(n,on:brush,surface:surface) }
            precondition(first == cached && direct == cached, "sleep cache mismatch: \(pet), \(scale), \(n)")
          }
          let untrimmed = Int(ceil(192*scale)*ceil(168*scale))*4*count
          precondition(cycle.bytesUsed > 0 && cycle.bytesUsed < untrimmed)
          if factor == 2 { print(pet, size, "cached bytes", cycle.bytesUsed) }
        }
      }
      print(pet, "sleep cache and live drawing matched")
    }
  }
}
