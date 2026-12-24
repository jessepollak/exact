import CoreText
import UIKit

// NSString.size includes optical tracking for tabular figures. Exclude
// spaces because SF Pro Display kerns ". " and ", " at 20 pt and above.
private final class AsciiGlyphTable {
  let height: CGFloat
  private var widths = [CGFloat](repeating: .nan, count: 128)

  init(_ font: UIFont) {
    let attrs: [NSAttributedString.Key: Any] = [.font: font]
    height = ("0" as NSString).size(withAttributes: attrs).height
    var chars = Array("0123456789.,+-:%$".utf16)
    var glyphs = [CGGlyph](repeating: 0, count: chars.count)
    CTFontGetGlyphsForCharacters(font as CTFont, &chars, &glyphs, chars.count)
    for i in chars.indices where glyphs[i] != 0 {
      let size = (String(UnicodeScalar(chars[i])!) as NSString).size(withAttributes: attrs)
      if size.height == height { widths[Int(chars[i])] = size.width }
    }
  }

  func size(_ text: Slice<UnsafeBufferPointer<UInt8>>) -> CGSize? {
    var sum: CGFloat = 0
    for byte in text {
      guard byte < 128, !widths[Int(byte)].isNaN else { return nil }
      sum += widths[Int(byte)]
    }
    return CGSize(width: sum, height: height)
  }
}

