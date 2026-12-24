import AppKit
import CoreText
import Foundation
import QuartzCore

enum SceneKernelTextBoxTrim: UInt32 { case none, trimstart, trimend, trimboth }
enum SceneKernelTextBoxEdge: UInt32 {
  case auto, text, cap, ex, textalphabetic, capalphabetic, exalphabetic
}
enum SceneRole: UInt32 {
  case none = 0
  case text = 1
  case link = 2
  case button = 3
}
enum SceneKind: UInt32 {
  case box = 0
  case text = 1
  case pressable = 2
  case button = 3
}
enum SceneFlag {
  static let pressable: UInt32 = 1 << 0
  static let disabled: UInt32 = 1 << 1
}
enum SceneTable { case paint, textstyle, textcolour, text, inlineadornment }

struct ExactSceneInlineAdornment {
  var symbol_light, symbol_dark, edge_light, edge_dark: UInt32
}

func macInlineAdornment(_ snapshot: Snapshot, _ id: UInt32) -> (symbol: String, symbolLight: UInt32, symbolDark: UInt32, edgeLight: UInt32, edgeDark: UInt32)? {
  guard let row = snapshot.adornments[id] else { return nil }
  return ("symbol:test", row.symbol_light, row.symbol_dark, row.edge_light, row.edge_dark)
}

func macTemplateIcon(_ name: String, _ points: CGFloat, tint: NSColor? = nil) -> NSImage? {
  guard name == "test" else { return nil }
  return NSImage(size: NSSize(width: points, height: points), flipped: false) { r in
    (tint ?? .black).setFill()
    r.fill()
    return true
  }
}

struct ExactSceneMetrics {
  var width: Float = 0
  var height: Float = 0
  var baseline: Float = 0
}
struct ExactSceneTextStyle {
  var trim: UInt32 = 0
  var edge: UInt32 = 0
  var weight: UInt32 = 400
  var size: Float = 14
  var spacing: Float = 0
  var alignment: UInt32 = 0
  var family: UInt32 = 0
  var slant: UInt32 = 0
  var numeric: UInt32 = 0
  var decoration: UInt32 = 0
  var whitespace: UInt32 = 0
  var line_height_set: UInt32 = 0
  var line_height: Float = 0
  var clamp: UInt32 = 0
  var overflow: UInt32 = 0
}
struct ExactSceneMeasureRun {
  var style = ExactSceneTextStyle()
  var text_offset: UInt32 = 0
  var text_count: UInt32 = 0
}
struct ExactSceneMeasureStrut {
  var size: Float = 14
  var line_height_set: UInt32 = 0
  var line_height: Float = 0
}
struct ExactSceneMeasureParagraph {
  var trim: UInt32 = 0
  var edge: UInt32 = 0
  var strut = ExactSceneMeasureStrut()
  var whitespace: UInt32 = 0
  var clamp: UInt32 = 0
}
struct ExactScenePaint {
  var background_light: UInt32 = 0
  var background_dark: UInt32 = 0
  var top: Float = 0
  var right: Float = 0
  var bottom: Float = 0
  var left: Float = 0
  var top_light: UInt32 = 0
  var right_light: UInt32 = 0
  var bottom_light: UInt32 = 0
  var left_light: UInt32 = 0
  var top_dark: UInt32 = 0
  var right_dark: UInt32 = 0
  var bottom_dark: UInt32 = 0
  var left_dark: UInt32 = 0
  var top_left_x: Float = 0
  var top_left_y: Float = 0
  var top_right_x: Float = 0
  var top_right_y: Float = 0
  var bottom_right_x: Float = 0
  var bottom_right_y: Float = 0
  var bottom_left_x: Float = 0
  var bottom_left_y: Float = 0
}
struct ExactSceneClipRect {
  var x: Float = 0
  var y: Float = 0
  var width: Float = 0
  var height: Float = 0
}
struct ExactSceneTextColour {
  var light: UInt32 = 0
  var dark: UInt32 = 0
}
struct ExactSceneText { var selectable: UInt32 = 0 }
struct ExactSceneNode {
  var node: UInt32 = 0
  var kind: UInt32 = 1
  var flags: UInt32 = 0
}

struct MacBackground {
  var active = false
  mutating func detach() {}
  mutating func reset() {}
  func painted(_ layer: CALayer) {}
}
struct MacHeaderFace: Equatable {
  var pinned = false
  func ground(_ dark: Bool) -> CGColor? { nil }
}
struct MacGroupedLines {
  var shape: CAShapeLayer? = nil
  mutating func clear() {}
  func paint(_ layer: CALayer, _ fill: CALayer?, _ dark: Bool) {}
}
struct MacPointerTarget {
  var listens = false
  var hits = false
}
enum NativeGradient {
  struct Active { func paint(_ layer: CALayer, dark: Bool) {} }
  static func current(_ view: NSView) -> Active? { nil }
  static func clear(_ view: NSView) {}
}
struct ParagraphLinks: Equatable {
  init(_ snapshot: Snapshot, _ id: UInt32, matching: String) {}
  func applying(_ key: NSAttributedString.Key, to s: NSAttributedString) -> NSAttributedString { s }
}
final class MacDocumentSelection {
  @MainActor func bind(_ host: SessionView, _ id: UInt32, _ view: SceneTextView, _ text: NSTextView)
  {}
}
protocol MacAccessibilityLeaf: AnyObject { var axHidden: Bool { get set } }
typealias MacChoiceBox = SceneBoxView
typealias MacTextBase = SceneBitmapView
extension SceneTextView { var acceptsWheel: Bool { false } }

let macHasTabRanks = false
let macosHasTypography = true
let macosHasScroll = false
let macosHasHrefs = false
let macosHasInlineControls = true

