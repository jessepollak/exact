import AppKit

/// The paint of one decorated editor, held as the view that draws its chips behind the text.
private final class MacAreaPaint: NSView {
  private unowned let area: SceneTextAreaView
  private let chips = FieldChips()
  private var watch: CompositionWatch?
  private var record = FieldPaint()
  private var painted = false
  private var wire = ""
  private var dark = false

  init(_ area: SceneTextAreaView, _ layout: NSTextLayoutManager) {
    self.area = area
    super.init(frame: .zero)
    wantsLayer = true
    layer?.addSublayer(chips)
    let validate = layout.renderingAttributesValidator
    layout.renderingAttributesValidator = { [weak self] manager, fragment in
      validate?(manager, fragment)
      self?.paint(manager, in: fragment.rangeInElement)
    }
    area.addSubview(self, positioned: .below, relativeTo: nil)
  }
  required init?(coder: NSCoder) { preconditionFailure("create MacAreaPaint from an editor") }

  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func isAccessibilityElement() -> Bool { false }

  func apply(_ next: String, dark: Bool, host: SessionView) {
    guard let layout = area.textLayoutManager else { return }
    if !macSameUTF8(next, wire) || dark != self.dark {
      let decoded = FieldPaint(next)
      (wire, record, self.dark) = (next, decoded ?? FieldPaint(), dark)
      if decoded == nil { host.presentRefusal("Invalid field decoration spans") }
    }
    repaint(layout)
  }

  private var shown: [ExactSceneFieldSpan] {
    area.hasMarkedText() ? [] : record.spans(over: area.textStorage)
  }

  private func repaint(_ layout: NSTextLayoutManager) {
    painted = !shown.isEmpty
    // TextKit moves rendering attributes with edits, even in untouched paragraphs.
    layout.invalidateRenderingAttributes(for: layout.documentRange)
    paint(layout, in: nil)
    showChips()
  }

  /// The text was edited, marked or laid out again.
  func changed() {
    guard !record.spans.isEmpty, let layout = area.textLayoutManager else { return }
    if area.hasMarkedText() && watch == nil {
      watch = CompositionWatch({ [weak self] in self?.area.hasMarkedText() == true }) {
        [weak self] in
        guard let self else { return }
        self.watch = nil
        self.changed()
      }
    }
    if painted == shown.isEmpty { repaint(layout) } else { showChips() }
  }

  private func colour(_ light: UInt32, _ night: UInt32) -> NSColor {
    packedNSColor(dark ? night : light)
  }

  private func paint(_ layout: NSTextLayoutManager, in fragment: NSTextRange?) {
    layout.paintField(shown, area.textStorage?.length ?? 0, in: fragment, colour)
  }

  private func showChips() {
    guard let layout = area.textLayoutManager,
      let font = area.authoredStyle?.font ?? area.font
    else { return }
    if frame != area.bounds { frame = area.bounds }
    let origin = area.textContainerOrigin
    chips.show(
      shown, in: layout, length: area.textStorage?.length ?? 0, font: font, origin: origin
    ) { colour($0, $1).cgColor }
  }
}

@MainActor private func macAreaPaint(_ area: SceneTextAreaView) -> MacAreaPaint? {
  area.subviews.lazy.compactMap { $0 as? MacAreaPaint }.first
}

@MainActor func macAreaChanged(_ area: SceneTextAreaView) { macAreaPaint(area)?.changed() }

@MainActor func paintMacArea(
  _ area: SceneTextAreaView, _ snapshot: Snapshot, _ host: SessionView, _ dark: Bool
) {
  let wire = snapshot.sideText(area.nodeId, .fielddecorations)
  let current = macAreaPaint(area)
  if wire.isEmpty && current == nil { return }
  guard let paint = current ?? area.textLayoutManager.map({ MacAreaPaint(area, $0) }) else {
    return
  }
  paint.apply(wire, dark: dark, host: host)
}
