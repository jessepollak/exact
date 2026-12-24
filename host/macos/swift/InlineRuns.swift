import AppKit
import CoreText

typealias MacMarkdownSpan = (length: Int, font: NSFont, decoration: UInt32)

final class MacInlinePill: NSObject {
  let id: UInt32
  let color: NSColor
  let packed: UInt32
  let radius: CGFloat
  let padTop: CGFloat
  let padBottom: CGFloat
  let edge: UInt32

  init(id: UInt32, packed: UInt32, radius: CGFloat, padTop: CGFloat, padBottom: CGFloat, edge: UInt32 = 0) {
    self.id = id
    self.packed = packed
    self.color = packedNSColor(packed)
    self.radius = radius
    self.padTop = padTop
    self.padBottom = padBottom
    self.edge = edge
  }

  override func isEqual(_ object: Any?) -> Bool {
    guard let other = object as? MacInlinePill else { return false }
    return id == other.id && packed == other.packed && radius == other.radius
      && padTop == other.padTop && padBottom == other.padBottom && edge == other.edge
  }

  override var hash: Int {
    var hasher = Hasher()
    hasher.combine(id)
    hasher.combine(packed)
    hasher.combine(radius)
    hasher.combine(padTop)
    hasher.combine(padBottom)
    hasher.combine(edge)
    return hasher.finalize()
  }
}

private struct MacInlineSymbol: Hashable {
  let name: String
  let tint: UInt32
  let left: CGFloat

  func draw(_ font: NSFont, x: CGFloat, baseline: CGFloat, flipped: Bool, fallback: NSColor?, in ctx: CGContext) {
    let points = font.pointSize.rounded() - 2
    guard points > 0, let image = macTemplateIcon(
      String(name.dropFirst(name.hasPrefix("symbol:") ? 7 : 0)), points,
      tint: tint == 0 ? fallback ?? .labelColor : packedNSColor(tint)) else { return }
    let center = baseline + (flipped ? -1 : 1) * font.capHeight / 2
    let raw = CGRect(x: x + left + (points - image.size.width) / 2,
      y: center - image.size.height / 2, width: image.size.width, height: image.size.height)
    let device = ctx.convertToDeviceSpace(raw)
    let snapped = ctx.convertToUserSpace(CGRect(origin: CGPoint(x: device.minX.rounded(), y: device.minY.rounded()), size: device.size))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: flipped)
    image.draw(in: snapped, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    NSGraphicsContext.restoreGraphicsState()
  }
}

private func macPaintPill(_ pill: MacInlinePill, _ rect: CGRect, in ctx: CGContext) {
  let r = min(pill.radius, min(rect.width, rect.height) / 2)
  ctx.saveGState()
  ctx.setFillColor(pill.color.cgColor)
  let path = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
  ctx.addPath(path)
  ctx.fillPath()
  if pill.edge & 255 != 0 {
    ctx.addPath(path)
    ctx.clip()
    ctx.addPath(path)
    ctx.setStrokeColor(packedNSColor(pill.edge).cgColor)
    ctx.setLineWidth(2)
    ctx.strokePath()
  }
  ctx.restoreGState()
}

private final class MacPadBox {
  let width: CGFloat
  init(_ width: CGFloat) { self.width = width }
}

private let macPadEmptyImage = NSImage(size: NSSize(width: 1, height: 1))

func makeMacInlinePadDelegate(_ width: CGFloat) -> CTRunDelegate? {
  var callbacks = CTRunDelegateCallbacks(
    version: kCTRunDelegateVersion1,
    dealloc: { ptr in Unmanaged<MacPadBox>.fromOpaque(ptr).release() },
    getAscent: { _ in 0 },
    getDescent: { _ in 0 },
    getWidth: { ptr in Unmanaged<MacPadBox>.fromOpaque(ptr).takeUnretainedValue().width }
  )
  return CTRunDelegateCreate(&callbacks, Unmanaged.passRetained(MacPadBox(width)).toOpaque())
}

