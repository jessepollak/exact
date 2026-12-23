struct MacFieldHints {
  let correctionOff, substitutionsOff, spellingOff: UInt32
  let paste: UInt8 = 0
}
struct ExactSceneFieldHints { let content: UInt32 }
enum SnapshotTable { case fieldhints }
struct Snapshot {
  func row<Row>(_ id: UInt32, _ table: SnapshotTable) -> Row? { nil }
}

protocol MacBorderSurface {}
struct MacBorderLayers {
  func layout(_ view: NSView) {}
}

@MainActor final class MacFieldViews { var recipients: AnyObject? }

@MainActor final class SessionView {
  let fieldViews = MacFieldViews()
  var views: [UInt32: NSView] = [:]
  var session: Int?
  @discardableResult
  func deliverFieldText(nodeId: UInt32, value: String) -> Bool { true }
  func deliverFieldFocus(nodeId: UInt32, focused: Bool) {}
  func noteFieldBlur(_ node: UInt32) {}
  func readsField(_ id: UInt32) -> Bool { true }
  func prepareFieldTraversal(_ command: Selector, editor: NSTextView) {}
  func deliverFieldSubmit(nodeId: UInt32) {}
  func deliverFieldPaste(nodeId: UInt32) -> Bool { false }
}

NSApplication.shared.setActivationPolicy(.prohibited)
let frame = NSRect(x: 0, y: 0, width: 240, height: 28)
let window = NSWindow(
  contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
let host = SessionView()

/// Lays out only what AppKit marked. Forcing field layout would hide an uncorrected edit.
@MainActor func settle() { window.contentView!.layoutSubtreeIfNeeded() }

enum Offset { case start, scrolled }
struct Step {
  let name: String
  /// Where long text rests after the step. Short text always rests at the start.
  let long: Offset
  /// Where wrapped secure text rests, when that differs.
  var wrapped: Offset? = nil
  let run: @MainActor (NSTextView) -> Void
}

let steps = [
  Step(name: "focus", long: .start) { _ in },
  Step(name: "type at start", long: .start) {
    $0.setSelectedRange(NSRange(location: 0, length: 0))
    $0.insertText("j", replacementRange: $0.selectedRange())
  },
  Step(name: "compose", long: .start) {
    $0.setMarkedText(
      "か", selectedRange: NSRange(location: 1, length: 0),
      replacementRange: NSRange(location: NSNotFound, length: 0))
  },
  Step(name: "commit composition", long: .start) { $0.unmarkText() },
  Step(name: "move to end", long: .scrolled) { $0.moveToEndOfDocument(nil) },
  Step(name: "type at end", long: .scrolled) {
    $0.insertText("g", replacementRange: $0.selectedRange())
  },
  Step(name: "delete", long: .scrolled) { $0.deleteBackward(nil) },
  Step(name: "select to start", long: .start) {
    $0.moveToBeginningOfDocumentAndModifySelection(nil)
  },
  Step(name: "move to start", long: .start) {
    $0.moveToBeginningOfDocument(nil)
  },
  Step(name: "move to line end", long: .scrolled, wrapped: .start) { $0.moveToEndOfLine(nil) },
  Step(name: "replace all", long: .scrolled) {
    let text = $0.string
    $0.insertText(text, replacementRange: NSRange(location: 0, length: text.utf16.count))
  },
]

let kinds: [(name: String, make: @MainActor () -> NSTextField)] = [
  ("plain", { SceneTextField(nodeId: 7) }),
  (
    "change-only",
    {
      let field = SceneTextField(nodeId: 7)
      field.changeOnly = true
      return field
    }
  ),
  ("secure", { SceneSecureTextField(nodeId: 7) }),
  ("recipients", { SceneRecipientField.mount(7, in: host).0 as! NSTextField }),
]

// The second padding leaves less than a line of height.
let paddings: [(top: CGFloat, bottom: CGFloat)] = [(2, 2), (8, 12)]

for (kind, padding) in kinds.flatMap({ kind in paddings.map { (kind, $0) } }) {
  for (long, text) in [(false, "gyp"), (true, String(repeating: "gyp ", count: 30))] {
    // AppKit does not scroll a token field to long unfinished text.
    if long && kind.name == "recipients" { continue }
    let field = kind.make()
    field.frame = frame
    field.isEditable = true
    field.isBezeled = false
    field.isBordered = false
    field.focusRingType = .none
    let cell = field.cell as! any MacInsetCell
    cell.edges = NSEdgeInsets(top: padding.top, left: 10, bottom: padding.bottom, right: 4)
    window.contentView!.addSubview(field)
    settle()
    precondition(window.makeFirstResponder(field))
    let editor = field.currentEditor() as! NSTextView
    editor.insertText(text, replacementRange: editor.selectedRange())
    editor.moveToBeginningOfDocument(nil)
    for step in steps {
      step.run(editor)
      let selection = editor.selectedRange()
      let marked = editor.hasMarkedText()
      settle()
      let stage = "\(kind.name), top \(padding.top), \(long ? "long" : "short"), \(step.name)"
      let clip = editor.superview as! NSClipView
      let rect = cell.contentRect(field.bounds)
      let visible = editor.visibleRect
      precondition(clip.frame == rect, "\(stage): clip \(clip.frame) != \(rect)")
      precondition(visible.size == rect.size, "\(stage): shows \(visible) in \(rect)")
      precondition(
        clip.bounds.origin == NSPoint(x: rect.minX + visible.minX, y: rect.minY + visible.minY),
        "\(stage): clip origin \(clip.bounds.origin) for \(visible) in \(rect)")
      // Secure input wraps long text and scrolls it by line.
      let wraps = kind.name == "secure"
      let scrolled = long && (wraps ? step.wrapped ?? step.long : step.long) == .scrolled
      precondition(
        scrolled && !wraps ? visible.minX > 0 : visible.minX == 0, "\(stage): x \(visible.minX)")
      precondition(
        scrolled && wraps ? visible.minY > 0 : visible.minY == 0, "\(stage): y \(visible.minY)")
      let caret = editor.firstRect(forCharacterRange: selection, actualRange: nil)
      let line = editor.convert(window.convertFromScreen(caret), from: nil)
      precondition(
        line.minY >= visible.minY && line.maxY <= visible.maxY,
        "\(stage): crops the caret line \(line) to \(visible)")
      precondition(editor.selectedRange() == selection, "\(stage): moved the selection")
      // Secure input commits text without composing.
      let composes = step.name == "compose" && kind.name != "secure"
      precondition(
        marked == composes && editor.hasMarkedText() == marked,
        "\(stage): changed the composition")
    }
    precondition(window.makeFirstResponder(nil))
    field.removeFromSuperview()
  }
}