func macTabRank(_ snapshot: Snapshot, _ id: UInt32) -> Int? { nil }
func macRetainsFocus(_ snapshot: Snapshot, _ id: UInt32) -> Bool { false }
func forwardBoxWheelToScrollOwner(_ view: NSView, _ event: NSEvent) -> Bool { false }
func removeAppMaterialFromBox(_ view: SceneBoxView) {}
func macGlassContent(_ view: NSView) -> NSView? { nil }
func macBackdropRadius(_ box: SceneBoxView) -> CGFloat? { nil }
func appContextClick(_ box: SceneBoxView) -> Bool { false }
func isLocalDropHit(_ box: SceneBoxView) -> Bool { false }
func paintMacChoice(_ view: SceneControlView, _ layer: CALayer, _ pressed: Bool) {}
func macReturnPresses(_ view: SceneControlView) -> Bool { false }
func bindDragLink(_ view: SceneControlView, _ a: Any?, _ b: Any?) {}
func resolveMacCustomFont(
  _ host: SessionView?, _ family: UInt32, _ size: CGFloat, _ weight: UInt32, _ slant: UInt32,
  _ numeric: UInt32
) -> NSFont? { nil }
func macWhitespaceIsNowrap(_ w: UInt32) -> Bool { w == 1 }
func macWhitespaceWraps(_ w: UInt32) -> Bool { w != 1 }
func macWhitespaceIsPre(_ w: UInt32) -> Bool { w == 2 }
func macWhitespaceIsPreLine(_ w: UInt32) -> Bool { w == 3 }
func macTextDecoration(_ d: UInt32) -> [NSAttributedString.Key: Any] { [:] }
func snapshotTextStyleExtra(_ s: ExactSceneTextStyle) -> ExactSceneTextStyle { s }
func macMarkdownRuns(
  _ host: SessionView, _ snapshot: Snapshot, _ id: UInt32, _ text: String,
  _ fonts: inout MacUpdateFonts
) -> [MacMarkdownSpan] { snapshot.markdownSpans[id] ?? [] }
@MainActor func deferMacScrollText(_ view: NSView) -> Bool { false }
@MainActor func appRowImage(
  _ view: NSView, _ label: MacLabel, _ ink: CGColor, _ scale: CGFloat, _ space: CGColorSpace,
  _ draw: () -> CGImage?, centered: Bool = false
) -> CGImage? { draw() }

struct MacUpdateFonts {
  func textFont(
    _ host: SessionView, _ snapshot: Snapshot, _ id: UInt32, _ row: ExactSceneTextStyle?,
    _ extra: ExactSceneTextStyle?
  ) -> NSFont {
    let size = CGFloat(row?.size ?? 14)
    if row?.family == 1 { return .monospacedSystemFont(ofSize: size, weight: .regular) }
    return (row?.weight ?? 400) >= 600
      ? NSFont.systemFont(ofSize: size, weight: .semibold) : NSFont.systemFont(ofSize: size)
  }
}

final class Snapshot {
  var nodes: [UInt32: ExactSceneNode] = [:]
  var childrenMap: [UInt32: [UInt32]] = [:]
  var texts: [UInt32: String] = [:]
  var roles: [UInt32: SceneRole] = [:]
  var paints: [UInt32: ExactScenePaint] = [:]
  var adornments: [UInt32: ExactSceneInlineAdornment] = [:]
  func sideText(_ id: UInt32, _ table: SceneTable) -> String { adornments[id] == nil ? "" : "symbol:test" }
  var textStyles: [UInt32: ExactSceneTextStyle] = [:]
  var textColours: [UInt32: ExactSceneTextColour] = [:]
  var insetsMap: [UInt32: NSEdgeInsets] = [:]
  var textRows: [UInt32: ExactSceneText] = [:]
  var markdownSpans: [UInt32: [MacMarkdownSpan]] = [:]
  func node(_ id: UInt32) -> ExactSceneNode? { nodes[id] }
  func children(_ id: UInt32) -> [UInt32] { childrenMap[id] ?? [] }
  func text(_ id: UInt32) -> String { texts[id] ?? "" }
  func role(_ id: UInt32) -> SceneRole { roles[id] ?? .none }
  func row<T>(_ id: UInt32, _ table: SceneTable) -> T? {
    switch table {
    case .paint: return paints[id] as? T
    case .inlineadornment: return adornments[id] as? T
    case .textstyle: return textStyles[id] as? T
    case .textcolour: return textColours[id] as? T
    case .text: return textRows[id] as? T
    }
  }
}

func macFieldInsets(_ snapshot: Snapshot, _ id: UInt32) -> NSEdgeInsets {
  snapshot.insetsMap[id] ?? NSEdgeInsets()
}

final class SessionView: NSView {
  var snapshot: Snapshot? = Snapshot()
  var views: [UInt32: NSView] = [:]
  var pressedIds: [UInt32] = []
  override var isFlipped: Bool { true }
  func flushPendingFocusOut() {}
  func performAccessiblePress(_ id: UInt32) -> Bool {
    pressedIds.append(id)
    return true
  }
}

extension NSView {
  func acceptsPointerPress(at pt: NSPoint) -> Bool {
    guard let hit = window?.contentView?.hitTest(pt) else { return false }
    return hit === self && bounds.isEmpty
  }
}

