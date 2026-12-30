import UIKit

extension SessionView {
  func retireDecorations(_ input: TextInputView) {
    (input as? DecoratedTextArea)?.stopObservingComposition()
  }
}

/// TextKit discards rendering attributes as it lays out edited fragments.
/// Restore paint there without editing the backing string or typing attributes.
class DecoratedTextArea: DecoratedTextAreaBase {
  private var record = FieldPaint()
  private var installed = false
  private var watch: CompositionWatch?
  var composition: CFRunLoopObserver? { watch?.observer }
  private(set) lazy var chips: FieldChips = {
    let chips = FieldChips()
    layer.insertSublayer(chips, at: 0)
    return chips
  }()
  private var appliedWire = ""
  private var textChanged = false

  /// Every edit reaches this before the scene that answers it.
  override func syncPlaceholderVisibility() {
    super.syncPlaceholderVisibility()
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
    guard let layout = textLayoutManager, let font else { return }
    let origin = CGPoint(x: textContainerInset.left, y: textContainerInset.top)
    let shown = record.spans(over: textStorage)
    chips.show(shown, in: layout, length: textStorage.length, font: font, origin: origin) {
      controlColour($0, $1).resolvedColor(with: traitCollection).cgColor
    }
  }

  fileprivate func stopObservingComposition() { watch = nil }

  override func textInputResetRecycled() {
    super.textInputResetRecycled()
    watch = nil
    if let layout = textLayoutManager { clearDecorations(layout) }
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
    guard watch == nil, let layout = textLayoutManager,
      let host = textInputHost, let scene = host.snapshot, let id = UInt32(exactly: tag),
      host.views[id] === self
    else { return }
    if markedTextRange != nil {
      clearDecorations(layout)
      watch = CompositionWatch({ [weak self] in self?.markedTextRange != nil }) { [weak self] in
        self?.stopObservingComposition()
        self?.applyDecorations()
      }
      return
    }
    let wire = stringBytes {
      exact_snapshot_side_text(scene.raw, SceneTable.fielddecorations.rawValue, UInt64(id), $0)
    }
    defer { textChanged = false }
    if wire.utf8.elementsEqual(appliedWire.utf8)
      && (wire.isEmpty || record.matches(textStorage))
    {
      guard textChanged, !record.spans.isEmpty else { return }
      layout.invalidateRenderingAttributes(for: layout.documentRange)
      paint(layout, in: nil)
      return
    }
    clearDecorations(layout)
    guard let next = FieldPaint(wire) else {
      host.refuse("Invalid field decoration spans")
      return
    }
    guard next.matches(textStorage) else { return }
    appliedWire = wire
    record = next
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
    layout.paintField(shown, textStorage.length, in: fragment, controlColour)
    // The frames are read once this pass has laid the text out.
    if fragment == nil && shown.drawsChips { setNeedsLayout() }
  }
}
