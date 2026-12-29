import UIKit

class GrowingTextArea: SceneTextArea {
  #if TYPOGRAPHY
    private struct Line: Equatable {
      let font: UIFont
      let height: CGFloat
      let alignment: NSTextAlignment
    }
    private var line: Line?

    override func textInputApplyStyle(
      font: UIFont, adjustsFont: Bool, color: UIColor, alignment: NSTextAlignment?
    ) {
      super.textInputApplyStyle(
        font: font, adjustsFont: adjustsFont, color: color, alignment: alignment)
      guard markedTextRange == nil else { return }
      let id = UInt32(clamping: tag)
      let scene = textInputHost?.snapshot
      let hints: ExactSceneFieldHints? = scene?.row(id, .fieldhints)
      let row: ExactSceneTextStyle? = hints?.content_sizing == 1 ? scene?.row(id, .textstyle) : nil
      let next = row.flatMap { r in
        r.line_height_set == 0
          ? nil : Line(font: font, height: CGFloat(r.line_height), alignment: textAlignment)
      }
      if line != next {
        line = next
        applyEditorLineMetrics(self, font, next?.height)
        let value = placeholderLabel.text ?? ""
        if next == nil { placeholderLabel.attributedText = nil }
        textInputSetPlaceholder(value, colour: placeholderLabel.textColor)
      }
    }

    override var text: String! {
      didSet {
        if let line, let font, markedTextRange == nil {
          applyEditorLineMetrics(self, font, line.height)
        }
      }
    }

    override func textInputSetPlaceholder(_ value: String, colour: UIColor?) {
      super.textInputSetPlaceholder(value, colour: colour)
      guard let line else { return }
      placeholderLabel.attributedText = NSAttributedString(
        string: value, attributes: lineAttributes(line.font, line.height, line.alignment))
    }
  #endif

  private var laidOut = (height: CGFloat(0), inset: UIEdgeInsets.zero)

  override func textInputResetRecycled() {
    super.textInputResetRecycled()
    laidOut = (0, .zero)
  }

  // UIKit does not lay out a non-scrolling text view again when its insets change.
  override func adjustedContentInsetDidChange() {
    super.adjustedContentInsetDidChange()
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let hints: ExactSceneFieldHints? = textInputHost?.snapshot?.row(
      UInt32(clamping: tag), .fieldhints)
    // A non-scrolling UITextView can retain its old contentSize after an assignment.
    let limit = CGSize(width: bounds.width, height: .greatestFiniteMagnitude)
    let pixel = 1 / max(1, traitCollection.displayScale)
    let grows = hints?.content_sizing == 1
    let height = grows ? sizeThatFits(limit).height : 0
    let room = bounds.height - adjustedContentInset.top - adjustedContentInset.bottom
    let scroll = !grows || height - room > pixel
    if isScrollEnabled != scroll { isScrollEnabled = scroll }
    // Read again: an automatic adjustment depends on whether scrolling is enabled.
    let inset = adjustedContentInset
    let top = CGPoint(x: 0, y: -inset.top)
    if !scroll && contentOffset != top { contentOffset = top }
    let edited = caretRevealPending
    let resized = laidOut != (bounds.height, inset)
    caretRevealPending = false
    laidOut = (bounds.height, inset)
    // Other passes leave the offset alone, so reading earlier text is not interrupted.
    if grows && scroll && (edited || resized) { settleOffset(height, revealingCaret: edited) }
  }

  /// UIKit scrolls to the caret before layout enables scrolling or sets the final height.
  private func settleOffset(_ height: CGFloat, revealingCaret: Bool) {
    let inset = adjustedContentInset
    var y = contentOffset.y
    if revealingCaret, let end = selectedTextRange?.end {
      let caret = caretRect(for: end)
      if caret.minY.isFinite && caret.maxY.isFinite {
        var pad = textContainerInset
        let room = bounds.height - inset.top - inset.bottom
        if caret.height + pad.top + pad.bottom > room { pad = .zero }
        let below = caret.maxY + pad.bottom + inset.bottom - bounds.height
        y = min(max(y, below), caret.minY - pad.top - inset.top)
      }
    }
    y = max(-inset.top, min(y, height + inset.bottom - bounds.height))
    if contentOffset.y != y { setContentOffset(CGPoint(x: contentOffset.x, y: y), animated: false) }
  }
}
