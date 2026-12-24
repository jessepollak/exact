#![cfg(target_os = "macos")]

//! Inline pills stay with their text on every wrapped line of a label and of
//! a selectable paragraph, drawn by UIKit on the iOS Simulator.

use super::multiline::{compile_swift, repo_root, HARNESS};
use exact_apple_tool::simulator::{simctl, Simulator};
use std::fs;

const CHECKS: &str = r#"
struct ExactSceneText { var selectable: UInt32 = 1 }
struct ExactSceneTextColour {}
struct ParagraphLinks {
  init(_: Snapshot, _: UInt32) {}
  func applying(_: NSAttributedString.Key, to source: NSAttributedString) -> NSAttributedString {
    source
  }
}
extension SceneTable {
  static let text = SceneTable.font, textcolour = SceneTable.font
}
extension SessionView {
  func labelInk(_: ExactSceneTextColour?) -> UIColor { .black }
}

@main @MainActor struct InlinePillChecks {
  static let scale: CGFloat = 3
  static let width: CGFloat = 200

  static func check(_ condition: Bool, _ message: String) {
    if !condition {
      fputs("FAIL: \(message)\n", stderr)
      exit(2)
    }
  }

  // Vertical runs of rows that hold a pixel of the given channel, in BGRA order.
  static func bands(_ image: CGImage, _ channel: Int) -> [ClosedRange<CGFloat>] {
    let data = image.dataProvider!.data!
    let bytes = CFDataGetBytePtr(data)!
    var (found, start) = ([ClosedRange<CGFloat>](), Int?.none)
    for y in 0...image.height {
      let painted = y < image.height && (0..<image.width).contains { x in
        let pixel = bytes + y * image.bytesPerRow + x * 4
        return pixel[channel] > 128 && pixel[2 - channel] < 128
      }
      if painted {
        start = start ?? y
      } else if let top = start {
        found.append(CGFloat(top) / scale...CGFloat(y) / scale)
        start = nil
      }
    }
    return found
  }

  static func paint(_ view: UIView) -> CGImage {
    let format = UIGraphicsImageRendererFormat()
    (format.scale, format.preferredRange) = (scale, .standard)
    view.layoutIfNeeded()
    view.layer.displayIfNeeded()
    return UIGraphicsImageRenderer(size: view.bounds.size, format: format).image {
      view.layer.render(in: $0.cgContext)
    }.cgImage!
  }

