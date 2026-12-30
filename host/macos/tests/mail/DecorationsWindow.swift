extension ExactMacAppDelegate {
  @MainActor func exerciseWindow() {
    applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
    guard let window, let host = sessionView, macCoreOffMain == expectsWorker else {
      fatalError("wrong session")
    }
    // A release build drops the message of a failed precondition.
    var failures: [String] = []
    func check(_ holds: Bool, _ claim: @autoclosure () -> String, line: UInt = #line) {
      if !holds { failures.append("line \(line): \(claim())") }
    }
    window.appearance = NSAppearance(named: .aqua)
    func until(_ label: @autoclosure () -> String, _ ready: () -> Bool) {
      let limit = Date().addingTimeInterval(10)
      while !ready() {
        if Date() > limit { fatalError("waiting for \(label()) after \(failures)") }
        _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
      }
      window.layoutIfNeeded()
    }
    func find(_ name: String) -> UInt32? { host.testIds.first { $0.value == name }?.key }
    until("mount") { find("area") != nil }
    let id = find("area")!
    let area = (host.views[id] as! SceneTextAreaScroll).textArea
    func chips() -> [CALayer] {
      area.subviews.lazy.compactMap { $0.layer?.sublayers?.first { $0 is FieldChips } }.first?
        .sublayers ?? []
    }
    func inked(_ ink: UInt32) -> IndexSet {
      guard let layout = area.textLayoutManager, let content = layout.textContentManager else {
        fatalError("missing TextKit 2")
      }
      let origin = content.documentRange.location
      var inked = IndexSet()
      layout.enumerateRenderingAttributes(from: origin, reverse: false) { _, attributes, range in
        if (attributes[.foregroundColor] as? NSColor) == packedNSColor(ink) {
          inked.insert(
            integersIn: content.offset(
              from: origin, to: range.location)..<content.offset(
                from: origin, to: range.endLocation))
        }
        return true
      }
      return inked
    }
    func painted(
      _ range: Range<Int>, _ label: String, lines: Int = 1, ink: UInt32 = 0xd520_52ff,
      fill: UInt32 = 0xffdd_88ff, line: UInt = #line
    ) {
      window.layoutIfNeeded()
      let shown = chips()
      check(
        inked(ink) == IndexSet(integersIn: range), "\(label) ink \(Array(inked(ink)))", line: line)
      check(shown.count == lines, "\(label) drew \(shown.count) chips", line: line)
      guard let chip = shown.first else { return }
      var glyphs = area.convert(
        window.convertFromScreen(
          area.firstRect(
            forCharacterRange: NSRange(location: range.lowerBound, length: 1), actualRange: nil)),
        from: nil)
      glyphs = glyphs.insetBy(dx: -1, dy: -1)
      check(chip.cornerRadius == 6, "\(label) radius \(chip.cornerRadius)", line: line)
      check(chip.backgroundColor == packedNSColor(fill).cgColor, "\(label) fill", line: line)
      check(
        abs(chip.frame.minX - glyphs.minX - 1) < 1 && chip.frame.minY >= glyphs.minY
          && chip.frame.maxY <= glyphs.maxY && chip.frame.height < 24,
        "\(label) chip \(chip.frame) text \(glyphs)", line: line)
      check(
        area.typingAttributes[.foregroundColor] as? NSColor != packedNSColor(ink)
          && area.typingAttributes[.backgroundColor] == nil
          && area.textStorage!.attribute(
            .backgroundColor, at: range.lowerBound, effectiveRange: nil)
            == nil,
        "\(label) leaked into the text", line: line)
    }
    painted(3..<7, "mount")
    check(window.makeFirstResponder(area), "focus")
    let wire = host.snapshot!.sideText(id, .fielddecorations)
    // The published record, then its span bytes over texts they do not fit.
    let bytes = String(wire.prefix { $0 != "\n" })
    check(FieldPaint(wire) != nil && FieldPaint("") != nil, "refused a published record")
    for bad in [
      bytes, String(wire.dropFirst(4)), "\n", bytes + "\nhi", bytes + "\nhi🌊sam7 and",
      bytes + "\nhi @sa🌊",
    ] {
      check(FieldPaint(bad) == nil, "accepted \(bad)")
    }
    for (start, end, holds) in [(1, 2, false), (0, 1, false), (0, 2, true), (2, 3, true)] {
      var span = ExactSceneFieldSpan()
      (span.start, span.end) = (UInt32(start), UInt32(end))
      let bytes = Data(bytes: &span, count: MemoryLayout.size(ofValue: span)).base64EncodedString()
      check((FieldPaint(bytes + "\n😀x") != nil) == holds, "\(start)..<\(end) over 😀x")
    }

    // An unpublished edit leaves the scene painting the old mention over a same-length one.
    let name = NSRange(location: 4, length: 3)
    area.writingValue = true
    area.insertText("lee", replacementRange: name)
    check(area.string == "hi @lee and more words here", "replaced \(area.string)")
    check(host.snapshot!.sideText(id, .fielddecorations) == wire, "the scene was not stale")
    window.layoutIfNeeded()
    check(chips().isEmpty && inked(0xd520_52ff).isEmpty, "painted another mention")
    area.insertText("sam", replacementRange: name)
    check(host.snapshot!.sideText(id, .fielddecorations) == wire, "the scene moved")
    painted(3..<7, "mention restored")
    area.writingValue = false
    area.insertText("lee", replacementRange: name)
    until("replacement") { host.snapshot?.text(id) == "hi @lee and more words here" }
    painted(3..<7, "replacement")
    area.insertText("sam", replacementRange: name)
    until("restored") { host.snapshot?.text(id) == "hi @sam and more words here" }

    area.setSelectedRange(NSRange(location: 7, length: 0))
    area.insertText("7", replacementRange: area.selectedRange())
    until("edit") { host.snapshot?.text(id) == "hi @sam7 and more words here" }
    painted(3..<8, "edit")
    check(area.selectedRange() == NSRange(location: 8, length: 0), "caret \(area.selectedRange())")
    area.undo(nil)
    until("undo") { host.snapshot?.text(id) == "hi @sam and more words here" }
    painted(3..<7, "undo")

    // Confirming the same text sends no edit.
    area.setMarkedText(
      "s", selectedRange: NSRange(location: 1, length: 0),
      replacementRange: NSRange(location: 4, length: 1))
    check(area.hasMarkedText(), "same candidate")
    window.layoutIfNeeded()
    check(chips().isEmpty && inked(0xd520_52ff).isEmpty, "paint during composition")
    area.unmarkText()
    until("same candidate") { !chips().isEmpty }
    painted(3..<7, "same candidate")
    area.setMarkedText(
      "あ", selectedRange: NSRange(location: 1, length: 0),
      replacementRange: NSRange(location: 4, length: 1))
    window.layoutIfNeeded()
    check(chips().isEmpty, "chips during composition")
    area.unmarkText()
    until("commit") { host.snapshot?.text(id) == "hi @あam and more words here" && !chips().isEmpty }
    painted(3..<7, "commit")

    window.appearance = NSAppearance(named: .darkAqua)
    until("dark") { chips().first?.backgroundColor == packedNSColor(0x5544_00ff).cgColor }
    painted(3..<7, "dark", ink: 0xff85_adff, fill: 0x5544_00ff)
    window.appearance = NSAppearance(named: .aqua)
    until("light") { chips().first?.backgroundColor == packedNSColor(0xffdd_88ff).cgColor }

    // A long word breaks across lines, one chip each.
    let long = "@" + String(repeating: "w", count: 40)
    area.insertText(long, replacementRange: NSRange(location: 0, length: area.string.utf16.count))
    until("wrap") { host.snapshot?.text(id) == long && chips().count > 1 }
    let rows = chips().map(\.frame)
    painted(0..<41, "wrap", lines: rows.count)
    check(zip(rows, rows.dropFirst()).allSatisfy { $0.maxY <= $1.minY }, "wrapped \(rows)")

    let pasteboard = NSPasteboard.withUniqueName()
    pasteboard.setString("🌊🌊 @ok and more", forType: .string)
    area.setSelectedRange(NSRange(location: 0, length: area.string.utf16.count))
    check(area.readSelection(from: pasteboard, type: .string), "paste")
    pasteboard.releaseGlobally()
    until("paste") { host.snapshot?.text(id) == "🌊🌊 @ok and more" && chips().count == 1 }
    painted(5..<8, "emoji")

    let growing = host.views[find("growing")!] as! SceneTextAreaScroll
    let grown = growing.textArea.subviews.lazy.compactMap {
      $0.layer?.sublayers?.first { $0 is FieldChips }
    }.first?.sublayers
    check(grown?.count == 1, "growing editor drew \(grown?.count ?? 0) chips")

    let scroll = host.views[id] as! SceneTextAreaScroll
    let tall = "@top" + String(repeating: "\nline", count: 30)
    area.insertText(tall, replacementRange: NSRange(location: 0, length: area.string.utf16.count))
    until("tall") { host.snapshot?.text(id) == tall }
    area.setSelectedRange(NSRange(location: tall.utf16.count, length: 0))
    scroll.contentView.scroll(to: NSPoint(x: 0, y: 200))
    let offset = scroll.contentView.bounds.origin
    check(offset.y > 0, "scrolled to \(offset)")
    window.appearance = NSAppearance(named: .darkAqua)
    until("dark while scrolled") {
      chips().first?.backgroundColor == packedNSColor(0x5544_00ff).cgColor
    }
    check(scroll.contentView.bounds.origin == offset, "repaint scrolled")
    check(area.selectedRange().location == tall.utf16.count, "repaint moved the caret")
    check(area.textLayoutManager != nil, "fell back to TextKit 1")
    window.appearance = NSAppearance(named: .aqua)

    // Canonically equivalent texts with equal spans are different records.
    for text in ["\u{212B} @sam", "\u{00C5} @sam"] {
      area.insertText(text, replacementRange: NSRange(location: 0, length: area.string.utf16.count))
      until("equivalent text") { macSameUTF8(host.snapshot!.text(id), text) }
      check(macSameUTF8(area.string, text), "editor text")
      painted(2..<6, "equivalent text")
    }

    area.insertText("none", replacementRange: NSRange(location: 0, length: area.string.utf16.count))
    until("removed") { host.snapshot?.text(id) == "none" && chips().isEmpty }
    check(inked(0xd520_52ff).isEmpty, "ink after removal")
    if !failures.isEmpty { fatalError(failures.joined(separator: "\n")) }
  }
}