private func macInlineSpacer(
  _ width: CGFloat, leading: Bool, attrs: [NSAttributedString.Key: Any]
) -> NSAttributedString {
  let attachment = NSTextAttachment()
  attachment.image = macPadEmptyImage
  attachment.bounds = CGRect(x: 0, y: 0, width: width, height: 0)
  var padAttrs = attrs
  padAttrs[.attachment] = attachment
  padAttrs.removeValue(forKey: .kern)
  padAttrs[MacInlineRuns.spacerKey] = true
  if let delegate = makeMacInlinePadDelegate(width) {
    padAttrs[NSAttributedString.Key(kCTRunDelegateAttributeName as String)] = delegate
  }
  var joinAttrs = attrs
  joinAttrs.removeValue(forKey: .kern)
  joinAttrs[MacInlineRuns.spacerKey] = true
  joinAttrs.removeValue(forKey: MacInlineRuns.symbolKey)
  let out = NSMutableAttributedString()
  let pad = NSAttributedString(string: "\u{FFFC}", attributes: padAttrs)
  let join = NSAttributedString(string: "\u{2060}", attributes: joinAttrs)
  if leading {
    out.append(pad)
    out.append(join)
  } else {
    out.append(join)
    out.append(pad)
  }
  return out
}

func macCleanInlineText(_ source: NSAttributedString, in ranges: [NSRange]) -> (String, Bool) {
  var out = ""
  var stripped = false
  let ns = source.string as NSString
  for range in ranges where range.length > 0 && NSMaxRange(range) <= source.length {
    source.enumerateAttribute(MacInlineRuns.spacerKey, in: range, options: []) { val, sub, _ in
      if val != nil {
        stripped = true
      } else {
        out.append(ns.substring(with: sub))
      }
    }
  }
  return (out, stripped)
}

func macCleanInlineAttributed(
  _ source: NSAttributedString, in ranges: [NSRange]
) -> (NSAttributedString, Bool) {
  let out = NSMutableAttributedString()
  var stripped = false
  for range in ranges where range.length > 0 && NSMaxRange(range) <= source.length {
    source.enumerateAttribute(MacInlineRuns.spacerKey, in: range, options: []) { val, sub, _ in
      if val != nil {
        stripped = true
      } else {
        out.append(source.attributedSubstring(from: sub))
      }
    }
  }
  return (out, stripped)
}

// Child views can still show the preceding revision. Resolve the runs once
// from the paragraph's snapshot and carry their ranges with its bitmap key.
struct MacInlineRuns: Hashable {
  static let enabled = true
  private struct PillStyle: Hashable {
    let id: UInt32
    let bgLight: UInt32
    let bgDark: UInt32
    let radius: Float
    let padTop: Float
    let padBottom: Float
    let hasHorizPad: Bool
    let symbol: String
    let symbolLight, symbolDark, edgeLight, edgeDark: UInt32
    let left: Float
    var usesCustomPill: Bool {
      !symbol.isEmpty || (edgeLight | edgeDark) & 255 != 0 || ((bgLight & 0xFF) != 0 || (bgDark & 0xFF) != 0)
        && (radius > 0 || padTop > 0 || padBottom > 0 || hasHorizPad)
    }
  }
  private struct EdgePad: Hashable {
    let width: Float
    let pill: PillStyle?
    let target: UInt32?
  }
  private struct Run: Hashable {
    var length = 0
    let font: NSFont
    let spacing: Float
    let decoration: UInt32
    let light, dark, target: UInt32?
    let pill: PillStyle?
    var leadingPads: [EdgePad] = []
    var trailingPads: [EdgePad] = []
  }

  private var runs: [Run] = []
  private(set) var joined: String?

  init() {}

  private static func pillStyle(_ snapshot: Snapshot, _ id: UInt32, _ insets: NSEdgeInsets)
    -> PillStyle?
  {
    let paint: ExactScenePaint? = snapshot.row(id, .paint)
    let adorn: ExactSceneInlineAdornment? = snapshot.row(id, .inlineadornment)
    let symbol = adorn.map { _ in snapshot.sideText(id, .inlineadornment) } ?? ""
    let bgLight = paint?.background_light ?? 0
    let bgDark = paint?.background_dark ?? 0
    guard (bgLight | bgDark) & 255 != 0 || adorn != nil else { return nil }
    let radius = paint.map { max(0, $0.top_left_x, $0.top_right_x, $0.bottom_right_x, $0.bottom_left_x) } ?? 0
    return PillStyle(
      id: id, bgLight: bgLight, bgDark: bgDark, radius: radius,
      padTop: Float(max(0, insets.top)), padBottom: Float(max(0, insets.bottom)),
      hasHorizPad: insets.left > 0 || insets.right > 0, symbol: symbol,
      symbolLight: adorn?.symbol_light ?? 0, symbolDark: adorn?.symbol_dark ?? 0,
      edgeLight: adorn?.edge_light ?? 0, edgeDark: adorn?.edge_dark ?? 0, left: Float(max(0, insets.left)))
  }

