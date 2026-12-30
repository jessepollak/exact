import UIKit

@MainActor func textAreaEdited(_ area: SceneTextArea) {
  (area as? DecoratedTextArea)?.edited()
}

/// TextKit discards rendering attributes as it lays out edited fragments.
/// Only changes to the letters belong in the backing storage.
class DecoratedTextArea: DecoratedTextAreaBase {
  private var record = FieldPaint()
  private var installed = false
  var composition: CFRunLoopObserver? { FieldPaintCompletion.observer(self) }
  private(set) lazy var chips: FieldChips = {
    let chips = FieldChips()
    layer.insertSublayer(chips, at: 0)
    return chips
  }()
  private var appliedWire = ""
  private var textChanged = false

  // UITextView reports the first character's font after a storage edit.
  private var fieldFont: UIFont?
  private var hasFonts = false
  override var font: UIFont? {
    get { hasFonts ? fieldFont : super.font }
    set {
      fieldFont = newValue
      super.font = newValue
      textChanged = true
    }
  }

  private func updateFonts() {
    let shown = record.spans(over: textStorage)
    let needed = shown.contains { $0.flags >= 256 }
    guard needed || hasFonts, let base = fieldFont ?? super.font else { return }
    fieldFont = base
    hasFonts = needed
    applyFieldFonts(textStorage, base, shown) { weight, slant in
      guard let host = self.textInputHost, let id = UInt32(exactly: self.tag) else { return nil }
      return decoratedFieldFont(host, id, base.pointSize, weight, slant)
    }
    if typingAttributes[.font] as? UIFont != base { typingAttributes[.font] = base }
  }

  override func insertText(_ text: String) {
    if hasFonts, markedTextRange == nil, let fieldFont {
      typingAttributes[.font] = fieldFont
    }
    super.insertText(text)
  }

  fileprivate func edited() {
    textChanged = true
    applyDecorations()
  }

  override var text: String! {
    didSet {
      textChanged = true
      applyDecorations()
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    if !record.spans.isEmpty && markedTextRange != nil { applyDecorations() }
    if record.spans.drawsChips { showChips() }
  }

  override func traitCollectionDidChange(_ previous: UITraitCollection?) {
    super.traitCollectionDidChange(previous)
    if record.spans.drawsChips { setNeedsLayout() }
  }

  private func showChips() {
    guard let layout = textLayoutManager, let font = fieldFont ?? super.font else { return }
    let origin = CGPoint(x: textContainerInset.left, y: textContainerInset.top)
    let shown = record.spans(over: textStorage)
    chips.show(shown, in: layout, length: textStorage.length, font: font, origin: origin) {
      controlColour($0, $1).resolvedColor(with: traitCollection).cgColor
    }
  }

  override func textInputResetRecycled() {
    if let layout = textLayoutManager { clearDecorations(layout) }
    updateFonts()
    fieldFont = nil
    super.textInputResetRecycled()
  }

  private func clearDecorations(_ layout: NSTextLayoutManager) {
    guard !record.spans.isEmpty else { return }
    appliedWire = ""
    let chipped = record.spans.drawsChips
    record = FieldPaint()
    if chipped { showChips() }
    // TextKit moves rendering attributes with edits, even in untouched paragraphs.
    layout.invalidateRenderingAttributes(for: layout.documentRange)
  }

  func applyDecorations() {
    guard composition == nil, let layout = textLayoutManager,
      let host = textInputHost, let scene = host.snapshot, let id = UInt32(exactly: tag),
      host.views[id] === self
    else { return }
    let wire = stringBytes {
      exact_snapshot_side_text(scene.raw, SceneTable.fielddecorations.rawValue, UInt64(id), $0)
    }
    if markedTextRange != nil {
      guard !record.spans.isEmpty || !wire.isEmpty else { return }
      clearDecorations(layout)
      FieldPaintCompletion.watch(
        self, marked: { $0.markedTextRange != nil }, repaint: { $0.applyDecorations() })
      return
    }
    defer { textChanged = false }
    if wire.utf8.elementsEqual(appliedWire.utf8)
      && (wire.isEmpty || record.matches(textStorage))
    {
      guard textChanged || (hasFonts && record.spans.isEmpty) else { return }
      updateFonts()
      guard !record.spans.isEmpty else { return }
      layout.invalidateRenderingAttributes(for: layout.documentRange)
      paint(layout, in: nil)
      return
    }
    clearDecorations(layout)
    guard let decoded = FieldPaint(wire) else {
      host.refuse("Invalid field decoration spans")
      return
    }
    guard decoded.matches(textStorage) else {
      updateFonts()
      return
    }
    appliedWire = wire
    record = decoded
    updateFonts()
    if !installed {
      installed = true
      let validate = layout.renderingAttributesValidator
      layout.renderingAttributesValidator = { [weak self] manager, fragment in
        validate?(manager, fragment)
        self?.paint(manager, in: fragment.rangeInElement)
      }
    }
    paint(layout, in: nil)
  }

  private func paint(_ layout: NSTextLayoutManager, in fragment: NSTextRange?) {
    guard markedTextRange == nil else { return }
    let shown = record.spans(over: textStorage)
    layout.paintField(shown, textStorage.length, fragment, controlColour)
    // The frames are read once this pass has laid the text out.
    if fragment == nil && shown.drawsChips { setNeedsLayout() }
  }
}
