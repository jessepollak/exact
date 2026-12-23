import UIKit

private struct InlinePill: Hashable {
  let id: UInt32
  let color: UIColor?
  let radius, top, right, bottom, left: CGFloat
}

@MainActor
func paragraphOwner(_ host: SessionView, _ id: UInt32) -> Bool {
  host.snapshot.map { !paragraphChildren($0, id).isEmpty } ?? false
}

@MainActor
private func paragraphChildren(_ snapshot: Snapshot, _ id: UInt32) -> [UInt32] {
  guard let node = snapshot.node(id), node.kind == SceneKind.text.rawValue,
    node.flags & SceneFlag.pressable != 0
      || snapshot.node(snapshot.parent(id))?.kind != SceneKind.text.rawValue
  else { return [] }
  return snapshot.children(id)
}

@inline(__always) private func truncatedControl<T: UIView>(_: T?) -> Bool { false }
@MainActor
func spokenByParagraph(_ host: SessionView, _ id: UInt32, _ automation: Bool) -> Bool {
  if truncatedControl(host.views[id]) { return true }
  guard let snapshot = host.snapshot, host.views[id] is UILabel,
    snapshot.role(id) == .text, !(automation && host.testIdentifier(id) != nil)
  else { return false }
  var parent = snapshot.parent(id)
  while let at = UInt32(exactly: parent), snapshot.node(at)?.kind == SceneKind.text.rawValue {
    let next = snapshot.parent(at)
    let role = snapshot.role(at)
    if (role != .none && role != .text) || snapshot.node(next)?.kind != SceneKind.text.rawValue {
      return host.views[at]?.isAccessibilityElement == true
    }
    parent = next
  }
  return false
}

// Read the committed scene. Sibling labels can still hold the preceding revision.
@MainActor
func inlineParagraph(
  _ host: SessionView, _ id: UInt32, _ label: UILabel?, _ height: CGFloat?,
  _ direction: NSWritingDirection, _ hyphenate: Bool, _ white: UInt32
) -> NSAttributedString? {
  guard let snapshot = host.snapshot else { return nil }
  let children = paragraphChildren(snapshot, id)
  guard !children.isEmpty else { return nil }
  func isLink(_ node: UInt32) -> Bool {
    #if HREFS
      return snapshot.row(node, .href) as ExactSceneHref? != nil
    #else
      return false
    #endif
  }
  func ink(_ child: UInt32, _ linked: Bool) -> UIColor {
    #if HREFS
      if linked {
        let run: ExactSceneTextColour? = snapshot.row(child, .textcolour)
        return run.map { host.packedControlColour($0.light, $0.dark) } ?? .link
      }
    #endif
    #if APPEARANCE
      return host.labelInk(snapshot.row(child, .textcolour))
    #else
      return .label
    #endif
  }
  func pillFor(_ node: UInt32) -> InlinePill? {
    var color: UIColor?
    var radius: CGFloat = 0
    var (t, r, b, l): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
    #if APPEARANCE
      if let p: ExactScenePaint = snapshot.row(node, .paint) {
        if (p.background_light | p.background_dark) & 0xFF != 0 {
          color = host.packedColour(p.background_light, p.background_dark)
        }
        radius = CGFloat(max(0, p.top_left_x, p.top_right_x, p.bottom_right_x, p.bottom_left_x))
      }
    #endif
    #if NATIVE_HINTS
      if let e: ExactSceneFieldInsets = snapshot.row(node, .fieldinsets) {
        (t, r, b, l) = (
          CGFloat(max(0, e.top)), CGFloat(max(0, e.right)), CGFloat(max(0, e.bottom)),
          CGFloat(max(0, e.left))
        )
      }
    #endif
    guard color != nil || t > 0 || r > 0 || b > 0 || l > 0 else { return nil }
    return InlinePill(id: node, color: color, radius: radius, top: t, right: r, bottom: b, left: l)
  }
  let content = NSMutableAttributedString(string: "")
  var spoken: String?
  var openPill: (InlinePill, [NSAttributedString.Key: Any])?
  var stack = children.reversed().map { ($0, true, isLink(id), UInt32?.none, InlinePill?.none) }
  while let (child, include, parentIsLink, parentControl, parentPill) = stack.popLast() {
    guard let node = snapshot.node(child), node.kind == SceneKind.text.rawValue else { continue }
    let linked = parentIsLink || isLink(child)
    let control = node.flags & SceneFlag.pressable != 0 ? child : parentControl
    let pill = pillFor(child) ?? parentPill
    var speak = include
    if speak {
      var hidden = node.flags & SceneFlag.authoredInert != 0
      #if ACCESSIBILITY
        hidden = hidden || host.accessState(child) & SceneState.hidden != 0
      #endif
      if hidden || exact_snapshot_row(snapshot.raw, SceneTable.label.rawValue, UInt64(child)) != nil
      {
        // Copy the prefix only when the accessible text diverges from the visible runs.
        if spoken == nil { spoken = content.string }
        if !hidden { spoken?.append(snapshot.name(child)) }
        speak = false
      }
    }
    let nested = snapshot.children(child)
    if !nested.isEmpty {
      for run in nested.reversed() { stack.append((run, speak, linked, control, pill)) }
      continue
    }
    let text = snapshot.text(child)
    if speak { spoken?.append(text) }
    if text.isEmpty { continue }
    guard let label else {
      content.mutableString.append(text)
      continue
    }
    let run = host.textStyle(child)
    let spacing = CGFloat(run?.spacing ?? 0)
    var attributes = lineAttributes(
      host.platformFont(child), height, label.textAlignment, label.lineBreakMode,
      spacing, direction, hyphenate: hyphenate)
    attributes.merge(textDecoration(run?.decoration ?? 0)) { _, new in new }
    attributes[.foregroundColor] = ink(child, linked)
    if let pill, let color = pill.color {
      if pill.radius > 0 || pill.top > 0 || pill.bottom > 0 || pill.left > 0 || pill.right > 0 {
        attributes[inlinePill] = pill
      } else {
        attributes[.backgroundColor] = color
      }
    }
    // Keep ownership through whitespace collapse, styled descendants and repeated words.
    if let control { attributes[inlineTarget] = NSNumber(value: control) }
    if openPill?.0.id != pill?.id {
      if let (prev, prevAttrs) = openPill, prev.right > 0 {
        content.append(inlinePadSpacer(prev.right, leading: false, attrs: prevAttrs))
      }
      if let pill, pill.left > 0 {
        content.append(inlinePadSpacer(pill.left, leading: true, attrs: attributes))
      }
    }
    openPill = pill.map { ($0, attributes) }
    content.append(
      markdownText(host, child, text, label, height, direction, hyphenate, spacing, attributes)
        ?? NSAttributedString(string: text, attributes: attributes))
  }
  if let (prev, prevAttrs) = openPill, prev.right > 0 {
    content.append(inlinePadSpacer(prev.right, leading: false, attrs: prevAttrs))
  }
  let final = paragraphText(content, white)
  if let owner = host.views[id], snapshot.role(id) != .none,
    exact_snapshot_row(snapshot.raw, SceneTable.label.rawValue, UInt64(id)) == nil
  {
    host.accessCustom.insert(id)
    let speech = spoken.map { NSAttributedString(string: $0) }
    let raw = speech.map { paragraphText($0, white).string } ?? final.string
    owner.accessibilityLabel = String(
      raw.unicodeScalars.filter { $0.value != 0xFFFC && $0.value != 0x2060 })
  }
  return final
}

