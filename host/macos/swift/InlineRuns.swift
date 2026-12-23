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

  init(id: UInt32, packed: UInt32, radius: CGFloat, padTop: CGFloat, padBottom: CGFloat) {
    self.id = id
    self.packed = packed
    self.color = packedNSColor(packed)
    self.radius = radius
    self.padTop = padTop
    self.padBottom = padBottom
  }

  override func isEqual(_ object: Any?) -> Bool {
    guard let other = object as? MacInlinePill else { return false }
    return id == other.id && packed == other.packed && radius == other.radius
      && padTop == other.padTop && padBottom == other.padBottom
  }

  override var hash: Int {
    var hasher = Hasher()
    hasher.combine(id)
    hasher.combine(packed)
    hasher.combine(radius)
    hasher.combine(padTop)
    hasher.combine(padBottom)
    return hasher.finalize()
  }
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
  if let delegate = makeMacInlinePadDelegate(width) {
    padAttrs[NSAttributedString.Key(kCTRunDelegateAttributeName as String)] = delegate
  }
  var joinAttrs = attrs
  joinAttrs.removeValue(forKey: .kern)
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

func macCleanInlineText(_ text: String) -> String {
  guard text.unicodeScalars.contains(where: { $0.value == 0xFFFC || $0.value == 0x2060 }) else {
    return text
  }
  return String(text.unicodeScalars.filter { $0.value != 0xFFFC && $0.value != 0x2060 })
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
    let padRight: Float
    let padBottom: Float
    let padLeft: Float
  }
  private struct Run: Hashable {
    var length = 0
    let font: NSFont
    let spacing: Float
    let decoration: UInt32
    let light, dark, target: UInt32?
    let pill: PillStyle?
  }

  private var runs: [Run] = []
  private(set) var joined: String?

  init() {}

  private static func pillStyle(_ snapshot: Snapshot, _ id: UInt32) -> PillStyle? {
    let paint: ExactScenePaint? = snapshot.row(id, .paint)
    let bgLight = paint?.background_light ?? 0
    let bgDark = paint?.background_dark ?? 0
    let hasBg = (bgLight & 0xFF) != 0 || (bgDark & 0xFF) != 0
    let insets = macFieldInsets(snapshot, id)
    let hasPad = insets.left > 0 || insets.right > 0 || insets.top > 0 || insets.bottom > 0
    guard hasBg || hasPad else { return nil }
    let radius =
      paint.map {
        max(0, max($0.top_left_x, max($0.top_right_x, max($0.bottom_right_x, $0.bottom_left_x))))
      } ?? 0
    return PillStyle(
      id: id, bgLight: bgLight, bgDark: bgDark, radius: radius,
      padTop: Float(max(0, insets.top)), padRight: Float(max(0, insets.right)),
      padBottom: Float(max(0, insets.bottom)), padLeft: Float(max(0, insets.left)))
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
    var stack: [(UInt32, UInt32?, Bool, PillStyle?)] = children.reversed().map {
      ($0, nil, false, nil)
    }
    while let (child, parentTarget, parentIsLink, parentPill) = stack.popLast() {
      guard let node = snapshot.node(child), node.kind == SceneKind.text.rawValue else { continue }
      let childIsLink = snapshot.role(child) == .link
      let isLink = childIsLink || parentIsLink
      let pressable = (node.flags & SceneFlag.pressable) != 0 || childIsLink
      let target = pressable ? child : parentTarget
      let pill = standalone ? nil : (Self.pillStyle(snapshot, child) ?? parentPill)
      let nested = standalone ? [] : snapshot.children(child)
      if !nested.isEmpty {
        for key in nested.reversed() { stack.append((key, target, isLink, pill)) }
        continue
      }
      let source = standalone ? text : snapshot.text(child)
      guard !source.isEmpty else { continue }
      let row: ExactSceneTextStyle? = snapshot.row(child, .textstyle)
      let style = row.map(snapshotTextStyleExtra)
      let ink: ExactSceneTextColour? = snapshot.row(child, .textcolour)
      let spacing = style?.spacing ?? 0
      let markdown = standalone ? direct : macMarkdownRuns(host, snapshot, child, source, &fonts)
      var spans = markdown.makeIterator()
      var remaining = 0
      var current = runs.count
      let mode = style?.whitespace ?? 0
      let preserve = macWhitespaceIsPre(mode)
      let keepLines = preserve || macWhitespaceIsPreLine(mode)
      // Keep a collapsed space with the run that supplied it, even when
      // the next non-space character belongs to another run.
      for scalar in source.unicodeScalars {
        if remaining == 0 {
          let span = spans.next()
          remaining = span?.length ?? Int.max
          current = runs.count
          let font = span?.font ?? fonts.textFont(host, snapshot, child, row, style)
          runs.append(
            Run(
              font: font, spacing: spacing, decoration: span?.decoration ?? style?.decoration ?? 0,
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
          runs[current].length += 1
          atStart = true
          continue
        }
        if !preserve && (byte == 32 || byte == 9 || byte == 10 || byte == 12 || byte == 13) {
          if !atStart && separator == nil { separator = current }
          continue
        }
        if let prior = separator {
          content.append(" ")
          runs[prior].length += 1
          separator = nil
        }
        content.unicodeScalars.append(scalar)
        runs[current].length += scalar.utf16.count
        atStart = false
      }
    }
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
    for (index, run) in active.enumerated() {
      let attrs = Self.attributes(for: run, style: style, fallback: fallback, dark: dark)
      let prevPillId = index > 0 ? active[index - 1].pill?.id : nil
      let nextPillId = index + 1 < active.count ? active[index + 1].pill?.id : nil
      if let pill = run.pill, pill.padLeft > 0, prevPillId != pill.id {
        result.append(macInlineSpacer(CGFloat(pill.padLeft), leading: true, attrs: attrs))
      }
      let slice = ns.substring(with: NSRange(location: start, length: run.length))
      result.append(NSAttributedString(string: slice, attributes: attrs))
      if let pill = run.pill, pill.padRight > 0, nextPillId != pill.id {
        result.append(macInlineSpacer(CGFloat(pill.padRight), leading: false, attrs: attrs))
      }
      start += run.length
    }
    return result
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
    if let pill = run.pill {
      let bg = dark ? pill.bgDark : pill.bgLight
      if (bg & 0xFF) != 0 {
        if pill.radius > 0 || pill.padTop > 0 || pill.padBottom > 0
          || pill.padLeft > 0 || pill.padRight > 0
        {
          attrs[Self.pillKey] = MacInlinePill(
            id: pill.id, packed: bg, radius: CGFloat(pill.radius),
            padTop: CGFloat(pill.padTop), padBottom: CGFloat(pill.padBottom))
        } else {
          attrs[.backgroundColor] = packedNSColor(bg)
        }
      }
    }
    return attrs
  }

  func drawPills(_ line: CTLine, origin: CGPoint, baseline: CGFloat, in ctx: CGContext) {
    guard hasPills else { return }
    drawMacInlinePills(line, origin: origin, baseline: baseline, in: ctx)
  }

  var hasLinks: Bool { runs.contains { $0.target != nil } }
  var hasPills: Bool {
    runs.contains {
      guard let p = $0.pill, (p.bgLight & 0xFF) != 0 || (p.bgDark & 0xFF) != 0 else {
        return false
      }
      return p.radius > 0 || p.padTop > 0 || p.padBottom > 0 || p.padLeft > 0 || p.padRight > 0
    }
  }
  var hasSpacers: Bool {
    runs.contains { ($0.pill?.padLeft ?? 0) > 0 || ($0.pill?.padRight ?? 0) > 0 }
  }
  static let linkKey = NSAttributedString.Key("MacInlineLink")
  static let pillKey = NSAttributedString.Key("MacInlinePill")
}

func drawMacInlinePills(_ line: CTLine, origin: CGPoint, baseline: CGFloat, in ctx: CGContext) {
  let runs = CTLineGetGlyphRuns(line) as! [CTRun]
  var active: MacInlinePill?
  var minX: CGFloat = 0
  var maxX: CGFloat = 0
  var maxAscent: CGFloat = 0
  var maxDescent: CGFloat = 0
  func flush() {
    guard let pill = active, maxX > minX, maxAscent + maxDescent > 0 else { return }
    let rect = CGRect(
      x: origin.x + minX,
      y: baseline - maxDescent - pill.padBottom,
      width: maxX - minX,
      height: maxAscent + maxDescent + pill.padTop + pill.padBottom)
    let r = min(pill.radius, min(rect.width, rect.height) / 2)
    ctx.saveGState()
    ctx.setFillColor(pill.color.cgColor)
    if r > 0 {
      ctx.addPath(CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil))
      ctx.fillPath()
    } else {
      ctx.fill(rect)
    }
    ctx.restoreGState()
  }
  for run in runs where CTRunGetGlyphCount(run) > 0 {
    let attrs = CTRunGetAttributes(run) as NSDictionary
    guard let pill = attrs[MacInlineRuns.pillKey] as? MacInlinePill else {
      flush()
      active = nil
      continue
    }
    var start = CGPoint.zero
    CTRunGetPositions(run, CFRange(location: 0, length: 1), &start)
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    let width = CGFloat(CTRunGetTypographicBounds(run, CFRange(), &ascent, &descent, nil))
    let runMinX = start.x
    let runMaxX = start.x + width
    if active == pill {
      minX = min(minX, runMinX)
      maxX = max(maxX, runMaxX)
      maxAscent = max(maxAscent, ascent)
      maxDescent = max(maxDescent, descent)
    } else {
      flush()
      active = pill
      minX = runMinX
      maxX = runMaxX
      maxAscent = ascent
      maxDescent = descent
    }
  }
  flush()
}