  @MainActor init(
    _ host: SessionView, _ snapshot: Snapshot, _ id: UInt32, _ text: String,
    _ fonts: inout MacUpdateFonts
  ) {
    let standalone = !text.isEmpty
    let direct = standalone ? macMarkdownRuns(host, snapshot, id, text, &fonts) : []
    if standalone && direct.isEmpty { return }
    let children = standalone ? [id] : snapshot.children(id)
    guard !children.isEmpty else { return }
    var content = ""
    var separator: Int?
    var afterCR = false
    var atStart = true
    var collected: [Run] = []
    func walk(
      _ child: UInt32, _ parentTarget: UInt32?, _ parentIsLink: Bool, _ parentPill: PillStyle?,
      _ fonts: inout MacUpdateFonts
    ) {
      guard let node = snapshot.node(child), node.kind == SceneKind.text.rawValue else { return }
      let childIsLink = snapshot.role(child) == .link
      let isLink = childIsLink || parentIsLink
      let pressable = (node.flags & SceneFlag.pressable) != 0 || childIsLink
      let target = pressable ? child : parentTarget
      let insets = standalone ? NSEdgeInsets() : macFieldInsets(snapshot, child)
      let pill = standalone ? nil : (Self.pillStyle(snapshot, child, insets) ?? parentPill)
      let padLeft = Float(max(0, insets.left))
      let padRight = Float(max(0, insets.right))
      let startIndex = collected.count
      let nested = standalone ? [] : snapshot.children(child)
      if !nested.isEmpty {
        for key in nested { walk(key, target, isLink, pill, &fonts) }
      } else {
        let source = standalone ? text : snapshot.text(child)
        if !source.isEmpty {
          let row: ExactSceneTextStyle? = snapshot.row(child, .textstyle)
          let style = row.map(snapshotTextStyleExtra)
          let ink: ExactSceneTextColour? = snapshot.row(child, .textcolour)
          let spacing = style?.spacing ?? 0
          let markdown =
            standalone ? direct : macMarkdownRuns(host, snapshot, child, source, &fonts)
          var spans = markdown.makeIterator()
          var remaining = 0
          var current = collected.count
          let mode = style?.whitespace ?? 0
          let preserve = macWhitespaceIsPre(mode)
          let keepLines = preserve || macWhitespaceIsPreLine(mode)
          // Keep a collapsed space with the run that supplied it, even when
          // the next non-space character belongs to another run.
          for scalar in source.unicodeScalars {
            if remaining <= 0 {
              let span = spans.next()
              remaining = span?.length ?? Int.max
              current = collected.count
              let font = span?.font ?? fonts.textFont(host, snapshot, child, row, style)
              collected.append(
                Run(
                  font: font, spacing: spacing,
                  decoration: span?.decoration ?? style?.decoration ?? 0,
                  light: ink?.light ?? (isLink ? 0x0066_CCFF : nil),
                  dark: ink?.dark ?? (isLink ? 0x409C_FFFF : nil), target: target, pill: pill))
            }
            remaining -= scalar.utf16.count
            let byte = scalar.value
            let pair = afterCR && byte == 10
            afterCR = byte == 13
            if pair { continue }
            if keepLines && (byte == 10 || byte == 13) {
              separator = nil
              content.append("\n")
              collected[current].length += 1
              atStart = true
              continue
            }
            if !preserve && (byte == 32 || byte == 9 || byte == 10 || byte == 12 || byte == 13) {
              if !atStart && separator == nil { separator = current }
              continue
            }
            if let prior = separator {
              content.append(" ")
              collected[prior].length += 1
              separator = nil
            }
            content.unicodeScalars.append(scalar)
            collected[current].length += scalar.utf16.count
            atStart = false
          }
        }
      }
      let symbolPill = pill.flatMap { $0.id == child && !$0.symbol.isEmpty ? $0 : nil }
      if padLeft > 0 || padRight > 0 || symbolPill != nil {
        if let first = collected[startIndex...].firstIndex(where: { $0.length > 0 }),
          let last = collected[startIndex...].lastIndex(where: { $0.length > 0 })
        {
          if padLeft > 0 || symbolPill != nil {
            let extra = symbolPill == nil ? 0 : Float(collected[first].font.pointSize.rounded() + 2)
            collected[first].leadingPads.insert(
              EdgePad(width: padLeft + extra, pill: pill, target: target), at: 0)
          }
          if padRight > 0 {
            collected[last].trailingPads.append(
              EdgePad(width: padRight, pill: pill, target: target))
          }
        }
      }
    }
    for child in children { walk(child, nil, false, nil, &fonts) }
    runs = collected
    joined = content
  }

