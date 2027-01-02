import UIKit

@main struct InlineSymbolProbe {
  @MainActor static func main() {
    let label = InlineLabel(frame: CGRect(x: 0, y: 0, width: 300, height: 80))
    label.numberOfLines = 0
    let control = InlineControl()
    control.tag = 1
    let span = InlineLabel()
    let icon = SceneImageView()
    icon.tag = 2
    label.addSubview(control)
    control.addSubview(span)
    span.addSubview(icon)

    let font = UIFont.systemFont(ofSize: 17)
    let text = NSMutableAttributedString(string: "Before the chip\n", attributes: [.font: font])
    var marks: [NSAttributedString.Key: Any] = [.font: font, inlineTarget: NSNumber(value: 1)]
    markRoom(&marks, Snapshot(), 2)
    markSymbol(&marks, 2)
    text.append(NSAttributedString(string: symbolText(2), attributes: marks))
    text.append(
      NSAttributedString(
        string: "Chip", attributes: [.font: font, inlineTarget: NSNumber(value: 1)]))
    label.attributedText = placeRooms(text)

    for pass in 1...2 {
      label.setNeedsLayout()
      label.layoutIfNeeded()
      let frame = icon.convert(icon.bounds, to: control)
      let inside = control.fragments.contains { $0.insetBy(dx: -1, dy: -1).contains(frame) }
      precondition(
        !frame.isEmpty && inside,
        "Pass \(pass): icon \(frame) is outside fragments \(control.fragments)")
    }
  }
}

struct ExactSceneNode {
  var node: UInt32 = 0
  var kind: UInt32 = 0
  var flags: UInt32 = 0
}
enum SceneKind: UInt32 {
  case text = 1
  case image = 2
}
enum SceneFlag { static let pressable: UInt32 = 1 }
enum SceneTable { case fieldinsets, paint }
struct ExactSceneFieldInsets { let top, right, bottom, left: Float }
struct ExactScenePaint { let top, bottom: Float }
// swift-format-ignore: AlwaysUseLowerCamelCase
struct ExactSceneMeasureRun { let text_offset: UInt32 }
struct TextStyleStub { let whitespace: UInt32 }

final class Snapshot {
  func row<T>(_ id: UInt32, _ table: SceneTable) -> T? {
    guard id == 2, table == .fieldinsets else { return nil }
    return ExactSceneFieldInsets(top: 12, right: 0, bottom: 12, left: 16) as? T
  }
  func node(_ id: UInt32) -> ExactSceneNode? { nil }
  func parent(_ id: UInt32) -> UInt32 { 0 }
  func children(_ id: UInt32) -> [UInt32] { [] }
}

final class SessionView: UIView {
  var snapshot: Snapshot?
  func textStyle(_: UInt32) -> TextStyleStub? { nil }
}
class SceneControlBase: UIControl {}
class TypographyLabel: UILabel {}
final class SceneImageView: UIView {}
let inlineTarget = NSAttributedString.Key("ExactInlineTarget")
let runRoomKey = NSAttributedString.Key("ExactRunRoom")
@MainActor func inlineParagraph(
  _: SessionView, _: UInt32, _: Int?, _: Int?, _: NSTextAlignment, _: Bool, _: UInt32
) -> NSAttributedString? { nil }