@MainActor
func drawInlinePills(_ label: UILabel, in content: CGRect) {
  guard let attr = label.attributedText, attr.length > 0 else { return }
  var built: (NSTextStorage, NSLayoutManager, NSTextContainer, CGFloat)?
  attr.enumerateAttribute(inlinePill, in: NSRange(location: 0, length: attr.length)) {
    v, range, _ in
    guard let pill = v as? InlinePill, let color = pill.color else { return }
    if built == nil {
      let storage = NSTextStorage(attributedString: attr)
      let layout = NSLayoutManager()
      let box = NSTextContainer(
        size: CGSize(width: max(0, content.width), height: .greatestFiniteMagnitude))
      (box.lineFragmentPadding, box.maximumNumberOfLines, box.lineBreakMode) = (
        0, label.numberOfLines, label.lineBreakMode
      )
      layout.addTextContainer(box)
      storage.addLayoutManager(layout)
      layout.ensureLayout(for: box)
      built = (
        storage, layout, box,
        label.textRect(forBounds: content, limitedToNumberOfLines: label.numberOfLines).minY
      )
    }
    guard let (_, layout, box, dy) = built else { return }
    let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
    guard glyphs.length > 0 else { return }
    color.resolvedColor(with: label.traitCollection).setFill()
    layout.enumerateEnclosingRects(
      forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
      in: box
    ) { rect, _ in
      let r = rect.offsetBy(dx: content.minX, dy: dy).inset(
        by: UIEdgeInsets(top: -pill.top, left: 0, bottom: -pill.bottom, right: 0))
      if r.width > 0 && r.height > 0 {
        UIBezierPath(roundedRect: r, cornerRadius: min(pill.radius, min(r.width, r.height) / 2))
          .fill()
      }
    }
  }
}

let inlineTarget = NSAttributedString.Key("ExactInlineTarget")
let inlinePill = NSAttributedString.Key("ExactInlinePill")