  func attributed(_ style: NSParagraphStyle, _ fallback: Any, _ dark: Bool) -> NSAttributedString? {
    guard let joined else { return nil }
    let active = runs.filter { $0.length > 0 }
    if !hasSpacers {
      let result = NSMutableAttributedString(string: joined)
      var start = 0
      for run in active {
        let attrs = Self.attributes(for: run, style: style, fallback: fallback, dark: dark)
        result.setAttributes(attrs, range: NSRange(location: start, length: run.length))
        start += run.length
      }
      return result
    }
    let ns = joined as NSString
    let result = NSMutableAttributedString()
    var start = 0
    for run in active {
      let attrs = Self.attributes(for: run, style: style, fallback: fallback, dark: dark)
      for pad in run.leadingPads {
        var padAttrs = Self.spacerAttributes(from: attrs, pad: pad, dark: dark)
        if let pill = pad.pill, !pill.symbol.isEmpty, pad.width > pill.left {
          let tint = dark ? pill.symbolDark : pill.symbolLight
          padAttrs[Self.symbolKey] = MacInlineSymbol(
            name: pill.symbol, tint: tint, left: CGFloat(pill.left))
        }
        result.append(macInlineSpacer(CGFloat(pad.width), leading: true, attrs: padAttrs))
      }
      let slice = ns.substring(with: NSRange(location: start, length: run.length))
      result.append(NSAttributedString(string: slice, attributes: attrs))
      for pad in run.trailingPads {
        let padAttrs = Self.spacerAttributes(from: attrs, pad: pad, dark: dark)
        result.append(macInlineSpacer(CGFloat(pad.width), leading: false, attrs: padAttrs))
      }
      start += run.length
    }
    return result
  }

  private static func applyPill(
    _ pill: PillStyle?, dark: Bool, to attrs: inout [NSAttributedString.Key: Any]
  ) {
    attrs.removeValue(forKey: Self.pillKey)
    attrs.removeValue(forKey: .backgroundColor)
    guard let pill else { return }
    let bg = dark ? pill.bgDark : pill.bgLight
    if pill.usesCustomPill {
      attrs[Self.pillKey] = MacInlinePill(
        id: pill.id, packed: bg, radius: CGFloat(pill.radius),
        padTop: CGFloat(pill.padTop), padBottom: CGFloat(pill.padBottom),
        edge: dark ? pill.edgeDark : pill.edgeLight)
    } else {
      attrs[.backgroundColor] = packedNSColor(bg)
    }
  }

  private static func spacerAttributes(
    from base: [NSAttributedString.Key: Any], pad: EdgePad, dark: Bool
  ) -> [NSAttributedString.Key: Any] {
    var attrs = base
    Self.applyPill(pad.pill, dark: dark, to: &attrs)
    attrs.removeValue(forKey: Self.linkKey)
    if macosHasHrefs || macosHasInlineControls, let target = pad.target {
      attrs[Self.linkKey] = target
    }
    return attrs
  }

  private static func attributes(
    for run: Run, style: NSParagraphStyle, fallback: Any, dark: Bool
  ) -> [NSAttributedString.Key: Any] {
    var attrs = macTextDecoration(run.decoration)
    attrs[.paragraphStyle] = style
    attrs[.font] = run.font
    if run.spacing != 0 { attrs[.kern] = CGFloat(run.spacing) }
    attrs[.foregroundColor] = (dark ? run.dark : run.light).map(packedNSColor) ?? fallback
    if macosHasHrefs || macosHasInlineControls, let target = run.target {
      attrs[Self.linkKey] = target
    }
    Self.applyPill(run.pill, dark: dark, to: &attrs)
    return attrs
  }