final class TextMeasurementResources {
  var breaks: CFStringTokenizer?
  private struct Style: Hashable {
    let font: MeasurementFont, height: CGFloat?, alignment: UInt32, mode: NSLineBreakMode
    let spacing: Float, direction: UInt32, useBounds: Bool, hyphenate: Bool
  }
  private var attributes: [Style: [NSAttributedString.Key: Any]] = [:]
  private var ascii: [UIFont: AsciiGlyphTable] = [:]
  private var configured: TypographyLabel?
  private var projection: UILabel?
  func measure(
    _ runs: UnsafeBufferPointer<ExactSceneMeasureRun>, _ p: ExactSceneMeasureParagraph,
    _ bytes: UnsafeBufferPointer<UInt8>, _ width: Float,
    _ resolveFont: (ExactSceneResolvedStyle) -> UIFont
  ) -> ExactSceneMetrics {
    var baseline: CGFloat = 0
    var height: CGFloat? = p.strut.line_height_set == 0 ? nil : CGFloat(p.strut.line_height)
    #if DEVELOPMENT
      if ProcessInfo.processInfo.arguments.contains("line-height-drawn-not-measured") {
        height = nil
      }
    #endif
    // Keep authored line boxes fractional through layout. Rounding each paragraph
    // before stacking it would move every following baseline.
    func fittedHeight(_ value: CGFloat) -> Float {
      if height != nil { return Float(value) }
      let scale = max(1, UITraitCollection.current.displayScale)
      return Float(ceil(value * scale) / scale)
    }
    let settings = paragraphSettings(p.clamp, p.overflow, p.whitespace)
    let rtl = p.direction == SceneKernelDirection.rtl.rawValue
    let minimum = width == 0 && width.sign == .minus
    let simple = runs.count == 1 && runs[0].style.spacing == 0 && !rtl
    if simple, let run = runs.first, run.text_count > 0,
      Int(run.text_offset) + Int(run.text_count) <= bytes.count
    {
      let font = resolveFont(run.style)
      var size: CGSize?
      if run.style.numeric == SceneKernelFontVariantNumeric.tabularnums.rawValue,
        MeasurementFont(run.style, bytes).usesPlainSystemFont
      {
        if ascii[font] == nil {
          if ascii.count == 64 { ascii.removeAll(keepingCapacity: true) }
          ascii[font] = AsciiGlyphTable(font)
        }
        size = ascii[font]?.size(
          bytes[Int(run.text_offset)..<Int(run.text_offset + run.text_count)])
      }
      if size == nil {
        let text = measurementText(run, bytes)
        let spaceExceedsOffer = minimum && run.style.family <= 2
        if !text.utf8.contains(where: { $0 == 9 || $0 == 10 || ($0 == 32 && spaceExceedsOffer) })
          && isCleanParagraph(text, SceneKernelWhiteSpace(rawValue: p.whitespace)!)
        {
          size = (text as NSString).size(withAttributes: [.font: font])
        }
      }
      if let s = size, height.map({ (s.height / $0).rounded() <= 1 }) ?? true,
        !width.isFinite || layoutAdvance(s.width) <= width
      {
        let h = fittedHeight(height ?? s.height)
        return ExactSceneMetrics(
          width: layoutAdvance(s.width), height: h,
          baseline: clampBaseline(typographyBaseline(font, height), height: h))
      }
    }
    let hyphenate = p.hyphens == SceneKernelHyphens.auto.rawValue
    // Let the same label choose discretionary breaks in measurement and display.
    let useBounds = simple && !hyphenate && settings.0 == 0 && settings.1 == .byWordWrapping
    func buildRun(_ run: ExactSceneMeasureRun) -> NSAttributedString {
      let font = resolveFont(run.style)
      baseline = max(baseline, typographyBaseline(font, height))
      let style = Style(
        font: MeasurementFont(run.style, bytes), height: height, alignment: p.alignment,
        mode: settings.1, spacing: run.style.spacing, direction: p.direction, useBounds: useBounds,
        hyphenate: hyphenate)
      let text = measurementText(run, bytes)
      if text == "\u{FFFC}\u{2060}" || text == "\u{2060}\u{FFFC}", run.style.spacing > 0 {
        var base = lineAttributes(
          font, height, textAlignment(p.alignment), settings.1, 0,
          rtl ? .rightToLeft : .leftToRight, hyphenate: hyphenate)
        if useBounds, height != nil { base[.baselineOffset] = 0 }
        return inlinePadSpacer(
          CGFloat(run.style.spacing), leading: text.hasPrefix("\u{FFFC}"), attrs: base)
      }
      if let hit = attributes[style] { return NSAttributedString(string: text, attributes: hit) }
      var built = lineAttributes(
        font, height, textAlignment(p.alignment), settings.1, CGFloat(run.style.spacing),
        rtl ? .rightToLeft : .leftToRight, hyphenate: hyphenate)
      // boundingRect shortens line fragments for a positive offset. The
      // baseline is measured separately. Keep UILabel's attributes intact.
      if useBounds, height != nil { built[.baselineOffset] = 0 }
      if attributes.count == 64 { attributes.removeAll(keepingCapacity: true) }
      attributes[style] = built
      return NSAttributedString(string: text, attributes: built)
    }
    let content: NSAttributedString =
      runs.count == 1
      ? buildRun(runs[0])
      : runs.reduce(into: NSMutableAttributedString()) { $0.append(buildRun($1)) }
    let paragraph = paragraphText(content, p.whitespace)
    let prewrap = p.whitespace == SceneKernelWhiteSpace.prewrap.rawValue
    let final = prewrap ? prewrappedLayout(paragraph) : paragraph
    let width = fittingWidth(width, final, p.wrap, self)
    if useBounds {
      let box = CGSize(
        width: width.isFinite ? CGFloat(width) : .greatestFiniteMagnitude,
        height: .greatestFiniteMagnitude)
      let m = final.boundingRect(
        with: box, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil
      ).size
      let h =
        height.flatMap { $0 > 0 && m.height > 0 ? $0 * max(1, (m.height / $0).rounded()) : nil }
        ?? m.height
      let mh = fittedHeight(h)
      // TextKit keeps the inline advance of preserved editor lines between physical pixels.
      return ExactSceneMetrics(
        width: minimum || prewrap ? layoutAdvance(m.width) : Float(ceil(m.width)), height: mh,
        baseline: clampBaseline(baseline, height: mh))
    }
    let label = configured ?? TypographyLabel()
    let measuring = projection ?? makeSizingLabel()
    (configured, projection, label.numberOfLines, label.lineBreakMode, label.attributedText) = (
      label, measuring, settings.0, settings.1, final
    )
    let measured = label.sizeThatFits(
      CGSize(width: CGFloat(width), height: .greatestFiniteMagnitude), projection: measuring)
    measuring.attributedText = nil
    label.attributedText = nil
    let mh = Float(measured.height)
    return ExactSceneMetrics(
      width: Float(ceil(measured.width)), height: mh,
      baseline: clampBaseline(baseline, height: mh))
  }
}

