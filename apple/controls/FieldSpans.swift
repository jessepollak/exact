#if canImport(UIKit)
  import UIKit
  typealias FieldFont = UIFont
#else
  import AppKit
  typealias FieldFont = NSFont
#endif

/// Spans and the exact text whose UTF-16 offsets they hold.
struct FieldPaint {
  private(set) var spans: [ExactSceneFieldSpan] = []
  private var text = ""

  init() {}

  /// Reads `FieldDecorations.wire`. One bad span refuses the record.
  init?(_ wire: String) {
    guard !wire.isEmpty else { return }
    let width = MemoryLayout<ExactSceneFieldSpan>.stride
    guard let end = wire.utf8.firstIndex(of: 10),
      let data = Data(base64Encoded: String(wire[..<end])), !data.isEmpty,
      data.count.isMultiple(of: width)
    else { return nil }
    text = String(wire[wire.utf8.index(after: end)...])
    spans = data.withUnsafeBytes { bytes in
      stride(from: 0, to: bytes.count, by: width).map {
        bytes.loadUnaligned(fromByteOffset: $0, as: ExactSceneFieldSpan.self)
      }
    }
    let units = text as NSString
    func splitsPair(_ at: Int) -> Bool {
      at > 0 && at < units.length && UTF16.isLeadSurrogate(units.character(at: at - 1))
        && UTF16.isTrailSurrogate(units.character(at: at))
    }
    for span in spans {
      let (start, end) = (Int(span.start), Int(span.end))
      guard start < end, end <= units.length, !splitsPair(start), !splitsPair(end) else {
        return nil
      }
    }
  }

  /// Swift's `==` also accepts canonically equivalent text, whose offsets can differ.
  func matches(_ live: NSTextStorage?) -> Bool { live?.mutableString.isEqual(to: text) == true }

  /// Nothing while the editor holds other text than the spans were computed for.
  func spans(over live: NSTextStorage?) -> [ExactSceneFieldSpan] { matches(live) ? spans : [] }
}

extension [ExactSceneFieldSpan] {
  /// Rendering attributes fill square backgrounds over any layer behind the text. One rounded
  /// span moves every background to `FieldChips`, so later spans still win overlaps.
  var drawsChips: Bool { contains { $0.flags & 2 != 0 && $0.radius > 0 } }
}

extension NSTextLayoutManager {
  private func fieldRange(_ span: ExactSceneFieldSpan, _ length: Int) -> NSTextRange? {
    let end = min(Int(span.end), length)
    guard Int(span.start) < end, let content = textContentManager,
      let a = content.location(content.documentRange.location, offsetBy: Int(span.start)),
      let b = content.location(content.documentRange.location, offsetBy: end)
    else { return nil }
    return NSTextRange(location: a, end: b)
  }

  @MainActor func paintField(
    _ spans: [ExactSceneFieldSpan], _ length: Int, in fragment: NSTextRange?,
    _ colour: (UInt32, UInt32) -> Any
  ) {
    let chips = spans.drawsChips
    for span in spans {
      guard var range = fieldRange(span, length) else { continue }
      if let fragment {
        guard let part = range.intersection(fragment) else { continue }
        range = part
      }
      if span.flags & 1 != 0 {
        addRenderingAttribute(.foregroundColor, value: colour(span.light, span.dark), for: range)
      }
      if span.flags & 2 != 0 && !chips {
        let background = colour(span.background_light, span.background_dark)
        addRenderingAttribute(.backgroundColor, value: background, for: range)
      }
      for (bit, key) in [
        (UInt32(8), NSAttributedString.Key.underlineStyle), (16, .strikethroughStyle),
      ] where span.flags & bit != 0 {
        addRenderingAttribute(key, value: NSUnderlineStyle.single.rawValue, for: range)
      }
    }
  }

  /// One rectangle per line of each background, as tall as the font rather than the line.
  fileprivate func chips(
    _ spans: [ExactSceneFieldSpan], _ length: Int, _ font: FieldFont, _ origin: CGPoint,
    _ colour: (UInt32, UInt32) -> CGColor
  ) -> [FieldChips.Chip] {
    guard spans.drawsChips else { return [] }
    let width = textContainer?.size.width ?? 0
    var chips: [FieldChips.Chip] = []
    for span in spans where span.flags & 2 != 0 {
      guard let range = fieldRange(span, length) else { continue }
      let fill = colour(span.background_light, span.background_dark)
      var last = CGRect.null
      enumerateTextSegments(in: range, type: .standard, options: []) { _, frame, baseline, _ in
        // Spaces that hang at a wrap extend past the container.
        let right = width > 0 ? min(frame.maxX, width) : frame.maxX
        guard right > frame.minX else { return true }
        let rect = CGRect(
          x: origin.x + frame.minX, y: origin.y + frame.minY + baseline - font.ascender,
          width: right - frame.minX, height: font.ascender - font.descender)
        // The last line of a range that ends the document is reported twice.
        guard rect != last else { return true }
        last = rect
        chips.append(.init(rect: rect, radius: CGFloat(span.radius), fill: fill))
        return true
      }
    }
    return chips
  }
}

/// Rounded backgrounds behind an editor's text.
final class FieldChips: CALayer {
  struct Chip: Equatable {
    let rect: CGRect
    let radius: CGFloat
    let fill: CGColor
  }
  private var chips: [Chip] = []

  func show(
    _ spans: [ExactSceneFieldSpan], in layout: NSTextLayoutManager, length: Int, font: FieldFont,
    origin: CGPoint, _ colour: (UInt32, UInt32) -> CGColor
  ) {
    let next = layout.chips(spans, length, font, origin, colour)
    guard next != chips else { return }
    chips = next
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    while (sublayers?.count ?? 0) > next.count { sublayers?.last?.removeFromSuperlayer() }
    while (sublayers?.count ?? 0) < next.count { addSublayer(CALayer()) }
    for (layer, chip) in zip(sublayers ?? [], next) {
      layer.frame = chip.rect
      layer.cornerRadius = min(chip.radius, chip.rect.width / 2, chip.rect.height / 2)
      layer.backgroundColor = chip.fill
    }
    CATransaction.commit()
  }
}

/// Runs `done` once the input method has finished. Confirming the same candidate can skip both
/// the edit and selection callbacks, so this polls as the run loop goes idle.
final class CompositionWatch {
  let observer: CFRunLoopObserver?

  init(_ composing: @escaping () -> Bool, done: @escaping () -> Void) {
    observer = CFRunLoopObserverCreateWithHandler(
      nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0
    ) { observer, _ in
      guard !composing() else { return }
      CFRunLoopObserverInvalidate(observer)
      done()
    }
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
  }
  deinit { observer.map(CFRunLoopObserverInvalidate) }
}