  func drawPills(
    _ line: CTLine, origin: CGPoint, baseline: CGFloat, lineHeight: CGFloat?, in ctx: CGContext
  ) {
    guard hasPills else { return }
    let metrics = macLineMetrics(line, lineHeight)
    let lineTop = baseline + metrics.baseline
    drawMacInlinePills(
      line, origin: origin, baseline: baseline, lineBottom: lineTop - metrics.height,
      lineTop: lineTop, in: ctx)
  }

  func drawTruncated(
    _ tail: NSAttributedString, first: NSRange, in drawRect: CGRect, alignment: NSTextAlignment,
    baseline: CGFloat, line: CTLine, lineHeight: CGFloat?, in ctx: CGContext
  ) -> Bool {
    guard hasPills else { return false }
    if let (truncated, x) = macTruncatedLine(
      tail, first: first, in: drawRect, alignment: alignment)
    {
      let metrics = macLineMetrics(line, lineHeight)
      let lineTop = baseline + metrics.baseline
      drawMacInlinePills(
        truncated, origin: CGPoint(x: x, y: 0), baseline: baseline,
        lineBottom: lineTop - metrics.height, lineTop: lineTop, in: ctx)
      ctx.textPosition = CGPoint(x: x, y: baseline)
      CTLineDraw(truncated, ctx)
    }
    return true
  }

  var hasLinks: Bool { runs.contains { $0.target != nil } }
  var hasPills: Bool {
    runs.contains {
      ($0.pill?.usesCustomPill == true)
        || $0.leadingPads.contains { $0.pill?.usesCustomPill == true }
        || $0.trailingPads.contains { $0.pill?.usesCustomPill == true }
    }
  }
  var hasSpacers: Bool {
    runs.contains { !$0.leadingPads.isEmpty || !$0.trailingPads.isEmpty }
  }
  static let linkKey = NSAttributedString.Key("MacInlineLink")
  static let symbolKey = NSAttributedString.Key("MacInlineSymbol")
  static let pillKey = NSAttributedString.Key("MacInlinePill")
  static let spacerKey = NSAttributedString.Key("MacInlineSpacer")
}

// The line's extent without the spaces that hang at a wrap.
private func macVisibleSpan(_ line: CTLine, _ runs: [CTRun]) -> (minX: CGFloat, maxX: CGFloat) {
  let hanging = CGFloat(CTLineGetTrailingWhitespaceWidth(line))
  let end = CTLineGetStringRange(line)
  guard hanging > 0,
    let tail = runs.first(where: {
      let range = CTRunGetStringRange($0)
      return range.location + range.length == end.location + end.length
    })
  else { return (-.infinity, .infinity) }
  var start = CGPoint.zero
  CTRunGetPositions(tail, CFRange(location: 0, length: 1), &start)
  if CTRunGetStatus(tail).contains(.rightToLeft) { return (start.x + hanging, .infinity) }
  let width = CGFloat(CTRunGetTypographicBounds(tail, CFRange(), nil, nil, nil))
  return (-.infinity, start.x + width - hanging)
}

func macTruncatedLine(
  _ tail: NSAttributedString, first: NSRange, in rect: CGRect, alignment: NSTextAlignment
) -> (line: CTLine, x: CGFloat)? {
  guard tail.length > 0 else { return nil }
  var sliceLen = first.length
  let ns = tail.string as NSString
  while sliceLen > 0 {
    let ch = ns.character(at: sliceLen - 1)
    if ch == 10 || ch == 13 { sliceLen -= 1 } else { break }
  }
  let lineStr = NSMutableAttributedString(
    attributedString: tail.attributedSubstring(from: NSRange(location: 0, length: sliceLen)))
  var tokenAttrs = tail.attributes(at: max(0, sliceLen - 1), effectiveRange: nil)
  tokenAttrs.removeValue(forKey: MacInlineRuns.pillKey)
  tokenAttrs.removeValue(forKey: MacInlineRuns.symbolKey)
  tokenAttrs.removeValue(forKey: .attachment)
  tokenAttrs.removeValue(forKey: NSAttributedString.Key(kCTRunDelegateAttributeName as String))
  tokenAttrs.removeValue(forKey: MacInlineRuns.linkKey)
  tokenAttrs.removeValue(forKey: .backgroundColor)
  let ellipsis = NSAttributedString(string: "\u{2026}", attributes: tokenAttrs)
  if first.length < tail.length { lineStr.append(ellipsis) }
  let full = CTLineCreateWithAttributedString(lineStr)
  let token = CTLineCreateWithAttributedString(ellipsis)
  guard let truncated = CTLineCreateTruncatedLine(full, Double(rect.width), .end, token) else {
    return nil
  }
  let flush: CGFloat = alignment == .center ? 0.5 : (alignment == .right ? 1.0 : 0.0)
  let x = rect.minX + CGFloat(CTLineGetPenOffsetForFlush(truncated, flush, Double(rect.width)))
  return (truncated, x)
}

