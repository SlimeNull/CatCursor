import Cocoa

extension App {
  func selfTest() {
    timer?.isPaused = true
    monitors.forEach(NSEvent.removeMonitor)
    monitors.removeAll()
    let laser = pointerMode != .system
    var passed = true
    func check(_ name: String, _ value: Bool) {
      print(name, value)
      if !value { passed = false }
    }
    sprite.display()
    check("pet \(pet.rawValue)", animator != nil && sprite.frames > 0 && panel.isVisible)
    check("opacity", abs(panel.alphaValue - Double(opacity) / 100) < 0.001)
    check("pointer mode", dot.isVisible == laser && hidden == (!keepPointer && supported))
    toggle()
    check("pause", !dot.isVisible && !panel.isVisible && !ball.isVisible && !hidden)
    toggle()
    timer?.isPaused = true
    check("resume", panel.isVisible && dot.isVisible == laser)
    let p = NSPoint(x: 400, y: 480)
    let q = NSPoint(x: 450, y: 480)
    // Discard the physical button state sampled while resuming the animation.
    move(testPoint: p, testLeft: false)
    move(.pawLeft, testPoint: p, testLeft: true)
    check("click", animator?.motion == .pawLeft && dot.isVisible == laser)
    if laser, let event = NSEvent.mouseEvent(
      with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
      context: nil, eventNumber: 0, clickCount: 0, pressure: 0)
    {
      self.event(event)
      let current = NSEvent.mouseLocation
      check("laser before next frame", abs(dot.frame.midX - current.x) < 1
        && abs(dot.frame.midY - current.y) < 1 && previous == p)
    }
    move(testPoint: q, testLeft: true)
    check("drag", dragging && !dot.isVisible && animator?.motion == .stretch && (ball.isVisible || sharedBall))
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
      self.move(testPoint: q, testLeft: true)
      self.sprite.display()
      let displayed = self.sharedBall ? !self.ball.isVisible && self.sprite.frames > 0
        : self.ball.isVisible && self.ballSprite.frames > 0
      check("yarn", self.yarn != nil && displayed)
      if let center = self.sprite.screenCenter, let position = self.animator?.position, let screen = self.screen {
        check("tracking", abs(center.x-screen.minX-position.x) < 1.01
          && abs(center.y-screen.maxY+position.y) < 1.01)
      } else { check("tracking",false) }
      self.move(testPoint: q, testLeft: false)
      check("drop", !self.dragging && self.dot.isVisible == laser && !self.sharedBall && self.ball.isVisible)
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
        self.move(testPoint: q, testLeft: false)
        check("fade", self.yarn == nil && !self.ball.isVisible)
        self.restore()
        if !passed { exit(1) }
        self.quit()
      }
    }
  }
}
