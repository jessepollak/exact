extension SessionView {
  func updateHover(_ hit: NSView?, windowPoint: NSPoint? = nil) {
    // A nested action can own the click while its row owns hover.
    var candidate = hit
    var nextId: UInt32?
    var nextView: SceneBoxView?
    while let view = candidate, view !== self {
      if macScrollIsLive(view) {
        nextId = nil
        nextView = nil
        break
      }
      if nextId == nil, let box = view as? SceneBoxView, box.listensHover,
        !box.isDisabled, !box.pointerEventsNone
      {
        nextId = box.nodeId
        nextView = box
      }
      candidate = view.superview
    }
    let previous = hoveredNode
    hoveredNode = nextId
    guard previous != nextId, let session, let snapshot else { return }

    var rect: CGRect?
    if let nextView {
      var parent = nextView.superview
      while let text = parent as? SceneTextView, let windowPoint {
        let local = text.convert(windowPoint, from: nil)
        if let (fragment, id) = text.inlineHits.fragment(in: text, at: local), id == nextView.nodeId {
          rect = text.convert(fragment, to: pointerRoot)
          break
        }
        parent = text.superview
      }
      if rect == nil, !nextView.bounds.isEmpty {
        rect = nextView.convert(nextView.bounds, to: pointerRoot)
      }
    }

    func post(_ id: UInt32?, _ event: SceneNativeEvent, _ frame: CGRect? = nil) -> Bool {
      guard let id, let node = snapshot.node(id), !snapshot.inert(id),
        node.flags & (SceneFlag.nativeHover | SceneFlag.disabled) == SceneFlag.nativeHover
      else { return false }
      let target = ExactSceneTarget(
        revision: snapshot.header.revision, node: id, generation: node.generation)
      let zoom = pointerRoot === self ? pageZoom.factor : 1
      let value = frame.map { "\($0.minX / zoom) \($0.minY / zoom) \($0.width / zoom) \($0.height / zoom)" } ?? ""
      return postAppNativeEvent(session, target, event.rawValue, value, snapshot)
    }
    // Deliver both edges on the same displayed revision.
    let left = post(previous, .hoverleave)
    let entered = post(nextId, .hoverenter, rect)
    if left || entered { take() }
  }
}