func drawMacInlinePills(
  _ line: CTLine, origin: CGPoint, baseline: CGFloat, lineBottom: CGFloat, lineTop: CGFloat,
  in ctx: CGContext
) {
  let runs = CTLineGetGlyphRuns(line) as! [CTRun]
  var active: MacInlinePill?
  var minX: CGFloat = 0
  var maxX: CGFloat = 0
  var maxAscent: CGFloat = 0
  var maxDescent: CGFloat = 0
  let visible = macVisibleSpan(line, runs)
  let lineHeight = lineTop - lineBottom
  var symbols: [(MacInlineSymbol, NSFont, CGFloat, NSColor?)] = []
  func flush() {
    minX = max(minX, visible.minX)
    maxX = min(maxX, visible.maxX)
    guard let pill = active, maxX > minX, maxAscent + maxDescent > 0 else { return }
    let glyphTop = baseline + maxAscent
    let glyphBottom = baseline - maxDescent
    // Vertical padding stops short of the line's edges, so pills on
    // consecutive lines stay apart. The glyph box itself is never cut.
    let inset = min(1, max(0, (lineHeight - maxAscent - maxDescent) / 2))
    let top = max(glyphTop, min(glyphTop + pill.padTop, lineTop - inset))
    let bottom = min(glyphBottom, max(glyphBottom - pill.padBottom, lineBottom + inset))
    let rect = CGRect(
      x: origin.x + minX,
      y: bottom,
      width: maxX - minX,
      height: top - bottom)
    macPaintPill(pill, rect, in: ctx)
    for (symbol, font, x, ink) in symbols where x >= minX && x + font.pointSize - 2 <= maxX {
      symbol.draw(font, x: origin.x + x, baseline: baseline, flipped: false, fallback: ink, in: ctx)
    }
  }
  for run in runs where CTRunGetGlyphCount(run) > 0 {
    let attrs = CTRunGetAttributes(run) as NSDictionary
    guard let pill = attrs[MacInlineRuns.pillKey] as? MacInlinePill else {
      flush()
      active = nil
      symbols.removeAll(keepingCapacity: true)
      continue
    }
    var start = CGPoint.zero
    CTRunGetPositions(run, CFRange(location: 0, length: 1), &start)
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    let width = CGFloat(CTRunGetTypographicBounds(run, CFRange(), &ascent, &descent, nil))
    let runMinX = start.x
    let runMaxX = start.x + width
    if active != pill {
      flush()
      symbols.removeAll(keepingCapacity: true)
    }
    if let symbol = attrs[MacInlineRuns.symbolKey] as? MacInlineSymbol, let font = attrs[NSAttributedString.Key.font] as? NSFont {
      symbols.append((symbol, font, start.x, attrs[NSAttributedString.Key.foregroundColor] as? NSColor))
    }
    if active == pill {
      minX = min(minX, runMinX)
      maxX = max(maxX, runMaxX)
      maxAscent = max(maxAscent, ascent)
      maxDescent = max(maxDescent, descent)
    } else {
      active = pill
      minX = runMinX
      maxX = runMaxX
      maxAscent = ascent
      maxDescent = descent
    }
  }
  flush()
}

private func isMacLineSpace(_ unit: unichar) -> Bool {
  switch unit {
  case 9, 10, 13, 32, 0x2028, 0x2029: return true
  default: return false
  }
}

