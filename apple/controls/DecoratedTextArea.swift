import UIKit

@MainActor func textAreaEdited(_ area: SceneTextArea) {
  (area as? DecoratedTextArea)?.edited()
}

extension SessionView {
  func retireDecorations(_ input: TextInputView) {
    (input as? DecoratedTextArea)?.stopObservingComposition()
  }
}

/// TextKit discards rendering attributes as it lays out edited fragments.
/// Restore paint there without editing the backing string or typing attributes.
class DecoratedTextArea: DecoratedTextAreaBase {
  private var spans: [ExactSceneFieldSpan] = []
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

  fileprivate func edited() {
    textChanged = true
    if !spans.isEmpty && markedTextRange != nil { applyDecorations() }
  }

  override var text: String! {
    didSet {
      textChanged = true
      applyDecorations()
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    if !spans.isEmpty && markedTextRange != nil { applyDecorations() }
    if spans.drawsChips { showChips() }
  }

  override func traitCollectionDidChange(_ previous: UITraitCollection?) {
    super.traitCollectionDidChange(previous)
    if spans.drawsChips { setNeedsLayout() }
  }

  private func showChips() {
    guard let layout = textLayoutManager, let font else { return }
    let origin = CGPoint(x: textContainerInset.left, y: textContainerInset.top)
    chips.show(spans, in: layout, length: textStorage.length, font: font, origin: origin) {
      controlColour($0, $1).resolvedColor(with: traitCollection).cgColor
    }
  }

  fileprivate func stopObservingComposition() { watch = nil }

  override func textInputResetRecycled() {
    if let layout = textLayoutManager { clearDecorations(layout) }
    super.textInputResetRecycled()
  }

  private func clearDecorations(_ layout: NSTextLayoutManager) {
    guard !spans.isEmpty else { return }
    appliedWire = ""
    let chipped = spans.drawsChips
    spans = []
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
    if wire == appliedWire {
      guard textChanged, !spans.isEmpty else { return }
      layout.invalidateRenderingAttributes(for: layout.documentRange)
      paint(layout, in: nil)
      return
    }
    guard let next = fieldSpans(wire) else {
      host.refuse("Invalid field decoration spans")
      return
    }
    clearDecorations(layout)
    appliedWire = wire
    spans = next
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
    layout.paintField(spans, textStorage.length, in: fragment, controlColour)
    // The frames are read once this pass has laid the text out.
    if fragment == nil && spans.drawsChips { setNeedsLayout() }
  }
}
