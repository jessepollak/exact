struct MacFieldHints {
  let correctionOff, substitutionsOff, spellingOff: UInt32
}

protocol MacBorderSurface {}
struct MacBorderLayers {
  func layout(_ view: NSView) {}
}

final class SessionView {
  @discardableResult
  func deliverFieldText(nodeId: UInt32, value: String) -> Bool { true }
  func deliverFieldFocus(nodeId: UInt32, focused: Bool) {}
  func noteFieldBlur(_ node: UInt32) {}
  func readsField(_ id: UInt32) -> Bool { true }
  func prepareFieldTraversal(_ command: Selector, editor: NSTextView) {}
  func deliverFieldSubmit(nodeId: UInt32) {}
}

NSApplication.shared.setActivationPolicy(.prohibited)
let frame = NSRect(x: 0, y: 0, width: 240, height: 28)
let window = NSWindow(
  contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
let host = SessionView()

@MainActor func makeField(_ text: String) -> SceneTextField {
  let field = SceneTextField(nodeId: 7, frame: frame)
  field.host = host
  field.isBezeled = false
  field.isBordered = false
  field.drawsBackground = false
  field.focusRingType = .none
  if let cell = field.cell as? MacInsetCell {
    cell.edges = NSEdgeInsets(top: 2, left: 10, bottom: 2, right: 4)
  }
  field.stringValue = text
  window.contentView!.addSubview(field)
  precondition(field.isBezeled == false && field.focusRingType == .none)
  return field
}

@MainActor func align(_ field: SceneTextField) {
  field.needsLayout = true
  field.layoutSubtreeIfNeeded()
}

@MainActor func checkAlignment(
  _ field: SceneTextField, _ editor: NSTextView, _ clip: NSClipView, _ stage: String
) {
  let rect = field.cell!.drawingRect(forBounds: field.bounds)
  let clipFrame = clip.frame
  let clipOrigin = clip.bounds.origin
  let visible = editor.visibleRect
  let bounds = editor.bounds
  precondition(clipFrame == rect, "\(stage): clip frame \(clipFrame) != \(rect)")
  precondition(
    clipOrigin.y == rect.origin.y,
    "\(stage): clip bounds y \(clipOrigin.y) != \(rect.origin.y)")
  precondition(
    visible.minY == bounds.minY && visible.height == bounds.height,
    "\(stage): visible \(visible) != \(bounds)")
  if stage == "scrolled" {
    precondition(clipOrigin.x > rect.origin.x && visible.minX > bounds.minX, "not scrolled")
  } else {
    precondition(
      clipOrigin == rect.origin,
      "\(stage): clip bounds origin \(clipOrigin) != \(rect.origin)")
    precondition(visible == bounds, "\(stage): visible \(visible) != \(bounds)")
  }
}

let field = makeField("gyp")
precondition(window.makeFirstResponder(field))
let editor = field.currentEditor() as! NSTextView
let clip = editor.superview as! NSClipView

align(field)
checkAlignment(field, editor, clip, "focus")

editor.layoutManager!.ensureLayout(for: editor.textContainer!)
let glyphs = editor.layoutManager!.glyphRange(
  forCharacterRange: NSRange(location: 0, length: editor.string.utf16.count),
  actualCharacterRange: nil)
let ink = editor.layoutManager!.boundingRect(forGlyphRange: glyphs, in: editor.textContainer!)
align(field)
checkAlignment(field, editor, clip, "descenders")
let visible = editor.visibleRect
precondition(
  ink.minY >= visible.minY && ink.maxY <= visible.maxY,
  "descenders clipped: \(ink) outside \(visible)")

editor.setMarkedText(
  "か", selectedRange: NSRange(location: 1, length: 0),
  replacementRange: NSRange(location: 0, length: 0))
align(field)
checkAlignment(field, editor, clip, "marked")
let marked = editor.hasMarkedText()
let markedSelection = editor.selectedRange()
precondition(
  marked && markedSelection == NSRange(location: 1, length: 0),
  "marked text or selection lost")

precondition(window.makeFirstResponder(nil))
field.removeFromSuperview()

let longField = makeField(String(repeating: "gyp ", count: 30))
precondition(window.makeFirstResponder(longField))
let longEditor = longField.currentEditor() as! NSTextView
let longClip = longEditor.superview as! NSClipView
align(longField)
let end = NSRange(location: longEditor.string.utf16.count, length: 0)
longEditor.setSelectedRange(end)
longEditor.scrollRangeToVisible(end)
align(longField)
let scrolled = longEditor.visibleRect.minX
precondition(scrolled > 0, "long field did not scroll")
checkAlignment(longField, longEditor, longClip, "scrolled")
precondition(longEditor.selectedRange() == end, "selection lost while scrolled")
align(longField)
precondition(longEditor.visibleRect.minX == scrolled, "horizontal scroll reset")
