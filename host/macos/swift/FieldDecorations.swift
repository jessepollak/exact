import AppKit

@MainActor func paintMacLine(
  _ field: some MacSingleLine, owner: SessionView? = nil, clear: Bool = false
) {
  if clear {
    paintMacField(field, field.activeEditor, owner: owner, clear: true)
    // AppKit still owns the cell until controlTextDidEndEditing returns.
    DispatchQueue.main.async { [weak field] in
      guard let field, field.currentEditor() == nil else { return }
      paintMacField(field, nil)
    }
    return
  }
  if !field.leavingFocus { paintMacField(field, field.activeEditor, owner: owner) }
}

/// A field editor belongs to the window. Remove our temporary paint before it changes owners.
@MainActor func paintMacField(
  _ field: any MacTextDraft, _ editor: NSTextView?, owner: SessionView? = nil, clear: Bool = false
) {
  let hadFonts = editor.map(clearMacFieldPaint) ?? false
  guard !clear else { return }
  let id = field.nodeId
  guard let host = owner ?? field.host, let scene = host.snapshot else { return }
  let wire = scene.sideText(id, .fielddecorations)
  guard let record = FieldPaint(wire) else {
    host.presentRefusal("Invalid field decoration spans")
    return
  }
  if let editor, !record.spans.isEmpty || hadFonts, editor.hasMarkedText() {
    // The validator is gone, but the storage still needs its fonts restored after composition.
    if hadFonts, let layout = editor.textLayoutManager {
      let key = unsafeBitCast(MacFieldPaint.self, to: UnsafeRawPointer.self)
      objc_setAssociatedObject(
        layout, key, MacFieldPaint(true, FieldPaint(), false, { _, _ in }, { _ in }),
        .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }
    FieldPaintCompletion.watch(
      editor, marked: { $0.hasMarkedText() },
      repaint: { [weak field] editor in
        guard let field else { return }
        if let line = field as? any MacSingleLine, line.activeEditor !== editor { return }
        paintMacField(field, editor)
      })
    return
  }
  let view = editor ?? (field as? NSView)
  let dark = view.flatMap(macAppearanceScope).map(macAppearanceIsDark) ?? host.isDarkAppearance
  func colour(_ day: UInt32, _ night: UInt32) -> NSColor { packedNSColor(dark ? night : day) }
  if let editor, let layout = editor.textLayoutManager {
    let key = unsafeBitCast(MacFieldPaint.self, to: UnsafeRawPointer.self)
    let shown = record.spans(over: editor.textStorage)
    let hasFonts = shown.contains { $0.flags >= 256 }
    if hasFonts || hadFonts, let area = editor as? SceneTextAreaView,
      let base = area.authoredStyle?.font, let storage = area.textStorage
    {
      let row: ExactSceneTextStyle? = scene.row(id, .textstyle)
      let style = row.map(snapshotTextStyleExtra)
      applyFieldFonts(storage, base, shown) { requested, italic in
        let weight = requested == 0 ? row?.weight ?? 0 : requested
        let slant = italic ?? style?.slant ?? 0
        let family = style?.family ?? 0
        let numeric = style?.numeric ?? 0
        return resolveMacCustomFont(host, family, base.pointSize, weight, slant, numeric)
          ?? resolveMacFont(
            size: base.pointSize, weight: weight, slant: slant, numeric: numeric, family: family)
      }
      if area.typingAttributes[.font] as? NSFont != base { area.typingAttributes[.font] = base }
    }
    guard !record.spans.isEmpty else { return }
    let validate = layout.renderingAttributesValidator
    let draw: @MainActor (NSTextLayoutManager, NSTextRange?) -> Void = {
      [weak editor] manager, fragment in
      guard let editor, !editor.hasMarkedText() else { return }
      manager.paintField(
        record.spans(over: editor.textStorage), editor.string.utf16.count, fragment, colour)
    }
    let paint = MacFieldPaint(hasFonts, record, !shown.isEmpty, draw) {
      $0.renderingAttributesValidator = validate
    }
    objc_setAssociatedObject(layout, key, paint, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    layout.renderingAttributesValidator = { manager, fragment in
      validate?(manager, fragment)
      draw(manager, fragment.rangeInElement)
    }
    draw(layout, nil)
    if let area = editor as? SceneTextAreaView {
      if record.spans.drawsChips {
        let view = macAreaChips(area) ?? MacAreaChips(area)
        view.record = record
        view.dark = dark
        view.refresh(area)
      } else if let view = macAreaChips(area) {
        view.record = FieldPaint()
        view.refresh(area)
      }
    }
  } else if let editor, editor.isFieldEditor, let layout = editor.layoutManager {
    let whole = NSRange(location: 0, length: editor.string.utf16.count)
    let marker = NSAttributedString.Key("ExactFieldPaint")
    let spans = record.spans(over: editor.textStorage)
    guard !spans.isEmpty,
      macSameUTF8(editor.string, scene.text(id))
    else { return }
    for span in spans where NSMaxRange(span.range) <= whole.length {
      span.paint(colour) { key, value in
        layout.addTemporaryAttribute(key, value: value, forCharacterRange: span.range)
      }
    }
    layout.addTemporaryAttribute(marker, value: true, forCharacterRange: whole)
  } else if let line = field as? NSTextField {
    let current = line.attributedStringValue
    let marker = NSAttributedString.Key("ExactFieldPaint")
    let spans = record.matches(line.stringValue) ? record.spans : []
    guard current.length > 0,
      !spans.isEmpty || current.attribute(marker, at: 0, effectiveRange: nil) != nil
    else { return }
    let text = NSMutableAttributedString(attributedString: current)
    let whole = NSRange(location: 0, length: text.length)
    for key in [marker, .backgroundColor, .underlineStyle, .strikethroughStyle] {
      text.removeAttribute(key, range: whole)
    }
    text.addAttribute(.foregroundColor, value: line.textColor ?? .labelColor, range: whole)
    if !spans.isEmpty { text.addAttribute(marker, value: true, range: whole) }
    text.paintSpans(spans, colour)
    if line.attributedStringValue != text { line.attributedStringValue = text }
  }
}

@MainActor private func clearMacFieldPaint(_ editor: NSTextView) -> Bool {
  FieldPaintCompletion.cancel(editor)
  if let area = editor as? SceneTextAreaView, let view = macAreaChips(area) {
    view.record = FieldPaint()
    view.refresh(area)
  }
  if let layout = editor.textLayoutManager {
    let key = unsafeBitCast(MacFieldPaint.self, to: UnsafeRawPointer.self)
    if let previous = objc_getAssociatedObject(layout, key) as? MacFieldPaint {
      previous.restore(layout)
      objc_setAssociatedObject(layout, key, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
      layout.invalidateRenderingAttributes(for: layout.documentRange)
      return previous.hasFonts
    }
  } else if editor.isFieldEditor, let layout = editor.layoutManager {
    let whole = NSRange(location: 0, length: editor.string.utf16.count)
    let marker = NSAttributedString.Key("ExactFieldPaint")
    var index = 0
    while index < whole.length {
      var run = NSRange()
      let painted = layout.temporaryAttribute(marker, atCharacterIndex: index, effectiveRange: &run)
      if painted != nil {
        for key in [
          NSAttributedString.Key.foregroundColor, .backgroundColor, .underlineStyle,
          .strikethroughStyle,
        ] {
          layout.removeTemporaryAttribute(key, forCharacterRange: run)
        }
        layout.removeTemporaryAttribute(marker, forCharacterRange: run)
      }
      index = max(index + 1, NSMaxRange(run))
    }
  }
  return false
}

private final class MacFieldPaint {
  let hasFonts: Bool
  let record: FieldPaint
  var painted: Bool
  let draw: @MainActor (NSTextLayoutManager, NSTextRange?) -> Void
  let restore: (NSTextLayoutManager) -> Void
  init(
    _ hasFonts: Bool, _ record: FieldPaint, _ painted: Bool,
    _ draw: @escaping @MainActor (NSTextLayoutManager, NSTextRange?) -> Void,
    _ restore: @escaping (NSTextLayoutManager) -> Void
  ) {
    self.hasFonts = hasFonts
    self.record = record
    self.painted = painted
    self.draw = draw
    self.restore = restore
  }
}

/// Rounded backgrounds drawn behind a decorated text area's text.
private final class MacAreaChips: NSView {
  let chips = FieldChips()
  var record = FieldPaint()
  var dark = false

  init(_ area: SceneTextAreaView) {
    super.init(frame: area.bounds)
    wantsLayer = true
    layer?.addSublayer(chips)
    area.addSubview(self, positioned: .below, relativeTo: nil)
  }
  required init?(coder: NSCoder) { preconditionFailure("create MacAreaChips from an editor") }

  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func isAccessibilityElement() -> Bool { false }

  func refresh(_ area: SceneTextAreaView) {
    guard let layout = area.textLayoutManager,
      let font = area.authoredStyle?.font ?? area.font
    else { return }
    if frame != area.bounds { frame = area.bounds }
    let shown = area.hasMarkedText() ? [] : record.spans(over: area.textStorage)
    chips.show(
      shown, in: layout, length: area.textStorage?.length ?? 0, font: font,
      origin: area.textContainerOrigin
    ) { packedNSColor(self.dark ? $1 : $0).cgColor }
  }
}

@MainActor private func macAreaChips(_ area: SceneTextAreaView) -> MacAreaChips? {
  area.subviews.lazy.compactMap { $0 as? MacAreaChips }.first
}

@MainActor func macAreaChanged(_ area: SceneTextAreaView) {
  if let layout = area.textLayoutManager {
    let key = unsafeBitCast(MacFieldPaint.self, to: UnsafeRawPointer.self)
    if let paint = objc_getAssociatedObject(layout, key) as? MacFieldPaint {
      let active = !area.hasMarkedText() && !paint.record.spans(over: area.textStorage).isEmpty
      if paint.painted != active {
        paint.painted = active
        layout.invalidateRenderingAttributes(for: layout.documentRange)
        if active { paint.draw(layout, nil) }
      }
    }
  }
  macAreaChips(area)?.refresh(area)
}