private func rgbaPixel(in image: CGImage, x: Int, y: Int) -> (
  r: UInt8, g: UInt8, b: UInt8, a: UInt8
) {
  precondition(x >= 0 && x < image.width && y >= 0 && y < image.height)
  var pixel = [UInt8](repeating: 0, count: 4)
  let space = CGColorSpaceCreateDeviceRGB()
  let ctx = CGContext(
    data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  ctx.draw(
    image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
  return (pixel[0], pixel[1], pixel[2], pixel[3])
}

private func renderView(_ view: NSView) -> CGImage {
  let w = Int(ceil(view.bounds.width))
  let h = Int(ceil(view.bounds.height))
  let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: w * 4,
    bitsPerPixel: 32)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  view.displayIgnoringOpacity(view.bounds, in: NSGraphicsContext.current!)
  NSGraphicsContext.restoreGraphicsState()
  return rep.cgImage!
}

// Prose at 14/22 around one 13-point monospace pill with 4-point padding at each side.
@MainActor private func checkCodePills(_ host: SessionView) {
  let snap = Snapshot()
  snap.nodes[1] = ExactSceneNode(node: 1)
  snap.childrenMap[1] = [2, 3, 4]
  for id in 2...4 as ClosedRange<UInt32> { snap.nodes[id] = ExactSceneNode(node: id) }
  snap.textStyles[3] = ExactSceneTextStyle(size: 13, family: 1)
  snap.textRows[1] = ExactSceneText(selectable: 1)
  var paint = ExactScenePaint()
  paint.background_light = 0xFF00_00FF
  paint.background_dark = 0xFF00_00FF
  paint.top_left_x = 4
  snap.paints[3] = paint
  let mono = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
  let prose = NSFont.systemFont(ofSize: 14)
  func width(_ text: String, _ font: NSFont) -> CGFloat {
    (text as NSString).size(withAttributes: [.font: font]).width
  }
  var fonts = MacUpdateFonts()
  func rects(
    _ before: String, _ code: String, _ after: String, width: CGFloat, vertical: CGFloat = 0,
    alignment: NSTextAlignment = .left, clamp: Int = 0
  ) -> [CGRect] {
    (snap.texts[2], snap.texts[3], snap.texts[4]) = (before, code, after)
    snap.insetsMap[3] = NSEdgeInsets(top: vertical, left: 4, bottom: vertical, right: 4)
    let view = SceneTextView(frame: NSRect(x: 0, y: 0, width: width, height: 120))
    host.addSubview(view)
    defer { view.removeFromSuperview() }
    view.configure(
      text: "", font: prose, lightInk: 0x0000_00FF, darkInk: 0x0000_00FF, hasInk: true,
      alignment: alignment, decoration: 0, spacing: 0, lineHeight: 22, clamp: clamp,
      ellipsis: clamp > 0, whitespace: 0, runs: MacInlineRuns(host, snap, 1, "", &fonts))
    MacParagraph.configure(host, view, snap, 1, true, false)
    let reader = MacParagraph.reader(view)!
    return macParagraphPillRects(reader, in: reader.bounds).map(\.rect)
  }
  func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) <= 0.5 }

  let single = rects("a (", "foo", ") b", width: 300)
  precondition(single.count == 1)
  precondition(
    near(single[0].minX, width("a (", prose))
      && near(single[0].width, width("foo", mono) + 8),
    "pill overlaps a parenthesis or has uneven padding: \(single)")
  precondition(
    near(single[0].height, mono.ascender - mono.descender),
    "pill fills the line instead of the font's box: \(single)")

  for vertical in [0, 4] as [CGFloat] {
    let wrapped = rects("see ", "alpha beta gamma delta", " end", width: 100, vertical: vertical)
    precondition(wrapped.count == 3, "\(wrapped)")
    for (upper, lower) in zip(wrapped, wrapped.dropFirst()) {
      precondition(
        upper.maxY + (vertical == 0 ? 2 : 1) <= lower.minY, "pills touch: \(wrapped)")
    }
    precondition(
      near(wrapped[0].maxX, width("see ", prose) + 4 + width("alpha", mono))
        && near(wrapped[1].maxX, width("beta gamma", mono))
        && near(wrapped[2].maxX, width("delta", mono) + 4),
      "pill covers the space at a wrap: \(wrapped)")
  }

  let centered = rects(
    "see ", "alpha beta gamma delta", " end", width: 100, alignment: .center)
  let firstLine = width("see ", prose) + 4 + width("alpha", mono)
  precondition(
    centered.count == 3
      && near(centered[0].minX, (100 - firstLine) / 2 + width("see ", prose)),
    "pill ignores the line's alignment: \(centered)")

  let clamped = rects("see ", "alpha beta gamma delta", " end", width: 100, clamp: 1)
  precondition(
    clamped.count == 1 && abs(clamped[0].minX - width("see ", prose)) <= 1.5
      && clamped[0].maxX > 80 && clamped[0].maxX < 96,
    "clamped pill must stay between the prose and the ellipsis: \(clamped)")

  // Non-selectable CoreText pills clamp vertical padding to their line box.
  (snap.texts[2], snap.texts[3], snap.texts[4]) = ("see ", "alpha beta gamma delta", " end")
  snap.insetsMap[3] = NSEdgeInsets(top: 8, left: 4, bottom: 8, right: 4)
  let plainView = SceneTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 80))
  plainView.appearance = NSAppearance(named: .aqua)
  host.addSubview(plainView)
  defer { plainView.removeFromSuperview() }
  plainView.configure(
    text: "", font: prose, lightInk: 0x0000_00FF, darkInk: 0x0000_00FF, hasInk: true,
    alignment: .left, decoration: 0, spacing: 0, lineHeight: 22, clamp: 0,
    ellipsis: false, whitespace: 0, runs: MacInlineRuns(host, snap, 1, "", &fonts))
  plainView.updateLayer(allowDefer: false)
  let img = plainView.layer!.contents as! CGImage
  let pxScale = max(1, img.width / 100)
  func rowHasRed(_ y: Int) -> Bool {
    (0..<img.width).contains {
      let p = rgbaPixel(in: img, x: $0, y: y)
      return p.r > 200 && p.g < 50 && p.b < 50 && p.a > 200
    }
  }
  precondition(
    rowHasRed(11 * pxScale) && rowHasRed(33 * pxScale),
    "non-selectable wrapped pills must paint on both lines")
  precondition(
    !rowHasRed(22 * pxScale),
    "non-selectable pill vertical padding overflowed its line box into the next line")
}

