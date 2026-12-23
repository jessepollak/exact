import AppKit

@MainActor final class MacParagraph: NSTextView {
  // Switching off editing after creation can start text input services on the main thread.
  override var isEditable: Bool {
    get { false }
    set {}
  }
  override var inputContext: NSTextInputContext? { nil }

  private var acceptsPointer = true
  let selectionWatch = MacDocumentSelection()
  private var links: ParagraphLinks?
  private var appliedRuns = MacInlineRuns()
  private var appliedText = ""

  override func hitTest(_ point: NSPoint) -> NSView? {
    acceptsPointer ? super.hitTest(point) : nil
  }

  override func drawBackground(in rect: NSRect) {
    super.drawBackground(in: rect)
    drawMacParagraphPills(self, in: rect)
  }

  override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
    if let storage = textStorage {
      let ranges = selectedRanges.compactMap { $0.rangeValue }.filter { $0.length > 0 }
      if !ranges.isEmpty, macCleanInlineText(storage, in: ranges).1 {
        return [.rtf, .string]
      }
    }
    return super.writablePasteboardTypes
  }

  override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
    if let storage = textStorage {
      let ranges = selectedRanges.compactMap { $0.rangeValue }.filter { $0.length > 0 }
      if !ranges.isEmpty {
        let (clean, stripped) = macCleanInlineAttributed(storage, in: ranges)
        if stripped {
          if (pboard.types ?? []).isEmpty {
            pboard.declareTypes([type], owner: nil)
          } else if pboard.types?.contains(type) != true {
            pboard.addTypes([type], owner: nil)
          }
          if type == .string || type.rawValue == "NSStringPboardType" {
            return pboard.setString(clean.string, forType: type)
          }
          let full = NSRange(location: 0, length: clean.length)
          if type == .rtf || type.rawValue == "NeXT Rich Text Format v1.0 pasteboard type",
            let data = clean.rtf(
              from: full, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
          {
            return pboard.setData(data, forType: type)
          }
          if type == .rtfd || type.rawValue == "NeXT RTFD pasteboard type",
            let data = clean.rtfd(
              from: full, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
          {
            return pboard.setData(data, forType: type)
          }
          if type == .html,
            let data = try? clean.data(
              from: full, documentAttributes: [.documentType: NSAttributedString.DocumentType.html])
          {
            return pboard.setData(data, forType: type)
          }
          return false
        }
        if type == .string {
          let (plain, _) = macCleanInlineText(storage, in: ranges)
          if (pboard.types ?? []).isEmpty {
            pboard.declareTypes([.string], owner: nil)
          } else if pboard.types?.contains(.string) != true {
            pboard.addTypes([.string], owner: nil)
          }
          return pboard.setString(plain, forType: .string)
        }
      }
    }
    return super.writeSelection(to: pboard, type: type)
  }

  override func accessibilityValue() -> String? {
    if let storage = textStorage, storage.length > 0 {
      let (clean, stripped) = macCleanInlineText(
        storage, in: [NSRange(location: 0, length: storage.length)])
      if stripped { return clean }
    }
    return super.accessibilityValue()
  }

  override func accessibilitySelectedText() -> String? {
    if let storage = textStorage {
      let ranges = selectedRanges.compactMap { $0.rangeValue }.filter { $0.length > 0 }
      if !ranges.isEmpty {
        let (clean, stripped) = macCleanInlineText(storage, in: ranges)
        if stripped { return clean }
      }
    }
    return super.accessibilitySelectedText()
  }

  override func accessibilityString(for range: NSRange) -> String? {
    if let storage = textStorage, range.location >= 0, range.length >= 0,
      range.location <= storage.length
    {
      let clamped = NSRange(
        location: range.location,
        length: min(range.length, storage.length - range.location))
      let (clean, stripped) = macCleanInlineText(storage, in: [clamped])
      if stripped { return clean }
    }
    return super.accessibilityString(for: range)
  }

  static func display(_ reader: MacParagraph, _ source: NSAttributedString) {
    guard let storage = reader.textStorage else { return }
    let text = reader.links?.applying(.link, to: source) ?? source
    // Editing the empty buffer makes AppKit discover keyboard input sources.
    if storage.length == 0, text.length > 0, let content = reader.textContentStorage {
      content.textStorage = NSTextStorage(attributedString: text)
    } else if let range = replaceParagraph(text, in: storage, keeping: reader.selectedRange()) {
      reader.setSelectedRange(range)
    }
  }
  static func reader(_ view: SceneTextView) -> MacParagraph? {
    view.subviews.first { $0 is MacParagraph } as? MacParagraph
  }

  static func configure(
    _ host: SessionView, _ view: SceneTextView, _ snapshot: Snapshot, _ id: UInt32, _ enabled: Bool,
    _ pointerNone: Bool
  ) {
    let old = reader(view)
    guard let row: ExactSceneText = snapshot.row(id, .text), row.selectable != 0 else {
      guard let old else { return }
      old.removeFromSuperview()
      view.needsDisplay = true
      return
    }
    let rect = view.label?.contentRect(view.bounds) ?? view.bounds
    let text = old ?? MacParagraph(frame: rect)
    if text.frame != rect { text.frame = rect }
    if old == nil {
      text.enabledTextCheckingTypes = 0
      text.drawsBackground = false
      text.isVerticallyResizable = false
      text.autoresizingMask = [.width, .height]
      text.textContainer?.lineFragmentPadding = 0
      text.textContainer?.heightTracksTextView = true
      view.addSubview(text)
      view.needsDisplay = true
    }
    text.acceptsPointer = !pointerNone
    if let label = view.label, let container = text.textContainer {
      let links = ParagraphLinks(snapshot, id, matching: label.text)
      if links != text.links || text.appliedRuns != label.runs
        || !text.appliedText.utf8.elementsEqual(label.text.utf8)
      {
        text.links = links
        text.appliedRuns = label.runs
        text.appliedText = label.text
        display(text, view.readerText(label))
      }
      let clamp = label.clamp
      let mode: NSLineBreakMode =
        label.ellipsis && clamp > 0
        ? .byTruncatingTail : (label.clips ? .byClipping : .byWordWrapping)
      if container.maximumNumberOfLines != clamp { container.maximumNumberOfLines = clamp }
      if container.lineBreakMode != mode { container.lineBreakMode = mode }
    }
    if text.isSelectable != enabled { text.isSelectable = enabled }
    text.setAccessibilityHidden(view.axHidden)
    text.setAccessibilityIdentifier(view.axIdentifier)
    text.selectionWatch.bind(host, id, view, text)
  }
}
