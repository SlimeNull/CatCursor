import Cocoa

// Small independent windows avoid allocating a transparent full-screen surface.
final class SpriteView: NSView {
  override var isFlipped: Bool { true }
  private var drawingCenter = CGPoint.zero
  private var anchor: CGPoint?
  private var display: CGRect?
  private var render: ((Painter) -> Void)?
  private(set) var frames = 0
  private(set) var worstInterval = 0.0
  private var lastDraw = 0.0

  func resetSprite() {
    anchor = nil
    display = nil
    render = nil
  }

  func resetStats() {
    lastDraw = 0
    frames = 0
    worstInterval = 0
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    ctx.clear(dirtyRect)
    ctx.translateBy(x: drawingCenter.x, y: drawingCenter.y)
    render?(Painter(ctx: ctx))
    let now = CACurrentMediaTime()
    if lastDraw > 0 { worstInterval = max(worstInterval, now - lastDraw) }
    lastDraw = now
    frames += 1
  }

  // Screen coordinates of the rendered center, including in-window motion.
  var screenCenter: CGPoint? {
    guard let window else { return nil }
    return CGPoint(x:window.frame.minX+drawingCenter.x, y:window.frame.maxY-drawingCenter.y)
  }

  func show(at point: Point, on screen: CGRect, extent: Double, render: @escaping (Painter) -> Void) {
    guard let window else { return }
    self.render = render
    let origin = CGPoint(x: screen.minX + point.x - bounds.midX,
                         y: screen.maxY - point.y - bounds.midY)
    // Smaller pets only need a fraction of the overlay. Use that spare
    // margin for motion, keeping the same clipping bounds as the largest pet.
    let travel = max(0, floor(bounds.midX - extent))
    let target = CGPoint(x:floor(origin.x), y:floor(origin.y))
    let base = anchor ?? target
    let dx = target.x - base.x, dy = target.y - base.y
    if anchor == nil || display != screen || !window.isVisible || abs(dx) > travel || abs(dy) > travel {
      display = screen
      anchor = target
      drawingCenter = CGPoint(x:bounds.midX,y:bounds.midY)
      window.setFrameOrigin(target)
    } else {
      drawingCenter = CGPoint(x:bounds.midX+dx,y:bounds.midY-dy)
    }
    needsDisplay = true
    if !window.isVisible { window.orderFrontRegardless() }
  }
}