private func macPillSpan(
  _ line: NSTextLineFragment, _ range: NSRange, truncates: Bool
) -> (minX: CGFloat, maxX: CGFloat)? {
  let text = line.attributedString.string as NSString
  let first = line.characterRange.location
  let last = NSMaxRange(line.characterRange)
  var end = NSMaxRange(range)
  if end == last {
    while end > range.location, isMacLineSpace(text.character(at: end - 1)) { end -= 1 }
  }
  if truncates {
    // TextKit reports zero for each character the ellipsis hides. The last
    // nonzero position before them belongs to the ellipsis.
    func hidden(_ i: Int) -> Bool {
      i > first && i < last && line.locationForCharacter(at: i).x == 0
    }
    if hidden(range.location) { return nil }
    if let cut = (range.location...end).first(where: hidden) { end = cut - 1 }
  }
  guard end > range.location else { return nil }
  let a = line.locationForCharacter(at: range.location).x
  let b = line.locationForCharacter(at: end).x
  return a == b ? nil : (min(a, b), max(a, b))
}

// Rectangles are in the view's coordinates, one for each line a pill crosses.
@MainActor func macParagraphPillRects(_ view: NSTextView, in rect: NSRect) -> [(
  rect: CGRect, pill: MacInlinePill, drawSymbol: ((CGContext) -> Void)?
)] {
  guard let layoutManager = view.textLayoutManager, let storage = view.textStorage,
    storage.length > 0
  else { return [] }
  let origin = view.textContainerOrigin
  let truncates = view.textContainer?.lineBreakMode == .byTruncatingTail
  var rects: [(rect: CGRect, pill: MacInlinePill, drawSymbol: ((CGContext) -> Void)?)] = []
  layoutManager.enumerateTextLayoutFragments(
    from: layoutManager.documentRange.location, options: [.ensuresLayout]
  ) { fragment in
    let fragFrame = fragment.layoutFragmentFrame.offsetBy(dx: origin.x, dy: origin.y)
    if fragFrame.minY > rect.maxY { return false }
    guard fragFrame.intersects(rect) else { return true }
    for lineFrag in fragment.textLineFragments {
      let lineRange = lineFrag.characterRange
      guard lineRange.length > 0 else { continue }
      let lineStr = lineFrag.attributedString
      let line = lineFrag.typographicBounds.offsetBy(dx: fragFrame.minX, dy: fragFrame.minY)
      let baseline = line.minY + lineFrag.glyphOrigin.y
      lineStr.enumerateAttribute(MacInlineRuns.pillKey, in: lineRange, options: []) {
        value, subRange, _ in
        guard let pill = value as? MacInlinePill else { return }
        if lineStr.attribute(.backgroundColor, at: subRange.location, effectiveRange: nil) != nil {
          return
        }
        guard let span = macPillSpan(lineFrag, subRange, truncates: truncates) else { return }
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        lineStr.enumerateAttribute(.font, in: subRange, options: []) { value, _, _ in
          guard let font = value as? NSFont else { return }
          ascent = max(ascent, font.ascender)
          descent = max(descent, -font.descender)
        }
        guard ascent + descent > 0 else { return }
        // Vertical padding stops short of the line's edges, so pills on
        // consecutive lines stay apart. The glyph box itself is never cut.
        let inset = min(1, max(0, (line.height - ascent - descent) / 2))
        let top = min(baseline - ascent, max(baseline - ascent - pill.padTop, line.minY + inset))
        let bottom = max(
          baseline + descent, min(baseline + descent + pill.padBottom, line.maxY - inset))
        var drawSymbol: ((CGContext) -> Void)?
        lineStr.enumerateAttribute(MacInlineRuns.symbolKey, in: subRange) { value, range, _ in
          guard let symbol = value as? MacInlineSymbol,
            let font = lineStr.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont,
            let pad = macPillSpan(lineFrag, range, truncates: truncates) else { return }
          let ink = lineStr.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor
          drawSymbol = { ctx in
            symbol.draw(font, x: line.minX + pad.minX, baseline: baseline, flipped: true, fallback: ink, in: ctx)
          }
        }
        rects.append(
          (
            CGRect(
              x: line.minX + span.minX, y: top, width: span.maxX - span.minX, height: bottom - top),
            pill, drawSymbol
          ))
      }
    }
    return true
  }
  return rects
}

@MainActor func drawMacParagraphPills(_ view: NSTextView, in rect: NSRect) {
  guard let ctx = NSGraphicsContext.current?.cgContext else { return }
  for (rect, pill, drawSymbol) in macParagraphPillRects(view, in: rect) {
    macPaintPill(pill, rect, in: ctx)
    drawSymbol?(ctx)
  }
}