func inlinePadSpacer(
  _ width: CGFloat, leading: Bool, attrs: [NSAttributedString.Key: Any]
) -> NSAttributedString {
  let att = NSTextAttachment()
  (att.image, att.bounds) = (UIImage(), CGRect(x: 0, y: 0, width: width, height: 0))
  var join = attrs
  join.removeValue(forKey: .kern)
  join.removeValue(forKey: .attachment)
  join[NSAttributedString.Key("ExactInlineSpacer")] = true
  var pad = join
  pad[inlineSymbol] = attrs[inlineSymbol]
  join.removeValue(forKey: inlineSymbol)
  pad[.attachment] = att
  let out = NSMutableAttributedString(
    string: leading ? "\u{FFFC}" : "\u{2060}", attributes: leading ? pad : join)
  out.append(
    NSAttributedString(
      string: leading ? "\u{2060}" : "\u{FFFC}", attributes: leading ? join : pad))
  return out
}

struct InlinePill: Hashable {
  let id: UInt32
  let color: UIColor
  let radius, top, bottom: CGFloat
  let padded: Bool
  var edge: UIColor? = nil
  var symbol: String = ""
  var tint: UIColor? = nil
}

struct InlineSymbol: Hashable {
  let image: UIImage
  let points, left: CGFloat
  let tint: UIColor?
}

let inlineSymbol = NSAttributedString.Key("ExactInlineSymbol")
let inlinePill = NSAttributedString.Key("ExactInlinePill")

func stripInlineSpacers(_ source: NSAttributedString) -> String {
  var out = ""
  let ns = source.string as NSString
  source.enumerateAttribute(
    NSAttributedString.Key("ExactInlineSpacer"), in: NSRange(location: 0, length: source.length)
  ) { v, r, _ in
    if v == nil { out.append(ns.substring(with: r)) }
  }
  return out
}

// The pill's glyphs on one line, without the spaces that hang at a wrap, and its vertical edges.
private func inlinePillLine(
  _ pill: InlinePill, _ layout: NSLayoutManager, _ text: NSAttributedString, _ range: NSRange,
  _ glyphs: NSRange, _ line: CGRect, _ lineGlyphs: NSRange, truncates: Bool
) -> (NSRange, CGFloat, CGFloat)? {
  var run = NSIntersectionRange(glyphs, lineGlyphs)
  // A tail ellipsis belongs to none of the runs it hides.
  if truncates && lineGlyphs.length > 0 {
    let hidden = layout.truncatedGlyphRange(inLineFragmentForGlyphAt: lineGlyphs.location)
    if hidden.location != NSNotFound {
      run = NSIntersectionRange(run, NSRange(location: 0, length: hidden.location))
    }
  }
  if NSMaxRange(run) == NSMaxRange(lineGlyphs) {
    let string = text.string as NSString
    while run.length > 0,
      [9, 10, 13, 32, 0x2028, 0x2029].contains(
        string.character(at: layout.characterIndexForGlyph(at: NSMaxRange(run) - 1)))
    {
      run.length -= 1
    }
  }
  guard run.length > 0 else { return nil }
  var (top, bottom) = (CGFloat.infinity, -CGFloat.infinity)
  let characters = NSIntersectionRange(
    range, layout.characterRange(forGlyphRange: run, actualGlyphRange: nil))
  text.enumerateAttribute(.font, in: characters) { value, range, _ in
    guard let font = value as? UIFont else { return }
    let glyph = max(run.location, layout.glyphIndexForCharacter(at: range.location))
    let baseline = line.minY + layout.location(forGlyphAt: glyph).y
    top = min(top, baseline - font.ascender)
    bottom = max(bottom, baseline - font.descender)
  }
  guard top < bottom else { return nil }
  // Vertical padding stops short of the line's edges, so pills on consecutive
  // lines stay apart. The glyph box itself is never cut.
  let inset = min(1, max(0, (line.height - (bottom - top)) / 2))
  return (
    run, min(top, max(top - pill.top, line.minY + inset)),
    max(bottom, min(bottom + pill.bottom, line.maxY - inset))
  )
}

