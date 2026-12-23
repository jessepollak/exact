extension ExactMacAppDelegate {
  @MainActor func exerciseWindow() {
    NSApp.appearance = NSAppearance(named: .aqua)
    applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
    guard let window, let host = sessionView else { fatalError("no window") }
    window.layoutIfNeeded()
    func node(_ name: String) -> UInt32 {
      guard let id = host.testIds.first(where: { $0.value == name })?.key else {
        fatalError("missing \(name) \(host.sessionError())")
      }
      return id
    }
    func control(_ name: String) -> SceneControlView {
      guard let view = host.views[node(name)] as? SceneControlView else {
        fatalError("no control \(name)")
      }
      return view
    }
    let active = control("active")
    let disabled = control("disabled")
    let none = control("none")
    precondition(active.acceptsFirstMouse(for: nil), "enabled control rejected first mouse")
    precondition(!disabled.acceptsFirstMouse(for: nil), "disabled control accepted first mouse")
    precondition(!none.acceptsFirstMouse(for: nil), "inert control accepted first mouse")
    let p = active.convert(NSPoint(x: active.bounds.midX, y: active.bounds.midY), to: nil)
    precondition(host.contentHit(at: p) === active, "active control is not its own hit")
    precondition(!window.isKeyWindow, "offscreen window unexpectedly key")
    func event(_ type: NSEvent.EventType) -> NSEvent {
      NSEvent.mouseEvent(
        with: type, location: p, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
        pressure: type == .leftMouseDown ? 1 : 0)!
    }
    active.mouseDown(with: event(.leftMouseDown))
    active.mouseUp(with: event(.leftMouseUp))
    disabled.mouseDown(with: event(.leftMouseDown))
    disabled.mouseUp(with: event(.leftMouseUp))
    guard host.snapshot?.text(node("log")) == "-A" else {
      fatalError("first click did not press: \(host.snapshot?.text(node("log")) ?? "missing")")
    }
  }
}
