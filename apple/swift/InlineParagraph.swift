import UIKit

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
  inlineParagraph(
    host, id, styled: label != nil, label: label,
    alignment: label?.textAlignment ?? .natural, mode: label?.lineBreakMode ?? .byWordWrapping,
    height: height, direction: direction, hyphenate: hyphenate, white: white)
}

@MainActor
func inlineParagraph(
  _ host: SessionView, _ id: UInt32, _ alignment: NSTextAlignment, _ mode: NSLineBreakMode,
  _ height: CGFloat?, _ direction: NSWritingDirection, _ hyphenate: Bool, _ white: UInt32
) -> NSAttributedString? {
  inlineParagraph(
    host, id, styled: true, label: nil, alignment: alignment, mode: mode,
    height: height, direction: direction, hyphenate: hyphenate, white: white)
}

@MainActor
private func inlineParagraph(
  _ host: SessionView, _ id: UInt32, styled: Bool, label: UILabel?,
  alignment: NSTextAlignment, mode: NSLineBreakMode, height: CGFloat?,
  direction: NSWritingDirection, hyphenate: Bool, white: UInt32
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
  func edges(_ node: UInt32) -> (t: CGFloat, r: CGFloat, b: CGFloat, l: CGFloat) {
    #if NATIVE_HINTS
      if let e: ExactSceneFieldInsets = snapshot.row(node, .fieldinsets) {
        return (
          CGFloat(max(0, e.top)), CGFloat(max(0, e.right)), CGFloat(max(0, e.bottom)),
          CGFloat(max(0, e.left))
        )
      }
    #endif
    return (0, 0, 0, 0)
  }
  func pillFor(_ node: UInt32, _ e: (t: CGFloat, r: CGFloat, b: CGFloat, l: CGFloat)) -> InlinePill?
  {
    #if APPEARANCE
      let p: ExactScenePaint? = snapshot.row(node, .paint)
      let light = p?.background_light ?? 0
      let dark = p?.background_dark ?? 0
      var symbol = ""
      var edge: UIColor?
      var tint: UIColor?
      #if NATIVE_HINTS
        if let row: ExactSceneInlineAdornment = snapshot.row(node, .inlineadornment) {
          symbol = stringBytes {
            exact_snapshot_side_text(snapshot.raw, SceneTable.inlineadornment.rawValue, UInt64(node), $0)
          }
          if (row.edge_light | row.edge_dark) & 255 != 0 {
            edge = host.dynamicColor(row.edge_light, row.edge_dark)
          }
          if (row.symbol_light | row.symbol_dark) != 0 {
            tint = host.dynamicColor(row.symbol_light, row.symbol_dark)
          }
        }
      #endif
      if (light | dark) & 255 != 0 || edge != nil || !symbol.isEmpty {
        return InlinePill(
          id: node, color: host.packedColour(light, dark),
          radius: CGFloat(p.map { max(0, $0.top_left_x, $0.top_right_x, $0.bottom_right_x, $0.bottom_left_x) } ?? 0),
          top: e.t, bottom: e.b, padded: e.l > 0 || e.r > 0, edge: edge, symbol: symbol, tint: tint)
      }
    #endif
    return nil
  }
  func applyPill(_ pill: InlinePill?, to attrs: inout [NSAttributedString.Key: Any]) {
    attrs[inlinePill] = nil
    attrs[.backgroundColor] = nil
    guard let pill else { return }
    if pill.radius > 0 || pill.top > 0 || pill.bottom > 0 || pill.padded || pill.edge != nil || !pill.symbol.isEmpty {
      attrs[inlinePill] = pill
    } else {
      attrs[.backgroundColor] = pill.color
    }
  }
  let content = NSMutableAttributedString(string: "")
  var spoken: String?
  func walk(
    _ child: UInt32, _ include: Bool, _ parentIsLink: Bool, _ parentControl: UInt32?,
    _ parentPill: InlinePill?
  ) {
    guard let node = snapshot.node(child), node.kind == SceneKind.text.rawValue else { return }
    let linked = parentIsLink || isLink(child)
    let control = node.flags & SceneFlag.pressable != 0 ? child : parentControl
    let e = edges(child)
    let pill = pillFor(child, e) ?? parentPill
    var speak = include
    if speak {
      var hidden = node.flags & SceneFlag.authoredInert != 0
      #if ACCESSIBILITY
        hidden = hidden || host.accessState(child) & SceneState.hidden != 0
      #endif
      if hidden || exact_snapshot_row(snapshot.raw, SceneTable.label.rawValue, UInt64(child)) != nil
      {
        if spoken == nil { spoken = stripInlineSpacers(content) }
        if !hidden { spoken?.append(snapshot.name(child)) }
        speak = false
      }
    }
    let start = content.length
    let nested = snapshot.children(child)
    if !nested.isEmpty {
      for run in nested { walk(run, speak, linked, control, pill) }
    } else {
      let text = snapshot.text(child)
      if speak { spoken?.append(text) }
      if !text.isEmpty {
        if styled {
          let run = host.textStyle(child)
          let spacing = CGFloat(run?.spacing ?? 0)
          var attributes = lineAttributes(
            host.platformFont(child), height, alignment, mode,
            spacing, direction, hyphenate: hyphenate)
          attributes.merge(textDecoration(run?.decoration ?? 0)) { _, new in new }
          attributes[.foregroundColor] = ink(child, linked)
          applyPill(pill, to: &attributes)
          if let control { attributes[inlineTarget] = NSNumber(value: control) }
          content.append(
            label.flatMap {
              markdownText(host, child, text, $0, height, direction, hyphenate, spacing, attributes)
            } ?? NSAttributedString(string: text, attributes: attributes))
        } else {
          content.mutableString.append(text)
        }
      }
    }
    func pad(_ w: CGFloat, _ leading: Bool, _ at: Int) {
      var a = content.attributes(at: at, effectiveRange: nil)
      applyPill(pill, to: &a)
      a[inlineTarget] = control.map(NSNumber.init(value:))
      var width = w
      if leading, let pill, pill.id == child, !pill.symbol.isEmpty, let font = a[.font] as? UIFont {
        let points = max(0, font.pointSize.rounded() - 2)
        width += points + 4
        #if VECTORS && IMAGES
          let name = String(pill.symbol.dropFirst(pill.symbol.hasPrefix("symbol:") ? 7 : 0))
          let scale = max(1, label?.traitCollection.displayScale ?? host.traitCollection.displayScale)
          if let image = host.vectorCatalogue?.templateImage(name, points: points, scale: scale) {
            a[inlineSymbol] = InlineSymbol(image: image, points: points, left: w, tint: pill.tint)
          }
        #endif
      }
      let s = inlinePadSpacer(width, leading: leading, attrs: a)
      if leading { content.insert(s, at: at) } else { content.append(s) }
    }
    if styled, content.length > start {
      if e.l > 0 || (pill?.id == child && pill?.symbol.isEmpty == false) { pad(e.l, true, start) }
      if e.r > 0 { pad(e.r, false, content.length - 1) }
    }
  }
  for child in children { walk(child, true, isLink(id), nil, nil) }
  let final = paragraphText(content, white)
  if let owner = host.views[id], snapshot.role(id) != .none,
    exact_snapshot_row(snapshot.raw, SceneTable.label.rawValue, UInt64(id)) == nil
  {
    host.accessCustom.insert(id)
    owner.accessibilityLabel =
      spoken.map { paragraphText(NSAttributedString(string: $0), white).string }
      ?? stripInlineSpacers(final)
  }
  return final
}

let inlineTarget = NSAttributedString.Key("ExactInlineTarget")