@MainActor private func checkInlineToolTips(_ host: SessionView) {
  let snap = Snapshot()
  snap.nodes[1] = ExactSceneNode(node: 1)
  snap.childrenMap[1] = [2, 3]
  snap.nodes[2] = ExactSceneNode(node: 2)
  snap.texts[2] = "See "
  snap.nodes[3] = ExactSceneNode(node: 3, flags: SceneFlag.pressable)
  snap.roles[3] = .link
  snap.texts[3] = "docs"
  var fonts = MacUpdateFonts()
  let view = SceneTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
  host.addSubview(view)
  func configure(
    alignment: NSTextAlignment = .left, clamp: Int = 0, ellipsis: Bool = false
  ) {
    view.configure(
      text: "", font: .systemFont(ofSize: 14), lightInk: 0x0000_00FF, darkInk: 0x0000_00FF,
      hasInk: true, alignment: alignment, decoration: 0, spacing: 0, lineHeight: nil,
      clamp: clamp, ellipsis: ellipsis, whitespace: 0,
      runs: MacInlineRuns(host, snap, 1, "", &fonts))
    host.layoutSubtreeIfNeeded()
  }
  func tip(_ point: NSPoint) -> String? {
    (view.inlineHits.toolTips as? MacInlineToolTips)?.text(at: point)
  }
  func middle() -> NSPoint {
    let rect = view.inlineHits.layout(view).first { $0.1 == 3 }!.0
    return NSPoint(x: rect.midX, y: rect.midY)
  }
  configure()
  let untitled = view.trackingAreas.count
  let link = SceneLinkTextView(nodeId: 3, frame: .zero)
  link.toolTip = "Open the docs"
  view.addSubview(link)
  host.layoutSubtreeIfNeeded()
  precondition(tip(middle()) == "Open the docs", "inline link has no tooltip")
  precondition(tip(NSPoint(x: 2, y: middle().y)) == nil, "tooltip covers the prose")
  precondition(view.trackingAreas.count == untitled + 1, "AppKit has no tooltip area")

  // Text, title and appearance changes replace the area instead of adding another.
  let before = middle()
  snap.texts[2] = "Before you start, see "
  configure()
  precondition(middle().x > before.x + 40)
  precondition(tip(middle()) == "Open the docs" && tip(before) == nil, "tooltip did not move")
  link.toolTip = "Read the guide"
  host.layoutSubtreeIfNeeded()
  precondition(tip(middle()) == "Read the guide", "tooltip kept its old title")
  view.appearance = NSAppearance(named: .darkAqua)
  host.layoutSubtreeIfNeeded()
  precondition(tip(middle()) == "Read the guide", "appearance change dropped the tooltip")
  precondition(view.trackingAreas.count == untitled + 1, "stale tooltip area")

  // Truncated right-aligned paragraphs align the tooltip to the truncated line and skip the ellipsis.
  snap.nodes[4] = ExactSceneNode(node: 4)
  snap.childrenMap[1] = [2, 3, 4]
  (snap.texts[2], snap.texts[3], snap.texts[4]) = ("See ", "docs", " and more words that overflow")
  view.frame = NSRect(x: 0, y: 0, width: 120, height: 24)
  configure(alignment: .right, clamp: 1, ellipsis: true)
  let truncRect = view.inlineHits.layout(view).first { $0.1 == 3 }!.0
  precondition(
    truncRect.minX < 45 && truncRect.maxX < 80,
    "right-aligned truncated link kept untruncated x: \(truncRect)")
  precondition(
    tip(NSPoint(x: truncRect.midX, y: truncRect.midY)) == "Read the guide"
      && tip(NSPoint(x: 115, y: truncRect.midY)) == nil,
    "tooltip must match truncated right-aligned link and skip ellipsis")

  // A link partially or fully hidden by the ellipsis never registers a tooltip over the ellipsis.
  view.frame = NSRect(x: 0, y: 0, width: 55, height: 24)
  configure(alignment: .right, clamp: 1, ellipsis: true)
  let partialRect = view.inlineHits.layout(view).first { $0.1 == 3 }!.0
  precondition(
    partialRect.maxX < 48
      && tip(NSPoint(x: partialRect.midX, y: partialRect.midY)) == "Read the guide"
      && tip(NSPoint(x: 52, y: partialRect.midY)) == nil,
    "partially truncated link registered tooltip over ellipsis: \(partialRect)")
  view.frame = NSRect(x: 0, y: 0, width: 32, height: 24)
  configure(alignment: .right, clamp: 1, ellipsis: true)
  precondition(
    view.inlineHits.layout(view).first { $0.1 == 3 } == nil && tip(NSPoint(x: 28, y: 10)) == nil,
    "fully truncated link must not register a tooltip over the ellipsis")

  link.removeFromSuperview()
  view.resetForRecycle()
  precondition(
    view.inlineHits.toolTips == nil && view.trackingAreas.count == untitled,
    "recycled paragraph kept a tooltip area")
  view.removeFromSuperview()
}

private func measureRuns(_ runs: [(String, Float)]) -> ExactSceneMetrics {
  var bytes: [UInt8] = []
  var cRuns: [ExactSceneMeasureRun] = []
  for (s, spacing) in runs {
    let off = UInt32(bytes.count)
    bytes.append(contentsOf: s.utf8)
    var st = ExactSceneTextStyle()
    st.size = 14
    st.spacing = spacing
    cRuns.append(
      ExactSceneMeasureRun(style: st, text_offset: off, text_count: UInt32(s.utf8.count)))
  }
  var out = ExactSceneMetrics()
  var para = ExactSceneMeasureParagraph()
  bytes.withUnsafeBufferPointer { bp in
    cRuns.withUnsafeBufferPointer { rp in
      measureStyledTextMac(
        rp.baseAddress, cRuns.count, &para, bp.baseAddress, bytes.count, 400, &out)
    }
  }
  return out
}