  static func checkSymbol() {
    let font = UIFont.systemFont(ofSize: 14)
    let chip = InlinePill(id: 1, color: .red, radius: 4, top: 0, bottom: 0, padded: true, edge: .black)
    var attrs = lineAttributes(font, 24, .left)
    attrs[inlinePill] = chip
    attrs[.foregroundColor] = UIColor.black
    let glyph = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 12)).image { r in
      r.fill(CGRect(x: 0, y: 0, width: 12, height: 12))
    }.withRenderingMode(.alwaysTemplate)
    var pad = attrs
    pad[inlineSymbol] = InlineSymbol(image: glyph, points: 12, left: 4, tint: UIColor {
      $0.userInterfaceStyle == .dark ? .white : .blue
    })
    let text = NSMutableAttributedString(attributedString: inlinePadSpacer(20, leading: true, attrs: pad))
    text.append(NSAttributedString(string: "chip later", attributes: attrs))
    let paragraph = SelectableParagraph()
    paragraph.display(text)
    let word = (text.string as NSString).range(of: "chip")
    check(stripInlineSpacers(text.attributedSubstring(from: word)) == "chip", "copy without spacer")
    check(stripInlineSpacers(text.attributedSubstring(from: NSRange(location: 0, length: NSMaxRange(word)))) == "chip", "copy with spacer")
    let frame = CGRect(x: 0, y: 0, width: 58, height: 24)
    let window = UIWindow(frame: frame)
    for tracked in [false, true] {
      let label = TypographyLabel(frame: frame)
      label.numberOfLines = 1
      label.lineBreakMode = .byTruncatingTail
      if tracked { text.addAttribute(.kern, value: 0.25, range: word) }
      label.attributedText = text
      window.addSubview(label)
      check(label.projectsText == tracked, "light/dark covers both label draw paths")
      label.overrideUserInterfaceStyle = .light
      if #available(iOS 17, *) { label.updateTraitsIfNeeded() }
      check(bands(paint(label), 0).count == 1, "one symbol on a truncated light chip")
      label.overrideUserInterfaceStyle = .dark
      if #available(iOS 17, *) { label.updateTraitsIfNeeded() }
      check(label.traitCollection.userInterfaceStyle == .dark, "label has dark traits")
      check(bands(paint(label), 0).isEmpty, "symbol tint updates for dark traits (tracked: (tracked))")
      label.removeFromSuperview()
    }
  }

  static func main() {
    checkSymbol()
    let body = UIFont.systemFont(ofSize: 16)
    let code = UIFont.monospacedSystemFont(ofSize: 14, weight: .regular)
    for height: CGFloat? in [nil, 18, 24, 25.5, 32] {
      for spans in [1, 6] {
        // Without a fixed height, a line of the smaller font is shorter.
        for font in height == nil ? [body] : [body, code] {
          let text = NSMutableAttributedString(
            string: "HH ", attributes: lineAttributes(body, height, .left))
          var span = lineAttributes(font, height, .left)
          for id in 1...UInt32(spans) {
            span[inlinePill] = InlinePill(
              id: id, color: .red, radius: 4, top: 0, bottom: 0, padded: false)
            let words = spans == 1 ? "HHHH" : "HHHH HHHH HHHH "
            text.append(NSAttributedString(string: words, attributes: span))
          }
          text.addAttribute(
            .foregroundColor, value: UIColor.blue, range: NSRange(location: 0, length: text.length))
          let label = TypographyLabel()
          label.numberOfLines = 0
          label.attributedText = text
          let paragraph = SelectableParagraph()
          paragraph.display(text)
          let fit = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
          for view in [label, paragraph] as [UIView] {
            let name = "\(type(of: view)) height \(height ?? 0) spans \(spans) \(font.fontName)"
            view.frame = CGRect(x: 0, y: 0, width: width, height: fit.height)
            let image = paint(view)
            let ink = bands(image, 0)
            var pills = bands(image, 2)
            check(spans == 1 ? ink.count == 1 : ink.count >= 4, "wrapped lines, \(name) \(ink)")
            // A pill is as tall as its glyphs, so pills on shorter lines touch.
            if spans > 1 && (height ?? 0) < 24 { pills = ink }
            check(pills.count == ink.count, "one pill on each line, \(name) \(pills) \(ink)")
            let pitch = height ?? body.lineHeight
            for (line, (pill, letters)) in zip(pills, ink).enumerated() {
              // The two fonts and pixel rounding put a baseline up to about a point apart.
              let y = CGFloat(line) * pitch
              check(abs(pill.lowerBound - pills[0].lowerBound - y) < 1.5, "pill pitch, \(name) \(pills)")
              check(abs(letters.upperBound - ink[0].upperBound - y) < 1.5, "text pitch, \(name) \(ink)")
              check(pill.contains(letters.lowerBound) && pill.contains(letters.upperBound),
                "text outside its pill, \(name) \(pills) \(ink)")
            }
          }
        }
      }
    }
  }
}
"#;

#[test]
#[ignore = "draws wrapped inline pills on a dedicated iOS simulator"]
fn wrapped_inline_pills_stay_with_their_text() {
    let tmp = tempfile::tempdir().unwrap();
    let source = |path: &str| repo_root().join("apple").join(path);
    let harness = tmp.path().join("InlinePills.swift");
    let (stubs, _) = HARNESS.split_once("@main\n").unwrap();
    fs::write(&harness, format!("{stubs}{CHECKS}")).unwrap();
    let shared = [
        source("swift/TextStyle.swift"),
        source("swift/TextMeasurement.swift"),
        source("swift/TextMeasureTypography.swift"),
        source("swift/Typography.swift"),
        source("swift/TextSelectionLayout.swift"),
        source("selection/ParagraphStorage.swift"),
        harness,
    ];
    let paragraph = source("selection/SelectableParagraph.swift");
    let sim = Simulator::fresh_named("inline-pills").expect("owned simulator");
    let check = |paragraph: &std::path::Path, name: &str| {
        let binary = tmp.path().join(name);
        let mut files: Vec<_> = shared.iter().map(|path| path.as_path()).collect();
        files.push(paragraph);
        compile_swift(&files, &binary);
        simctl(&["spawn", &sim.id, binary.to_str().unwrap()])
    };
    check(&paragraph, "pills").expect("pills follow wrapped text");

    // The text view's default layout moves its text up a little on each line.
    let current = fs::read_to_string(&paragraph).unwrap();
    let seed = current.replace("if container == nil {", "if false {");
    assert_ne!(seed, current);
    let seeded = tmp.path().join("SelectableParagraph.swift");
    fs::write(&seeded, seed).unwrap();
    let failure = check(&seeded, "seeded")
        .expect_err("text must keep the fixed line height")
        .to_string();
    assert!(
        failure.contains("FAIL: text pitch, SelectableParagraph"),
        "{failure}"
    );
}
