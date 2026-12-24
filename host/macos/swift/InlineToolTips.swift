import AppKit

// An inline link has an empty frame. Its paragraph shows the title over the link's glyphs.
@MainActor final class MacInlineToolTips: NSObject, NSViewToolTipOwner {
  private weak var view: SceneTextView?
  private let titles: [(rect: CGRect, text: String)]
  private var tags: [NSView.ToolTipTag] = []

  private init(_ view: SceneTextView, _ titles: [(rect: CGRect, text: String)]) {
    self.view = view
    self.titles = titles
    super.init()
    // AppKit does not retain the owner. MacInlineHits does.
    tags = titles.map { view.addToolTip($0.rect, owner: self, userData: nil) }
  }

  deinit {
    MainActor.assumeIsolated {
      for tag in tags { view?.removeToolTip(tag) }
    }
  }

  func view(
    _ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
    userData data: UnsafeMutableRawPointer?
  ) -> String { text(at: point) ?? "" }

  func text(at point: NSPoint) -> String? {
    titles.first { $0.rect.contains(point) }?.text
  }

  static func update(_ view: SceneTextView) {
    var links: [UInt32: String] = [:]
    var stack = view.subviews
    while let child = stack.popLast() {
      if let link = child as? SceneLinkTextView, let title = link.toolTip {
        links[link.nodeId] = title
      }
      stack.append(contentsOf: child.subviews)
    }
    let titles =
      links.isEmpty
      ? []
      : view.inlineHits.layout(view).compactMap { rect, id in
        links[id].map { (rect: rect, text: $0) }
      }
    let old = view.inlineHits.toolTips as? MacInlineToolTips
    // AppKit can also ask for this update, so keep the areas that still match.
    if (old?.titles ?? []).elementsEqual(titles, by: ==) { return }
    view.inlineHits.toolTips = titles.isEmpty ? nil : MacInlineToolTips(view, titles)
  }

  static func invalidate(_ parent: NSView?) {
    var parent = parent as? SceneTextView
    while let view = parent {
      view.inlineHits.toolTips = nil
      view.needsLayout = true
      parent = view.superview as? SceneTextView
    }
  }
}

extension SceneTextView {
  // The paragraph's layout also calls this after its text or size changes.
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    MacInlineToolTips.update(self)
  }

  override func didAddSubview(_ subview: NSView) {
    super.didAddSubview(subview)
    MacInlineToolTips.invalidate(self)
  }

  override func willRemoveSubview(_ subview: NSView) {
    super.willRemoveSubview(subview)
    MacInlineToolTips.invalidate(self)
  }
}

extension SceneLinkTextView {
  override var toolTip: String? {
    get { super.toolTip }
    set {
      super.toolTip = newValue
      MacInlineToolTips.invalidate(superview)
    }
  }
}