MainActor.assumeIsolated {
  _ = NSApplication.shared
  let win = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 320, height: 200), styleMask: [.borderless],
    backing: .buffered, defer: false)
  let host = SessionView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
  win.contentView = host
  let snap = Snapshot()
  host.snapshot = snap

  // Paragraph 1: plain text + non-link pressable rounded pill + flat light/dark bg + link
  snap.nodes[1] = ExactSceneNode(node: 1, kind: SceneKind.text.rawValue, flags: 0)
  snap.childrenMap[1] = [2, 3, 4, 5]
  snap.nodes[2] = ExactSceneNode(node: 2, kind: SceneKind.text.rawValue, flags: 0)
  snap.texts[2] = "See "

  // Node 3: non-link pressable rounded pill with horizontal padding (4px left/right, radius 6)
  snap.nodes[3] = ExactSceneNode(node: 3, kind: SceneKind.text.rawValue, flags: SceneFlag.pressable)
  snap.roles[3] = .button
  snap.texts[3] = "badge"
  var pillPaint = ExactScenePaint()
  pillPaint.background_light = 0xFF00_00FF  // opaque red in light
  pillPaint.background_dark = 0x00FF_00FF  // opaque green in dark
  pillPaint.top_left_x = 6
  pillPaint.top_right_x = 6
  pillPaint.bottom_right_x = 6
  pillPaint.bottom_left_x = 6
  snap.paints[3] = pillPaint
  snap.insetsMap[3] = NSEdgeInsets(top: 1, left: 6, bottom: 1, right: 6)

  // Node 4: flat semi-transparent background (radius 0) light & dark
  snap.nodes[4] = ExactSceneNode(node: 4, kind: SceneKind.text.rawValue, flags: 0)
  snap.texts[4] = " flat "
  var flatPaint = ExactScenePaint()
  flatPaint.background_light = 0x0000_FF80  // 50% blue in light
  flatPaint.background_dark = 0xFFFF_0080  // 50% yellow in dark
  snap.paints[4] = flatPaint

  // Node 5: role == .link
  snap.nodes[5] = ExactSceneNode(node: 5, kind: SceneKind.text.rawValue, flags: SceneFlag.pressable)
  snap.roles[5] = .link
  snap.texts[5] = "docs"

  var fonts = MacUpdateFonts()
  let runs = MacInlineRuns(host, snap, 1, "", &fonts)
  precondition(runs.joined == "See badge flat docs", "joined mismatch: \(runs.joined ?? "nil")")
  precondition(runs.hasLinks && runs.hasPills && runs.hasSpacers)

  // 1. Verify attributed runs (light vs dark, pill vs flat bg, non-link vs link ink)
  let style = NSMutableParagraphStyle()
  let fallback = NSColor.labelColor
  let lightAttr = runs.attributed(style, fallback, false)!
  let darkAttr = runs.attributed(style, fallback, true)!
  let lightStr = lightAttr.string as NSString
  let badgeLoc = lightStr.range(of: "badge").location
  precondition(badgeLoc != NSNotFound)
  // Spacer characters wrap badge and carry pillKey & linkKey
  precondition(lightStr.character(at: badgeLoc - 1) == 0x2060)
  precondition(lightStr.character(at: badgeLoc - 2) == 0xFFFC)
  precondition(
    lightAttr.attribute(MacInlineRuns.linkKey, at: badgeLoc - 2, effectiveRange: nil) as? UInt32
      == 3)
  let lightPill =
    lightAttr.attribute(MacInlineRuns.pillKey, at: badgeLoc, effectiveRange: nil) as? MacInlinePill
  let darkPill =
    darkAttr.attribute(MacInlineRuns.pillKey, at: badgeLoc, effectiveRange: nil) as? MacInlinePill
  precondition(lightPill?.packed == 0xFF00_00FF && darkPill?.packed == 0x00FF_00FF)
  precondition(
    lightAttr.attribute(.backgroundColor, at: badgeLoc, effectiveRange: nil) == nil,
    "rounded pill must not also set .backgroundColor")
  // Non-link pressable badge must NOT be forced to link blue
  precondition(
    (lightAttr.attribute(.foregroundColor, at: badgeLoc, effectiveRange: nil) as? NSColor)
      == fallback)
  // Link run gets default link blue
  let docsLoc = lightStr.range(of: "docs").location
  let docsInk =
    (lightAttr.attribute(.foregroundColor, at: docsLoc, effectiveRange: nil) as? NSColor)?
    .usingColorSpace(.deviceRGB)
  precondition(docsInk != nil && docsInk!.blueComponent > 0.7 && docsInk!.redComponent < 0.1)
  // Flat run sets .backgroundColor and pillKey in both light and dark
  let flatLoc = lightStr.range(of: " flat ").location
  precondition(lightAttr.attribute(.backgroundColor, at: flatLoc, effectiveRange: nil) != nil)
  let darkFlatBg =
    (darkAttr.attribute(.backgroundColor, at: flatLoc, effectiveRange: nil) as? NSColor)?
    .usingColorSpace(.deviceRGB)
  precondition(
    darkFlatBg != nil && darkFlatBg!.redComponent > 0.9 && darkFlatBg!.greenComponent > 0.9
      && darkFlatBg!.blueComponent < 0.1)

  // 2. Verify measureStyledTextMac horizontal padding widens layout by pad_left + pad_right
  let unpadded = measureRuns([("See ", 0), ("badge", 0), (" flat docs", 0)])
  let padded = measureRuns([
    ("See ", 0), ("\u{FFFC}\u{2060}", 6), ("badge", 0), ("\u{2060}\u{FFFC}", 6), (" flat docs", 0),
  ])
  precondition(
    abs((padded.width - unpadded.width) - 12.0) < 1.5,
    "expected +12pt width, got \(padded.width - unpadded.width)")

  // 3. Render SceneTextView in light & dark modes and verify pixels + hit-testing + press dispatch
  let tv = SceneTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 40))
  tv.appearance = NSAppearance(named: .aqua)
  host.addSubview(tv)
  let badgeCtrl = SceneLinkTextView(nodeId: 3, frame: .zero)
  badgeCtrl.onPress = { _ in _ = host.performAccessiblePress(3) }
  tv.addSubview(badgeCtrl)
  tv.configure(
    text: "", font: NSFont.systemFont(ofSize: 14), lightInk: 0x0000_00FF, darkInk: 0xFFFF_FFFF,
    hasInk: true, alignment: .left, decoration: 0, spacing: 0, lineHeight: nil, clamp: 0,
    ellipsis: false, whitespace: 0, paint: nil, runs: runs)
  tv.updateLayer(allowDefer: false)
  let lightImg = tv.layer?.contents as! CGImage
  let frags = tv.inlineHits.layout(tv)
  let badgeFrag = frags.first { $0.1 == 3 }!.0
  precondition(badgeFrag.width > 30 && badgeFrag.height > 12)
  // Hit-testing on badge (including left padding edge!) hits badgeCtrl; plain text returns nil
  precondition(tv.hitTest(NSPoint(x: 4, y: badgeFrag.midY)) == nil)
  let hitView = tv.hitTest(NSPoint(x: badgeFrag.minX + 2, y: badgeFrag.midY))
  precondition(hitView === badgeCtrl, "expected badgeCtrl hit over pill padding")
  // Mouse down + up dispatches press on badge node 3
  let ptInWin = tv.convert(NSPoint(x: badgeFrag.midX, y: badgeFrag.midY), to: nil)
  let down = NSEvent.mouseEvent(
    with: .leftMouseDown, location: ptInWin, modifierFlags: [], timestamp: 0,
    windowNumber: win.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
  let up = NSEvent.mouseEvent(
    with: .leftMouseUp, location: ptInWin, modifierFlags: [], timestamp: 0.05,
    windowNumber: win.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0)!
  badgeCtrl.mouseDown(with: down)
  badgeCtrl.mouseUp(with: up)
  precondition(host.pressedIds == [3], "expected press dispatch for node 3, got \(host.pressedIds)")

  // Verify light pixel inside pill left padding is opaque red (255, 0, 0, 255)
  let scale = Int(lightImg.width / Int(tv.bounds.width))
  let pillPxLight = rgbaPixel(
    in: lightImg, x: Int(badgeFrag.minX + 3) * scale, y: Int(badgeFrag.midY) * scale)
  precondition(
    pillPxLight.r > 240 && pillPxLight.g < 15 && pillPxLight.b < 15 && pillPxLight.a > 240,
    "light pill pixel: \(pillPxLight)")
  // Verify outer corner pixel of rounded pill is transparent (rounded corner, not square)
  let cornerPx = rgbaPixel(
    in: lightImg, x: Int(badgeFrag.minX) * scale, y: Int(badgeFrag.minY) * scale)
  precondition(cornerPx.a < 180, "expected rounded corner transparency, got \(cornerPx)")
  // Verify flat semi-transparent run is NOT double-blended (alpha ~ 128, not ~ 192)
  let flatPx = rgbaPixel(
    in: lightImg, x: Int(badgeFrag.maxX + 2) * scale, y: Int(badgeFrag.midY) * scale)
  precondition(
    flatPx.a >= 115 && flatPx.a <= 145 && flatPx.b >= 115,
    "flat semi-transparent pixel should not double-blend: \(flatPx)")

  // Switch to dark appearance and verify pill renders opaque green (0, 255, 0, 255)
  tv.appearance = NSAppearance(named: .darkAqua)
  tv.updateLayer(allowDefer: false)
  let darkImg = tv.layer?.contents as! CGImage
  let pillPxDark = rgbaPixel(
    in: darkImg, x: Int(badgeFrag.minX + 3) * scale, y: Int(badgeFrag.midY) * scale)
  precondition(
    pillPxDark.g > 240 && pillPxDark.r < 15 && pillPxDark.b < 15 && pillPxDark.a > 240,
    "dark pill pixel: \(pillPxDark)")

  // 4. Multi-line wrapping pill: verify pill wraps across 2 lines with hit fragments on both lines
  snap.texts[3] = "long wrapping pill badge"
  snap.adornments[3] = ExactSceneInlineAdornment(
    symbol_light: 0x0033FFFF, symbol_dark: 0x33FF00FF, edge_light: 0x000000FF, edge_dark: 0xFFFFFFFF)
  let wrapRuns = MacInlineRuns(host, snap, 1, "", &fonts)
  let symbolText = wrapRuns.attributed(NSParagraphStyle.default, NSColor.labelColor, false)!
  let longWord = (symbolText.string as NSString).range(of: "long")
  let withPrefix = NSRange(location: longWord.location - 2, length: longWord.length + 2)
  precondition(macCleanInlineText(symbolText, in: [withPrefix]).0 == "long")
  precondition(macCleanInlineText(symbolText, in: [longWord]).0 == "long")
  precondition(symbolText.attribute(MacInlineRuns.symbolKey, at: withPrefix.location, effectiveRange: nil) != nil)
  let wrapTv = SceneTextView(frame: NSRect(x: 0, y: 50, width: 100, height: 80))
  wrapTv.appearance = NSAppearance(named: .aqua)
  host.addSubview(wrapTv)
  wrapTv.configure(
    text: "", font: NSFont.systemFont(ofSize: 14), lightInk: 0x0000_00FF, darkInk: 0xFFFF_FFFF,
    hasInk: true, alignment: .left, decoration: 0, spacing: 0, lineHeight: nil, clamp: 0,
    ellipsis: false, whitespace: 0, paint: nil, runs: wrapRuns)
  let wrapFrags = wrapTv.inlineHits.layout(wrapTv).filter { $0.1 == 3 }
  precondition(
    wrapFrags.count >= 2, "expected wrapped pill across >=2 lines, got \(wrapFrags.count)")
  precondition(wrapFrags[1].0.minY > wrapFrags[0].0.minY)
  for (rect, id) in wrapFrags {
    let hit = wrapTv.inlineHits.fragment(in: wrapTv, at: CGPoint(x: rect.midX, y: rect.midY))
    precondition(hit?.0 == rect && hit?.1 == id)
  }
  snap.adornments[3] = nil

  // 5. Selectable MacParagraph: pill draws, pressable badge still hits, copy strips spacers, reconfigure preserves selection
  snap.texts[3] = "badge"
  snap.textRows[1] = ExactSceneText(selectable: 1)
  tv.appearance = NSAppearance(named: .aqua)
  MacParagraph.configure(host, tv, snap, 1, true, false)
  let reader = MacParagraph.reader(tv)!
  precondition(
    tv.hitTest(NSPoint(x: badgeFrag.midX, y: badgeFrag.midY)) === badgeCtrl,
    "selectable paragraph still routes pill click to badgeCtrl")
  precondition(
    tv.hitTest(NSPoint(x: 4, y: badgeFrag.midY)) === reader, "plain text routes to MacParagraph")
  // Render MacParagraph and verify rounded pill background is painted in drawBackground
  let paraImg = renderView(reader)
  var redCount = 0
  for y in 0..<paraImg.height {
    for x in 0..<paraImg.width {
      let p = rgbaPixel(in: paraImg, x: x, y: y)
      if p.r > 240 && p.g < 15 && p.b < 15 && p.a > 240 { redCount += 1 }
    }
  }
  precondition(
    redCount > 100,
    "expected MacParagraph drawBackground to paint rounded pill, got \(redCount) red pixels")
  // Selection + copy strips \u{FFFC} and \u{2060}
  reader.setSelectedRange(NSRange(location: 0, length: (reader.string as NSString).length))
  let pb = NSPasteboard.withUniqueName()
  precondition(reader.writeSelection(to: pb, type: .string))
  precondition(
    pb.string(forType: .string) == "See badge flat docs",
    "copied text: \(pb.string(forType: .string) ?? "nil")")
  let rtfPB = NSPasteboard.withUniqueName()
  precondition(reader.writeSelection(to: rtfPB, type: .rtf))
  let rtfData = rtfPB.data(forType: .rtf)!
  let rtfAttr = NSAttributedString(rtf: rtfData, documentAttributes: nil)!
  precondition(
    rtfAttr.string == "See badge flat docs",
    "RTF copied text retained spacers: \(rtfAttr.string.debugDescription)")
  let allPB = NSPasteboard.withUniqueName()
  precondition(reader.writeSelection(to: allPB, types: reader.writablePasteboardTypes))
  precondition(allPB.string(forType: .string) == "See badge flat docs", "all-types plain mismatch")
  let allRtfAttr = NSAttributedString(rtf: allPB.data(forType: .rtf)!, documentAttributes: nil)!
  precondition(allRtfAttr.string == "See badge flat docs", "all-types RTF mismatch")
  precondition(
    reader.accessibilityValue() == "See badge flat docs",
    "accessibilityValue retained spacers: \(String(describing: reader.accessibilityValue()))")
  precondition(
    reader.accessibilitySelectedText() == "See badge flat docs",
    "accessibilitySelectedText retained spacers: \(reader.accessibilitySelectedText() ?? "nil")")
  precondition(
    reader.accessibilityString(
      for: NSRange(location: 0, length: (reader.string as NSString).length))
      == "See badge flat docs",
    "accessibilityString(for:) retained spacers")
  // Re-running configure with unchanged snapshot preserves selection without replacing storage
  let chosen = NSRange(location: 1, length: 5)
  reader.setSelectedRange(chosen)
  MacParagraph.configure(host, tv, snap, 1, true, false)
  precondition(reader.selectedRange() == chosen, "unchanged reconfigure must preserve selection")

  // 6. Clamped line-clamp=1 keeps pill background pixels on the truncated line
  do {
    @MainActor func makeClampView(_ width: CGFloat, _ clamp: Int, _ r: MacInlineRuns)
      -> SceneTextView
    {
      let v = SceneTextView(frame: NSRect(x: 0, y: 0, width: width, height: 40))
      v.appearance = NSAppearance(named: .aqua)
      host.addSubview(v)
      v.configure(
        text: "", font: NSFont.systemFont(ofSize: 14), lightInk: 0x0000_00FF, darkInk: 0xFFFF_FFFF,
        hasInk: true, alignment: .left, decoration: 0, spacing: 0, lineHeight: nil, clamp: clamp,
        ellipsis: clamp > 0, whitespace: 0, paint: nil, runs: r)
      return v
    }
    @MainActor func countRedPixels(_ v: SceneTextView) -> Int {
      v.updateLayer(allowDefer: false)
      let img = v.layer!.contents as! CGImage
      return (0..<img.height).reduce(0) { total, y in
        total
          + (0..<img.width).filter { x in
            let p = rgbaPixel(in: img, x: x, y: y)
            return p.r > 240 && p.g < 15 && p.b < 15 && p.a > 240
          }.count
      }
    }
    snap.texts[5] = "a long suffix that wraps onto multiple lines"
    let longRuns = MacInlineRuns(host, snap, 1, "", &fonts)
    let unclampedRed = countRedPixels(makeClampView(100, 0, longRuns))
    let clampedRed = countRedPixels(makeClampView(100, 1, longRuns))
    precondition(
      unclampedRed > 100 && clampedRed > 100,
      "clamped pill lost background: unclamped=\(unclampedRed) clamped=\(clampedRed)")

    // 7. Nested child with its own background preserves parent horizontal padding spacers
    snap.childrenMap[3] = [6]
    snap.nodes[6] = ExactSceneNode(node: 6, kind: SceneKind.text.rawValue, flags: 0)
    snap.texts[6] = "badge"
    snap.paints[6] = snap.paints[4]
    let nestedRuns = MacInlineRuns(host, snap, 1, "", &fonts)
    let nestedAttr = nestedRuns.attributed(style, fallback, false)!
    let nestedSpacers = nestedAttr.string.unicodeScalars.filter { $0.value == 0xFFFC }.count
    precondition(
      nestedSpacers == 2, "expected 2 parent spacers around styled child, got \(nestedSpacers)")
    let nestedStr = nestedAttr.string as NSString
    let nestedBadgeLoc = nestedStr.range(of: "badge").location
    precondition(nestedBadgeLoc >= 2)
    let outerLeadPill =
      nestedAttr.attribute(MacInlineRuns.pillKey, at: nestedBadgeLoc - 2, effectiveRange: nil)
      as? MacInlinePill
    precondition(outerLeadPill?.packed == 0xFF00_00FF, "leading spacer must keep parent red pill")
    precondition(
      nestedAttr.attribute(.backgroundColor, at: nestedBadgeLoc, effectiveRange: nil) != nil,
      "inner child must keep its own background")
    snap.childrenMap.removeValue(forKey: 3)
    snap.texts[5] = "docs"

    // 8. Copy preserves authored U+2060 / U+FFFC both standalone and alongside a padded pill
    let authored = "word\u{2060}joiner"
    let plainPara = MacParagraph(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
    MacParagraph.display(plainPara, NSAttributedString(string: authored))
    plainPara.setSelectedRange(NSRange(location: 0, length: (plainPara.string as NSString).length))
    let authoredPB = NSPasteboard.withUniqueName()
    precondition(plainPara.writeSelection(to: authoredPB, type: .string))
    precondition(
      authoredPB.string(forType: .string) == authored,
      "authored U+2060 dropped: \(authoredPB.string(forType: .string) ?? "nil")")
    let authoredRtfPB = NSPasteboard.withUniqueName()
    precondition(
      plainPara.writeSelection(to: authoredRtfPB, types: plainPara.writablePasteboardTypes))
    let authoredRtf = NSAttributedString(
      rtf: authoredRtfPB.data(forType: .rtf)!, documentAttributes: nil)!
    precondition(
      authoredRtf.string == authored,
      "authored U+2060 dropped in RTF: \(authoredRtf.string.debugDescription)")
    precondition(
      plainPara.accessibilityValue() == authored,
      "authored U+2060 dropped in accessibilityValue")
    snap.texts[2] = "See\u{2060} "
    let mixedRuns = MacInlineRuns(host, snap, 1, "", &fonts)
    let mixedAttr = mixedRuns.attributed(style, fallback, false)!
    let mixedPara = MacParagraph(frame: NSRect(x: 0, y: 0, width: 240, height: 40))
    MacParagraph.display(mixedPara, mixedAttr)
    mixedPara.setSelectedRange(NSRange(location: 0, length: (mixedPara.string as NSString).length))
    let mixedPB = NSPasteboard.withUniqueName()
    precondition(mixedPara.writeSelection(to: mixedPB, type: .string))
    precondition(
      mixedPB.string(forType: .string) == "See\u{2060} badge flat docs",
      "mixed copy mismatch: \(mixedPB.string(forType: .string) ?? "nil")")
    let mixedRtfPB = NSPasteboard.withUniqueName()
    precondition(mixedPara.writeSelection(to: mixedRtfPB, type: .rtf))
    let mixedRtf = NSAttributedString(
      rtf: mixedRtfPB.data(forType: .rtf)!, documentAttributes: nil)!
    precondition(
      mixedRtf.string == "See\u{2060} badge flat docs",
      "mixed RTF copy mismatch: \(mixedRtf.string.debugDescription)")
    let mixedAllPB = NSPasteboard.withUniqueName()
    precondition(mixedPara.writeSelection(to: mixedAllPB, types: mixedPara.writablePasteboardTypes))
    let mixedAllRtf = NSAttributedString(
      rtf: mixedAllPB.data(forType: .rtf)!, documentAttributes: nil)!
    precondition(
      mixedAllPB.string(forType: .string) == "See\u{2060} badge flat docs"
        && mixedAllRtf.string == "See\u{2060} badge flat docs",
      "mixed all-types copy mismatch")
    precondition(
      mixedPara.accessibilityValue() == "See\u{2060} badge flat docs",
      "mixed accessibilityValue mismatch: \(String(describing: mixedPara.accessibilityValue()))")
    precondition(
      mixedPara.accessibilitySelectedText() == "See\u{2060} badge flat docs",
      "mixed accessibilitySelectedText mismatch")
    precondition(
      mixedPara.accessibilityString(
        for: NSRange(location: 0, length: (mixedPara.string as NSString).length))
        == "See\u{2060} badge flat docs",
      "mixed accessibilityString(for:) mismatch")

    // 9. Emoji + bold Markdown counts UTF-16 code units so 'U' and 'p' both stay bold
    let regularFont = NSFont.systemFont(ofSize: 14)
    let boldFont = NSFont.boldSystemFont(ofSize: 14)
    let mdSnap = Snapshot()
    mdSnap.nodes[1] = ExactSceneNode(node: 1, kind: SceneKind.text.rawValue, flags: 0)
    mdSnap.texts[1] = "\u{1F4CC} Up"
    mdSnap.markdownSpans[1] = [
      (length: 3, font: regularFont, decoration: 0), (length: 2, font: boldFont, decoration: 0),
    ]
    let mdRuns = MacInlineRuns(host, mdSnap, 1, mdSnap.texts[1]!, &fonts)
    let mdAttr = mdRuns.attributed(style, fallback, false)!
    precondition(mdAttr.string == "\u{1F4CC} Up", "unexpected md string: \(mdAttr.string)")
    let pinFont = mdAttr.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
    let uFont = mdAttr.attribute(.font, at: 3, effectiveRange: nil) as? NSFont
    let pFont = mdAttr.attribute(.font, at: 4, effectiveRange: nil) as? NSFont
    precondition(pinFont == regularFont, "emoji prefix should stay regular")
    precondition(
      uFont == boldFont && pFont == boldFont, "both U and p must be bold after surrogate-pair emoji"
    )

  }
  // 10. Inline pill row shares the exact same device-grid-snapped baseline as a plain fast-path label
  do {
    snap.texts[2] = "HHHH "
    snap.texts[3] = "tag"
    snap.childrenMap[1] = [2, 3]
    let pillRuns = MacInlineRuns(host, snap, 1, "", &fonts)
    let font14 = NSFont.systemFont(ofSize: 14)
    func prefixBounds(_ img: CGImage, maxX: Int) -> (minY: Int, maxY: Int) {
      var minY = img.height
      var maxY = -1
      for y in 0..<img.height {
        for x in 0..<min(img.width, maxX) {
          if rgbaPixel(in: img, x: x, y: y).a > 0 {
            minY = min(minY, y)
            maxY = max(maxY, y)
          }
        }
      }
      return (minY, maxY)
    }
    let plainTv = SceneTextView(frame: NSRect(x: 0, y: 0, width: 160, height: 20))
    plainTv.appearance = NSAppearance(named: .aqua)
    host.addSubview(plainTv)
    plainTv.configure(
      text: "HHHH tag", font: font14, lightInk: 0x0000_00FF, darkInk: 0xFFFF_FFFF, hasInk: true,
      alignment: .left, decoration: 0, spacing: 0, lineHeight: nil, clamp: 1,
      ellipsis: false, whitespace: 0)
    plainTv.updateLayer(allowDefer: false)
    let pillTv = SceneTextView(frame: NSRect(x: 0, y: 0, width: 160, height: 20))
    pillTv.appearance = NSAppearance(named: .aqua)
    host.addSubview(pillTv)
    pillTv.configure(
      text: "", font: font14, lightInk: 0x0000_00FF, darkInk: 0xFFFF_FFFF, hasInk: true,
      alignment: .left, decoration: 0, spacing: 0, lineHeight: nil, clamp: 1,
      ellipsis: false, whitespace: 0, paint: nil, runs: pillRuns)
    pillTv.updateLayer(allowDefer: false)
    let plainImg = plainTv.layer!.contents as! CGImage
    let pillImg = pillTv.layer!.contents as! CGImage
    let pxScale = max(1, pillImg.width / 160)
    let plainRows = prefixBounds(plainImg, maxX: 30 * pxScale)
    let pillRows = prefixBounds(pillImg, maxX: 30 * pxScale)
    precondition(
      plainRows == pillRows && plainRows.minY <= plainRows.maxY,
      "inline pill baseline jump vs singleLineFit: plain=\(plainRows) pill=\(pillRows)")
  }

  checkCodePills(host)
  checkInlineToolTips(host)

  print("INLINE_RUNS_PARITY_OK")
}