@MainActor func drawMacParagraphPills(_ view: NSTextView, in rect: NSRect) {
  guard let layoutManager = view.textLayoutManager, let storage = view.textStorage,
    storage.length > 0
  else { return }
  let origin = view.textContainerOrigin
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
      let lineTop = fragFrame.minY + lineFrag.typographicBounds.minY
      let lineHeight = lineFrag.typographicBounds.height
      lineStr.enumerateAttribute(MacInlineRuns.pillKey, in: lineRange, options: []) {
        value, subRange, _ in
        guard let pill = value as? MacInlinePill else { return }
        if lineStr.attribute(.backgroundColor, at: subRange.location, effectiveRange: nil) != nil {
          return
        }
        let startX = lineFrag.locationForCharacter(at: subRange.location).x
        let endIdx = subRange.location + subRange.length
        let endX =
          endIdx < lineRange.location + lineRange.length
          ? lineFrag.locationForCharacter(at: endIdx).x
          : lineFrag.typographicBounds.maxX
        let x0 = min(startX, endX)
        let x1 = max(startX, endX)
        guard x1 > x0 else { return }
        let pillRect = NSRect(
          x: fragFrame.minX + x0,
          y: lineTop - pill.padTop,
          width: x1 - x0,
          height: lineHeight + pill.padTop + pill.padBottom)
        let r = min(pill.radius, min(pillRect.width, pillRect.height) / 2)
        pill.color.setFill()
        if r > 0 {
          NSBezierPath(roundedRect: pillRect, xRadius: r, yRadius: r).fill()
        } else {
          pillRect.fill()
        }
      }
    }
    return true
  }
}
