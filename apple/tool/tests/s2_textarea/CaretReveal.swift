import UIKit

extension TextAreaProbeMain {
  static func checkCaretReveal(_ host: SessionView, _ s: Snapshot, _ area: GrowingTextArea) {
    let original = area.frame
    var heights = CGFloat(36)...148
    func fit() -> CGFloat {
      area.sizeThatFits(CGSize(width: area.bounds.width, height: .greatestFiniteMagnitude)).height
    }
    // The editor lays out at its old height before the scene gives it the new one.
    func resize() {
      area.layoutIfNeeded()
      area.frame.size.height = min(heights.upperBound, max(heights.lowerBound, fit()))
      area.layoutIfNeeded()
    }
    func type(_ text: String) {
      area.insertText(text)
      s.header.revision += 1
      s.texts[2] = host.posts.last?.1
      host.fieldFace(2)
      host.settleFields()
      resize()
    }
    func checkVisible(_ step: String) {
      let caret = area.caretRect(for: area.selectedTextRange!.end)
      let inset = area.adjustedContentInset
      // UIKit draws a caret up to one point taller than its line on each side.
      let visible =
        caret.minY >= area.bounds.minY + inset.top - 1
        && caret.maxY <= area.bounds.maxY - inset.bottom + 1
      if !visible { print("caret clipped \(step): \(caret) in \(area.bounds)") }
      check(visible, "the caret must stay visible while editing")
      check(
        area.contentOffset.y
          <= max(-inset.top, fit() + inset.bottom - area.bounds.height) + 0.5,
        "editor scrolled past its text \(step)")
    }
    func begin(_ lineHeight: Float, _ padding: Float) {
      var style = ExactSceneTextStyle()
      style.node = 2
      if lineHeight > 0 { (style.line_height_set, style.line_height) = (1, lineHeight) }
      s.styles[2] = style
      s.insets[2] = .init(node: 2, top: padding, right: 4, bottom: padding, left: 4)
      s.texts[2] = ""
      host.fieldFace(2)
      resize()
    }
    s.hints[2]!.content_sizing = 1
    for (lineHeight, padding) in [(Float(0), Float(0)), (22, 0), (30, 9)] {
      begin(lineHeight, padding)
      var transitions = 0
      for step in 0..<14 {
        let scrolled = area.isScrollEnabled
        type(step % 3 == 2 ? "\n" : "some words that wrap onto the line ")
        if !scrolled && area.isScrollEnabled { transitions += 1 }
        checkVisible("after edit \(step) at line height \(lineHeight)")
      }
      check(
        transitions == 1 && area.isScrollEnabled, "typing past the cap must enable scrolling once")

      area.contentOffset = .zero
      for height in [CGFloat(148), 120, 148] {
        area.frame.size.height = height
        host.fieldFace(2)
        area.setNeedsLayout()
        area.layoutIfNeeded()
        check(area.contentOffset == .zero, "layout without an edit scrolled back to the caret")
      }
      type("x")
      checkVisible("typing after reading earlier text")

      area.selectedRange = NSRange(location: 0, length: 0)
      area.contentOffset.y = fit() - area.bounds.height
      type("y")
      checkVisible("editing the first line from the end")

      s.header.revision += 1
      s.texts[2] = String(repeating: "assigned line\n", count: 16)
      host.fieldFace(2)
      resize()
      checkVisible("after a controlled assignment")

      area.selectedRange = NSRange(location: area.text.utf16.count, length: 0)
      area.contentOffset = .zero
      area.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
      resize()
      check(area.markedTextRange != nil, "revealing the caret ended composition")
      checkVisible("while composing")
      area.unmarkText()
      settleComposition(host, 2)

      area.selectedRange = NSRange(location: 0, length: area.text.utf16.count)
      type("short")
      check(
        !area.isScrollEnabled && area.contentOffset == .zero,
        "text that fits again must stop scrolling at the top")
    }
    // The caret fits in this height, but not together with its padding.
    heights = 32...32
    for lineHeight in [Float(26), 30] {
      begin(lineHeight, 9)
      for text in ["one", "\n", "two", "\n", "three"] {
        type(text)
        checkVisible("in a short editor at line height \(lineHeight)")
      }
      area.selectedRange = NSRange(location: 0, length: 0)
      type("y")
      checkVisible("on the first line of a short editor at line height \(lineHeight)")
    }
    // Six 22 pt lines fit in the bounds, but not in the height the insets leave.
    heights = 148...148
    for inset in [
      UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0),
      UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0),
      UIEdgeInsets(top: 10, left: 0, bottom: 10, right: 0),
    ] {
      let top = CGPoint(x: 0, y: -inset.top)
      area.contentInset = inset
      begin(22, 0)
      for line in 1...6 {
        type(line == 1 ? "line" : "\nline")
        check(
          area.isScrollEnabled == (line == 6),
          "an inset editor must scroll once its text passes the usable height")
        checkVisible("on line \(line) with insets \(inset)")
      }
      check(fit() < area.bounds.height, "the inset case must fit without its insets")
      area.selectedRange = NSRange(location: 0, length: area.text.utf16.count)
      type("short")
      check(
        !area.isScrollEnabled && area.contentOffset == top,
        "inset text that fits again must stop scrolling at the top")

      // Insets can change while the bounds and text do not.
      type(String(repeating: "\nline", count: 5))
      area.contentInset = .zero
      area.layoutIfNeeded()
      check(
        !area.isScrollEnabled && area.contentOffset == .zero,
        "removing the insets must stop scrolling text that fits")
      area.contentInset = inset
      area.layoutIfNeeded()
      check(area.isScrollEnabled, "adding insets must enable scrolling")
      type(String(repeating: "\nline", count: 6))
      area.contentInset = .zero
      area.layoutIfNeeded()
      checkVisible("after removing insets \(inset)")
    }
    checkRecycled(host, area)
    s.styles[2] = nil
    s.insets[2] = nil
    s.hints[2]!.content_sizing = 0
    s.texts[2] = ""
    area.frame = original
    host.fieldFace(2)
    area.layoutIfNeeded()
  }

  private static func checkRecycled(_ host: SessionView, _ area: GrowingTextArea) {
    let editor = GrowingTextArea(frame: area.frame)
    editor.tag = area.tag
    editor.delegate = host
    editor.text = String(repeating: "line\n", count: 20)
    editor.layoutIfNeeded()
    editor.textInputResetRecycled()
    let height = editor.sizeThatFits(
      CGSize(width: editor.bounds.width, height: .greatestFiniteMagnitude)
    ).height
    editor.contentOffset.y = height
    editor.layoutIfNeeded()
    check(
      editor.contentOffset.y <= height - editor.bounds.height + 0.5,
      "a recycled editor must clamp its offset at an unchanged height")
  }
}
