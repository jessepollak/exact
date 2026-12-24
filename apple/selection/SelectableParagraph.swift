import UIKit

@MainActor final class SelectableParagraph: UITextView {
  fileprivate var exclusions = [CGRect]()

  override init(frame: CGRect, textContainer: NSTextContainer?) {
    // TextKit 2 shortens each line by its baseline offset. TextKit 1 keeps the
    // fixed line height that measurement, labels and inline pills use.
    var container = textContainer
    let storage = NSTextStorage()
    if container == nil {
      let (layout, column) = (NSLayoutManager(), NSTextContainer())
      column.widthTracksTextView = true
      layout.addTextContainer(column)
      storage.addLayoutManager(layout)
      container = column
    }
    super.init(frame: frame, textContainer: container)
    // The storage owns the layout until the view retains it.
    withExtendedLifetime(storage) {}
    isAccessibilityElement = true
    accessibilityTraits = .staticText
    isEditable = false
    isSelectable = true
    isScrollEnabled = false
    backgroundColor = .clear
    contentInsetAdjustmentBehavior = .never
    textContainerInset = .zero
    self.textContainer.lineFragmentPadding = 0
  }

  required init?(coder: NSCoder) { preconditionFailure("create the paragraph from scene text") }

  func display(_ content: NSAttributedString) {
    if let range = replaceParagraph(content, in: textStorage, keeping: selectedRange) {
      selectedRange = range
      setNeedsLayout()
      #if TYPOGRAPHY
        setNeedsDisplay()
      #endif
    }
  }

  override func copy(_ sender: Any?) {
    let range = selectedRange
    guard range.length > 0, NSMaxRange(range) <= textStorage.length else {
      super.copy(sender)
      return
    }
    let key = NSAttributedString.Key("ExactInlineSpacer")
    var stripped = false
    var clean = ""
    let ns = textStorage.string as NSString
    textStorage.enumerateAttribute(key, in: range) { value, sub, _ in
      if value != nil { stripped = true } else { clean.append(ns.substring(with: sub)) }
    }
    if stripped { UIPasteboard.general.string = clean } else { super.copy(sender) }
  }

  #if TYPOGRAPHY
    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
      super.traitCollectionDidChange(previous)
      if traitCollection.hasDifferentColorAppearance(comparedTo: previous) { setNeedsDisplay() }
    }

    override func draw(_ rect: CGRect) {
      drawInlinePills(self, in: bounds)
      super.draw(rect)
    }
  #endif

  override func layoutSubviews() {
    super.layoutSubviews()
    exclusions = layoutSelectableInlineControls(self)
  }

  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    if let hit = hitInlineControl(self, at: point, with: event) { return hit }
    return super.hitTest(point, with: event)
  }

  override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    if hitInlineControl(self, at: gestureRecognizer.location(in: self), with: nil) != nil {
      return false
    }
    return super.gestureRecognizerShouldBegin(gestureRecognizer)
  }

  @available(iOS 18.0, *)
  override func accessibilityHitTest(_ point: CGPoint, event: UIEvent?) -> Any? {
    guard !exclusions.isEmpty, isAccessibilityElement, bounds.contains(point) else {
      return super.accessibilityHitTest(point, event: event)
    }
    if let control = hitInlineControl(self, at: point, with: event),
      control.isAccessibilityElement
    {
      return control
    }
    return self
  }

  override var accessibilityPath: UIBezierPath? {
    get {
      guard !exclusions.isEmpty else { return super.accessibilityPath }
      let path = UIBezierPath(rect: accessibilityFrame)
      for rect in exclusions {
        path.append(
          UIBezierPath(rect: UIAccessibility.convertToScreenCoordinates(rect, in: self)).reversing()
        )
      }
      return path
    }
    set { super.accessibilityPath = newValue }
  }
}

@MainActor func selectableParagraphType(_ host: SessionView, _ id: UInt32, _ type: UIView.Type)
  -> UIView.Type
{
  guard type is UILabel.Type, let text: ExactSceneText = host.snapshot?.row(id, .text),
    text.selectable != 0
  else { return type }
  return SelectableParagraph.self
}

@MainActor func applySelectableParagraph(_ host: SessionView, _ id: UInt32, _ view: UIView) {
  guard let paragraph = view as? SelectableParagraph, let snapshot = host.snapshot else { return }
  let row = host.textStyle(id)
  let font = host.platformFont(id)
  let a = row?.alignment ?? 0
  let alignment: NSTextAlignment = a == 0 ? .natural : textAlignment(a - 1)
  let text = snapshot.text(id)
  let links = ParagraphLinks(snapshot, id)
  func linked(_ attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
    links.applying(.link, to: NSAttributedString(string: text, attributes: attributes))
  }
  let ink: ExactSceneTextColour? = snapshot.row(id, .textcolour)
  #if TYPOGRAPHY
    let white = row?.whitespace ?? 0
    let height = row.flatMap { $0.line_height_set == 0 ? nil : CGFloat($0.line_height) }
    let (lines, mode) = paragraphSettings(row?.clamp ?? 0, row?.overflow ?? 0, white)
    let container = paragraph.textContainer
    if container.maximumNumberOfLines != lines { container.maximumNumberOfLines = lines }
    if container.lineBreakMode != mode { container.lineBreakMode = mode }
    let direction = host.writingDirection(id)
    let hyphenate = row?.hyphens == SceneKernelHyphens.auto.rawValue
    if let runs = inlineParagraph(host, id, alignment, mode, height, direction, hyphenate, white) {
      paragraph.display(runs)
      return
    }
    var attributes = lineAttributes(
      font, height, alignment, mode, CGFloat(row?.spacing ?? 0),
      direction, hyphenate: hyphenate)
    attributes.merge(textDecoration(row?.decoration ?? 0)) { _, new in new }
    attributes[.foregroundColor] = host.labelInk(ink)
    paragraph.display(paragraphText(linked(attributes), white))
  #else
    let style = NSMutableParagraphStyle()
    style.alignment = alignment
    style.lineBreakStrategy = []
    paragraph.display(
      linked([.font: font, .paragraphStyle: style, .foregroundColor: host.labelInk(ink)]))
  #endif
}

@MainActor func resetRecycledParagraph(_ host: SessionView, _ view: UIView) {
  guard let paragraph = view as? SelectableParagraph else { return }
  if paragraph.isFirstResponder { paragraph.resignFirstResponder() }
  paragraph.isAccessibilityElement = true
  paragraph.accessibilityTraits = .staticText
  paragraph.selectedRange = NSRange(location: 0, length: 0)
  paragraph.exclusions = []
}

private func inlineParagraph(
  _: some UIView, _: UInt32, _: NSTextAlignment, _: NSLineBreakMode, _: CGFloat?,
  _: NSWritingDirection, _: Bool, _: UInt32
) -> NSAttributedString? { nil }
private func drawInlinePills(_: some UIView, in _: CGRect) {}
@MainActor private func hitInlineControl(
  _: some UIView, at _: CGPoint, with _: UIEvent?
) -> UIView? { nil }
@MainActor private func layoutSelectableInlineControls(_: some UIView) -> [CGRect] { [] }