@MainActor
private func drawInlinePills(
  _ attr: NSAttributedString, in content: CGRect, lines: Int, mode: NSLineBreakMode,
  traits: UITraitCollection, dy: @autoclosure () -> CGFloat
) {
  guard attr.length > 0 else { return }
  var built: (NSTextStorage, NSLayoutManager, NSTextContainer, CGFloat)?
  attr.enumerateAttribute(inlinePill, in: NSRange(location: 0, length: attr.length)) {
    v, range, _ in
    guard let pill = v as? InlinePill else { return }
    if built == nil {
      let storage = NSTextStorage(attributedString: attr)
      let layout = NSLayoutManager()
      let box = NSTextContainer(
        size: CGSize(width: max(0, content.width), height: .greatestFiniteMagnitude))
      (box.lineFragmentPadding, box.maximumNumberOfLines, box.lineBreakMode) = (0, lines, mode)
      layout.addTextContainer(box)
      storage.addLayoutManager(layout)
      layout.ensureLayout(for: box)
      built = (storage, layout, box, dy())
    }
    guard let (_, layout, box, y0) = built else { return }
    let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
    guard glyphs.length > 0 else { return }
    pill.color.resolvedColor(with: traits).setFill()
    layout.enumerateLineFragments(forGlyphRange: glyphs) { line, _, _, lineGlyphs, _ in
      guard
        let (run, top, bottom) = inlinePillLine(
          pill, layout, attr, range, glyphs, line, lineGlyphs,
          truncates: mode == .byTruncatingTail)
      else { return }
      layout.enumerateEnclosingRects(
        forGlyphRange: run, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
        in: box
      ) { rect, _ in
        let r = CGRect(
          x: content.minX + rect.minX, y: y0 + top, width: rect.width, height: bottom - top)
        if r.width > 0 && r.height > 0 {
          let path = UIBezierPath(roundedRect: r, cornerRadius: min(pill.radius, min(r.width, r.height) / 2))
          path.fill()
          if let edge = pill.edge, let ctx = UIGraphicsGetCurrentContext() {
            ctx.saveGState()
            path.addClip()
            edge.resolvedColor(with: traits).setStroke()
            path.lineWidth = 2
            path.stroke()
            ctx.restoreGState()
          }
        }
      }
      let chars = layout.characterRange(forGlyphRange: run, actualGlyphRange: nil)
      attr.enumerateAttribute(inlineSymbol, in: chars) { value, range, _ in
        guard let symbol = value as? InlineSymbol,
          let font = attr.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont else { return }
        let glyph = layout.glyphIndexForCharacter(at: range.location)
        let location = layout.location(forGlyphAt: glyph)
        let size = symbol.image.size
        let x = content.minX + line.minX + location.x + symbol.left + (symbol.points - size.width) / 2
        let y = y0 + line.minY + location.y - font.capHeight / 2 - size.height / 2
        let scale = max(1, traits.displayScale)
        let ink = symbol.tint ?? attr.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? UIColor ?? .label
        symbol.image.withTintColor(ink.resolvedColor(with: traits), renderingMode: .alwaysOriginal)
          .draw(in: CGRect(x: (x * scale).rounded() / scale, y: (y * scale).rounded() / scale,
            width: size.width, height: size.height))
      }
    }
  }
}

@MainActor
func drawInlinePills(_ label: UILabel, in content: CGRect, traits: UITraitCollection) {
  guard let attr = label.attributedText else { return }
  drawInlinePills(
    attr, in: content, lines: label.numberOfLines, mode: label.lineBreakMode,
    traits: traits,
    dy: label.textRect(forBounds: content, limitedToNumberOfLines: label.numberOfLines).minY)
}

@MainActor
func drawInlinePills(_ view: UITextView, in content: CGRect) {
  drawInlinePills(
    view.textStorage, in: content, lines: view.textContainer.maximumNumberOfLines,
    mode: view.textContainer.lineBreakMode, traits: view.traitCollection,
    dy: view.textContainerInset.top)
}
