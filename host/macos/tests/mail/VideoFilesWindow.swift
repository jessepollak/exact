import AVKit

extension ExactMacAppDelegate {
  @MainActor func exerciseWindow() {
    let files = FileManager.default
    let clips = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent(Bundle.main.bundleIdentifier!).appendingPathComponent("clips")
    try? files.removeItem(at: clips)
    defer { try? files.removeItem(at: clips) }
    try! files.createDirectory(at: clips, withIntermediateDirectories: true)
    let bundled = Bundle.main.resourceURL!.appendingPathComponent("assets/clip.mp4")
    try! files.copyItem(at: bundled, to: clips.appendingPathComponent("clip.mp4"))
    try! Data("not a movie".utf8).write(to: clips.appendingPathComponent("damaged.mp4"))
    try! files.createSymbolicLink(
      at: clips.appendingPathComponent("linked.mp4"),
      withDestinationURL: clips.appendingPathComponent("clip.mp4"))

    applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
    guard let window, let host = sessionView, macCoreOffMain == expectsWorker else {
      fatalError("missing window or wrong owner")
    }
    func find(_ name: String) -> UInt32? { host.testIds.first { $0.value == name }?.key }
    func until(_ label: String, _ ready: () -> Bool) {
      let deadline = Date().addingTimeInterval(10)
      while !ready() {
        guard Date() < deadline else {
          fatalError("waiting for \(label), \(host.testIds.values.sorted())")
        }
        window.layoutIfNeeded()
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
      }
    }
    func video(_ name: String) -> SceneVideoView? {
      find(name).flatMap { host.views[$0] as? SceneVideoView }
    }
    until("the button") { find("show") != nil }
    guard host.performAccessiblePress(find("show")!) else { fatalError("press refused") }
    until("a playable file") {
      video("clip")?.player?.currentItem?.status == .readyToPlay
    }
    let clip = video("clip")!
    guard let face = clip.subviews.compactMap({ $0 as? AVPlayerView }).first else {
      fatalError("the file shows no transport")
    }
    until("a first frame") { face.isReadyForDisplay }
    for name in ["absent-error", "broken-error", "broken-loop-error-1", "refused-error"] {
      until(name) { find(name) != nil }
    }
    RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
    guard video("missing")!.player == nil, video("linked")!.player == nil,
      find("played-ok") != nil, find("broken-loop-error-1") != nil
    else { fatalError("a refused file plays, a good one failed, or a looped error fired twice") }
    print("video files passed")
  }
}
