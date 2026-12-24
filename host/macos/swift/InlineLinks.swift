import AppKit

// Recycled labels can share a bitmap. Keep link geometry with the receiving view.
struct MacInlineHits {
  private var size = CGSize.zero
  private var fragments: [(CGRect, UInt32)] = []
  // Set only when the app uses titles. Discarding the hits also removes their tooltips.
  var toolTips: AnyObject?

  @MainActor mutating func layout(_ view: SceneTextView) -> [(CGRect, UInt32)] {
    guard size != view.bounds.size else { return fragments }
    size = view.bounds.size
    fragments.removeAll(keepingCapacity: true)
    guard let label = view.label, label.runs.hasLinks else { return [] }
    let content = label.contentRect(view.bounds)
    let attr = view.readerText(label)
    let (lines, origins) = view.textLines(label, attr)
    let limit = origins.count
    let truncates =
      label.ellipsis && limit > 0
      && (limit < lines.count
        || CTLineGetTypographicBounds(lines[limit - 1], nil, nil, nil) > Double(content.width))
    for i in 0..<limit {
      let line: CTLine
      var origin = origins[i]
      if i == limit - 1 && truncates {
        let start = CTLineGetStringRange(lines[i]).location
        let end = macTruncationEnd(
          lines, from: i, width: content.width, text: attr.string as NSString)
        guard start >= 0 && start < end && end <= attr.length else { continue }
        let tail = attr.attributedSubstring(from: NSRange(location: start, length: end - start))
        let first = (tail.string as NSString).lineRange(for: NSRange(location: 0, length: 0))
        guard
          let (truncated, x) = macTruncatedLine(
            tail, first: first, in: content, alignment: label.alignment)
        else { continue }
        line = truncated
        origin.x = x
      } else {
        line = lines[i]
      }
      var activeId: UInt32?
      var minX: CGFloat = 0
      var maxX: CGFloat = 0
      var maxAscent: CGFloat = 0
      var maxDescent: CGFloat = 0
      var padTop: CGFloat = 0
      var padBottom: CGFloat = 0
      func flush() {
        guard let id = activeId, maxX > minX, maxAscent + maxDescent > 0 else { return }
        let rect = CGRect(
          x: origin.x + minX,
          y: origin.y - maxAscent - padTop,
          width: maxX - minX,
          height: maxAscent + maxDescent + padTop + padBottom)
        let visible = rect.intersection(content)
        if !visible.isEmpty { fragments.append((visible, id)) }
      }
      for run in CTLineGetGlyphRuns(line) as! [CTRun] where CTRunGetGlyphCount(run) > 0 {
        let attrs = CTRunGetAttributes(run) as NSDictionary
        guard let id = attrs[MacInlineRuns.linkKey] as? UInt32 else {
          flush()
          activeId = nil
          continue
        }
        var start = CGPoint.zero
        CTRunGetPositions(run, CFRange(location: 0, length: 1), &start)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = CGFloat(CTRunGetTypographicBounds(run, CFRange(), &ascent, &descent, nil))
        let pill = attrs[MacInlineRuns.pillKey] as? MacInlinePill
        if activeId == id {
          minX = min(minX, start.x)
          maxX = max(maxX, start.x + width)
          maxAscent = max(maxAscent, ascent)
          maxDescent = max(maxDescent, descent)
          padTop = max(padTop, pill?.padTop ?? 0)
          padBottom = max(padBottom, pill?.padBottom ?? 0)
        } else {
          flush()
          activeId = id
          minX = start.x
          maxX = start.x + width
          maxAscent = ascent
          maxDescent = descent
          padTop = pill?.padTop ?? 0
          padBottom = pill?.padBottom ?? 0
        }
      }
      flush()
    }
    return fragments
  }

  @MainActor mutating func fragment(in view: SceneTextView, at local: NSPoint) -> (CGRect, UInt32)? {
    layout(view).first { $0.0.contains(local) }
  }

  @MainActor mutating func link(in view: SceneTextView, at point: NSPoint) -> SceneLinkTextView? {
    guard view.label?.runs.joined != nil, !view.isHidden, view.frame.contains(point)
    else { return nil }
    let local = view.convert(point, from: view.superview)
    guard let (_, id) = fragment(in: view, at: local) else { return nil }
    var stack = view.subviews
    while let child = stack.popLast() {
      if let link = child as? SceneLinkTextView, link.nodeId == id {
        return link.isDisabled || link.pointerEventsNone || link.isHiddenOrHasHiddenAncestor
          ? nil : link
      }
      stack.append(contentsOf: child.subviews)
    }
    return nil
  }
}

extension SceneLinkTextView {
  override func accessibilityFrame() -> NSRect {
    guard bounds.isEmpty, let window, !isHiddenOrHasHiddenAncestor else {
      return super.accessibilityFrame()
    }
    var parent = superview
    while let view = parent as? SceneTextView {
      let rect = view.inlineHits.layout(view).reduce(CGRect.null) { frame, run in
        run.1 == nodeId ? frame.union(run.0) : frame
      }
      if !rect.isNull { return window.convertToScreen(view.convert(rect, to: nil)) }
      parent = view.superview
    }
    return super.accessibilityFrame()
  }
}

extension SceneTextView {
  override func accessibilityChildrenInNavigationOrder() -> [NSAccessibilityElementProtocol]? {
    // Sorting by frame moves zero-size text siblings ahead of their link.
    guard label?.runs.hasLinks == true else {
      return super.accessibilityChildrenInNavigationOrder()
    }
    return accessibilityChildren() as? [NSAccessibilityElementProtocol]
  }
}
