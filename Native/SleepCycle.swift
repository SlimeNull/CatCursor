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
  private var images: [CGImage?]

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
      // Copy only the tight sprite rectangle. CGImage.cropping can retain
      // the full backing store of every source frame.
      guard let src = bitmap.data,
            let cropped = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,
              bytesPerRow:0,space:bitmap.colorSpace!,bitmapInfo:bitmap.bitmapInfo.rawValue),
            let dst = cropped.data else { paint(brush); return }
      for row in 0..<height {
        let offset = row*bitmap.bytesPerRow + Int(cx-halfWidth)*4
        dst.advanced(by:row*cropped.bytesPerRow).copyMemory(from:src.advanced(by:offset),byteCount:width*4)
      }
      images[index] = cropped.makeImage()
      if images[index] == nil { paint(brush); return }
    }
    guard let image = images[index] else { return }
    ctx.saveGState()
    ctx.interpolationQuality = .none
    ctx.scaleBy(x:1/density, y:-1/density)
    ctx.draw(image, in:CGRect(x:-halfWidth,y:-bottom,width:Double(width),height:Double(height)))
    ctx.restoreGState()
  }
}
