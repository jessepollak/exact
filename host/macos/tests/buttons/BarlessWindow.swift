extension ExactMacAppDelegate {
  @MainActor func exerciseWindow() {
    applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
    guard let window, let host = sessionView else { fatalError("missing window") }
    defer { window.orderOut(nil) }
    window.layoutIfNeeded()
    func press(_ name: String, showing shown: String) {
      guard let id = host.testIds.first(where: { $0.value == name })?.key,
        host.performAccessiblePress(id)
      else { fatalError("press refused: \(name)") }
      window.layoutIfNeeded()
      precondition(host.testIds.values.contains(shown), "missing \(shown)")
    }
    func hasBack() -> Bool {
      window.toolbar?.items.contains { $0.itemIdentifier.rawValue == "exact.nav.back" } == true
    }
    let height = window.frame.height
    precondition(window.toolbar == nil, "the root has a toolbar")
    press("open-bare", showing: "bare")
    precondition(window.toolbar == nil, "a pushed barless route brought a toolbar")
    precondition(window.frame.height == height, "a pushed barless route moved the window")
    press("leave-bare", showing: "home")
    press("open-barred", showing: "barred")
    precondition(hasBack(), "a pushed route with a bar lost native Back")
    press("leave-barred", showing: "home")
    precondition(window.toolbar == nil && window.frame.height == height, "the toolbar stayed")
  }
}
