#if canImport(UIKit)
  import UIKit
  typealias FieldFace = UIFont
#else
  import AppKit
  typealias FieldFace = NSFont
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
  func matches(_ live: String) -> Bool { (live as NSString).isEqual(to: text) }

  /// Nothing while the editor holds other text than the spans were computed for.
  func spans(over live: NSTextStorage?) -> [ExactSceneFieldSpan] { matches(live) ? spans : [] }
}

extension [ExactSceneFieldSpan] {
  /// Rendering attributes fill square backgrounds over any layer behind the text. One rounded
  /// span moves every background to `FieldChips`, so later spans still win overlaps.
  var drawsChips: Bool { contains { $0.flags & 2 != 0 && $0.radius > 0 } }
}

extension ExactSceneFieldSpan {
  var range: NSRange { NSRange(location: Int(start), length: Int(end) - Int(start)) }

  @MainActor func paint(
    _ colour: (UInt32, UInt32) -> Any, skipBackground: Bool = false,
    _ add: (NSAttributedString.Key, Any) -> Void
  ) {
    if flags & 1 != 0 { add(.foregroundColor, colour(light, dark)) }
    if flags & 2 != 0 && !skipBackground {
      add(.backgroundColor, colour(background_light, background_dark))
    }
    if flags & 8 != 0 { add(.underlineStyle, NSUnderlineStyle.single.rawValue) }
    if flags & 16 != 0 { add(.strikethroughStyle, NSUnderlineStyle.single.rawValue) }
  }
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
    _ spans: [ExactSceneFieldSpan], _ length: Int, _ fragment: NSTextRange?,
    _ colour: (UInt32, UInt32) -> Any
  ) {
    let chips = spans.drawsChips
    for span in spans {
      guard var range = fieldRange(span, length) else { continue }
      if let fragment {
        guard let part = range.intersection(fragment) else { continue }
        range = part
      }
      span.paint(colour, skipBackground: chips) { key, value in
        addRenderingAttribute(key, value: value, for: range)
      }
    }
  }

  /// One rectangle per line of each background, as tall as the font rather than the line.
  fileprivate func chips(
    _ spans: [ExactSceneFieldSpan], _ length: Int, _ font: FieldFace, _ origin: CGPoint,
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
    _ spans: [ExactSceneFieldSpan], in layout: NSTextLayoutManager, length: Int, font: FieldFace,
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

/// Confirming the same candidate can skip both edit and selection callbacks.
@MainActor enum FieldPaintCompletion {
  private static let key = unsafeBitCast(FieldPaintCompletion.self, to: UnsafeRawPointer.self)

  static func observer(_ editor: AnyObject) -> CFRunLoopObserver? {
    objc_getAssociatedObject(editor, key).map { $0 as! CFRunLoopObserver }
  }

  static func cancel(_ editor: AnyObject) {
    if let previous = observer(editor) {
      CFRunLoopObserverInvalidate(previous)
      objc_setAssociatedObject(editor, key, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }
  }

  static func watch<Editor: AnyObject>(
    _ editor: Editor, marked: @escaping (Editor) -> Bool, repaint: @escaping (Editor) -> Void
  ) {
    guard objc_getAssociatedObject(editor, key) == nil else { return }
    let observer = CFRunLoopObserverCreateWithHandler(
      nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0
    ) { [weak editor] observer, _ in
      guard let editor else { return CFRunLoopObserverInvalidate(observer) }
      guard !marked(editor) else { return }
      cancel(editor)
      repaint(editor)
    }
    objc_setAssociatedObject(editor, key, observer, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
  }
}

/// Resolve the weight by family. Copying the descriptor can pin the old PostScript face.
private func fieldFace(_ base: FieldFace, _ flags: UInt32) -> FieldFace {
  var font = base as CTFont
  let weight = flags >> 10
  if weight != 0 {
    let weights: [FieldFace.Weight] = [
      .ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black,
    ]
    let index = min(8, max(0, CGFloat(weight) / 100 - 1))
    let low = weights[Int(index)].rawValue
    let high = weights[min(8, Int(index) + 1)].rawValue
    let descriptor = CTFontDescriptorCreateWithAttributes(
      [
        kCTFontFamilyNameAttribute: CTFontCopyFamilyName(font),
        kCTFontTraitsAttribute: [kCTFontWeightTrait: low + (high - low) * (index - floor(index))],
      ] as CFDictionary)
    font = CTFontCreateWithFontDescriptor(descriptor, base.pointSize, nil)
  }
  let style = flags & 768
  let italic = style == 0 ? CTFontGetSymbolicTraits(base).contains(.traitItalic) : style == 512
  return
    (CTFontCreateCopyWithSymbolicTraits(font, 0, nil, italic ? .traitItalic : [], .traitItalic)
    ?? font) as FieldFace
}

/// Only a changed font should invalidate a paragraph. Compare against the runs TextKit
/// moved with the edit, including any characters that inherited the preceding font.
@MainActor func applyFieldFonts(
  _ storage: NSTextStorage, _ base: FieldFace, _ spans: [ExactSceneFieldSpan],
  resolve: (UInt32, UInt32?) -> FieldFace? = { _, _ in nil }
) {
  func runFace(_ flags: UInt32) -> FieldFace {
    let style = (flags >> 8) & 3
    let weight = flags >> 10
    let face = resolve(weight, style == 0 ? nil : style - 1) ?? fieldFace(base, flags)
    // Keep the field's other axes when a face change resets them to their defaults.
    guard var axes = CTFontCopyVariation(base) as? [NSNumber: NSNumber] else { return face }
    if weight != 0 { axes.removeValue(forKey: 0x7767_6874) }  // wght
    if style != 0 {
      axes.removeValue(forKey: 0x6974_616C)  // ital
      axes.removeValue(forKey: 0x736C_6E74)  // slnt
    }
    guard !axes.isEmpty else { return face }
    let current = CTFontCopyVariation(face) as? [NSNumber: NSNumber] ?? [:]
    axes.merge(current) { value, _ in value }
    let descriptor = CTFontDescriptorCreateWithAttributes(
      [kCTFontVariationAttribute: axes] as CFDictionary)
    return CTFontCreateCopyWithAttributes(face, 0, nil, descriptor) as FieldFace
  }

  var events: [Int: [Int]] = [storage.length: []]
  for (i, span) in spans.enumerated() where span.flags >= 256 {
    guard span.start < span.end, Int(span.end) <= storage.length else { continue }
    events[Int(span.start), default: []].append(i)
    events[Int(span.end), default: []].append(i)
  }
  var styles = IndexSet()
  var weights = IndexSet()
  var faces: [UInt32: FieldFace] = [0: base]
  var start = 0
  for end in events.keys.sorted() {
    if end > start {
      let style = styles.last.map { spans[$0].flags & 768 } ?? 0
      let weight = weights.last.map { spans[$0].flags & ~1023 } ?? 0
      let flags = style | weight
      let face = faces[flags] ?? runFace(flags)
      faces[flags] = face
      let range = NSRange(location: start, length: end - start)
      storage.enumerateAttribute(.font, in: range) { current, part, _ in
        if current as? FieldFace != face { storage.addAttribute(.font, value: face, range: part) }
      }
    }
    for i in events[end]! {
      if spans[i].start == end {
        if spans[i].flags & 768 != 0 { styles.insert(i) }
        if spans[i].flags >= 1024 { weights.insert(i) }
      } else {
        styles.remove(i)
        weights.remove(i)
      }
    }
    start = end
  }
}

extension NSMutableAttributedString {
  @MainActor func paintSpans(
    _ spans: [ExactSceneFieldSpan], _ colour: (UInt32, UInt32) -> Any
  ) {
    for span in spans where span.start < span.end && Int(span.end) <= length {
      span.paint(colour) { key, value in addAttribute(key, value: value, range: span.range) }
    }
  }
}
