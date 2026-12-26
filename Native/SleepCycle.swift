import CoreGraphics
import Foundation

// The resting camera and sleep animation repeat every 3.6 seconds. Build
// just the frames actually shown, at the display's pixel density. Keep one
// cycle only, and discard it when the pet wakes or its appearance changes.
final class SleepCycle {
  let pet: Pet
  let size: Double
  let start: Double
  let duration: Double
  private let camera: Camera
  private var resolution = 0.0
  private struct Frame {
    let image: CGImage
    let rect: CGRect
  }
  private var images: [Frame?]
  var bytesUsed: Int {
    images.compactMap { $0?.image }.reduce(0) { $0 + $1.bytesPerRow * $1.height }
  }

  init(pet: Pet, size: Double, start: Double, camera: Camera, duration: Double) {
    self.pet = pet
    self.size = size
    self.start = start
    self.camera = camera
    self.duration = duration
    images = Array(repeating:nil, count:max(1,Int((12 * duration).rounded())))
  }

  func index(at time: Double) -> Int {
    Int(max(0, time - start) / duration * Double(images.count)) % images.count
  }

  func draw(_ index: Int, on brush: Painter, surface: Contour) {
    let ctx = brush.ctx
    let density = hypot(ctx.ctm.a, ctx.ctm.b)
    if density != resolution {
      resolution = density
      images = Array(repeating:nil, count:images.count)
    }
    // Integer pixel origin keeps Core Graphics on the same sample grid as
    // the live renderer. Include the shadow and floating sleep symbols.
    let halfWidth = ceil(96 * density), top = ceil(124 * density), bottom = ceil(44 * density)
    let width = Int(2 * halfWidth), height = Int(top + bottom)
    if images[index] == nil {
      let phase = duration * Double(index) / Double(images.count)
      let pose = surface.rig.pose(.sleep, at:phase)
      func paint(_ painter: Painter) {
        PetDrawing(pet:pet, surface:surface, pose:pose, camera:camera,
                   time:start+phase, brush:painter).draw()
      }
      // Match the live view's transform exactly. Changing the translation
      // before rasterization can change coverage at antialiased edges.
      let cx = ctx.ctm.tx, cy = ctx.ctm.ty
      guard cx >= halfWidth, cy >= bottom, cx.rounded() == cx, cy.rounded() == cy,
        let bitmap = CGContext(data:nil,width:Int(cx+halfWidth),height:Int(cy+top),bitsPerComponent:8,
        bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),
        bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
      else { paint(brush); return }
      bitmap.translateBy(x:cx,y:cy)
      bitmap.scaleBy(x:density,y:-density)
      paint(Painter(ctx:bitmap))
      images[index] = crop(bitmap, x:Int(cx-halfWidth), y:0, width:width, height:height,
                           center:CGPoint(x:cx,y:cy))
      if images[index] == nil { paint(brush); return }
    }
    guard let frame = images[index] else { return }
    ctx.saveGState()
    ctx.interpolationQuality = .none
    ctx.scaleBy(x:1/density, y:-1/density)
    ctx.draw(frame.image, in:frame.rect)
    ctx.restoreGState()
  }

  // Only retain the nontransparent pixels. CGImage.cropping would keep
  // the entire source bitmap alive. This scan runs once per cached frame.
  private func crop(_ bitmap: CGContext, x: Int, y: Int, width: Int, height: Int,
                    center: CGPoint) -> Frame? {
    guard let src = bitmap.data, let space = bitmap.colorSpace else { return nil }
    var left = x+width, right = x-1, first = y+height, last = y-1
    for row in y..<(y+height) {
      let pixels = src.advanced(by:row*bitmap.bytesPerRow).assumingMemoryBound(to:UInt32.self)
      var a = x, b = x+width-1
      while a <= b && pixels[a] == 0 { a += 1 }
      if a > b { continue }
      while pixels[b] == 0 { b -= 1 }
      left = min(left,a)
      right = max(right,b)
      first = min(first,row)
      last = row
    }
    let w = right-left+1, h = last-first+1
    guard w > 0, h > 0,
          let compact = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,
            bytesPerRow:0,space:space,bitmapInfo:bitmap.bitmapInfo.rawValue),
          let dst = compact.data else { return nil }
    for row in 0..<h {
      let offset = (first+row)*bitmap.bytesPerRow + left*4
      dst.advanced(by:row*compact.bytesPerRow).copyMemory(from:src.advanced(by:offset), byteCount:w*4)
    }
    guard let image = compact.makeImage() else { return nil }
    let rect = CGRect(x:Double(left)-center.x, y:Double(bitmap.height-last-1)-center.y,
                      width:Double(w), height:Double(h))
    return Frame(image:image, rect:rect)
  }
}
