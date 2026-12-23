use std::process::Command;

pub(super) fn text_comparison() -> &'static str {
    let text = include_str!("../../swift/Text.swift");
    &text[text.find("func macSameUTF8(").unwrap()..text.find("struct MacLabel:").unwrap()]
}

#[test]
fn accessibility_value_reaches_the_field_once_with_or_without_an_editor() {
    let fields = include_str!("../../swift/Field.swift");
    let part = |from: &str, to: &str| &fields[fields.find(from).unwrap()..fields.find(to).unwrap()];
    let plan = contract::compile(include_str!("fields.contract")).unwrap();
    let config = exact_macos::MacosAppConfig::defaults_for("fields");
    let selected = exact_macos::build::select_for_plan(&plan, &config, true);
    let (_, links) = exact_macos::build::emit_links(&selected);
    let cells = &links[links.find("final class SceneTextFieldCell:").unwrap()..];
    let recipient = cells.find("final class SceneRecipientCell:").unwrap();
    let source = [
        part("import AppKit", "@MainActor func applyMacFieldBox"),
        part(
            "private let macBareLight",
            "@MainActor final class MacFieldViews",
        ),
        "typealias MacLineCell = SceneTextFieldCell",
        part("extension NSTextView {", "final class SceneTextAreaScroll:"),
        part(
            "final class SceneSecureTextField:",
            "extension SceneTextAreaView: MacTextDraft",
        ),
        &cells[..recipient + cells[recipient..].find("\n}\n").unwrap() + 3],
        text_comparison(),
        include_str!("../../swift/ActualSize.swift"),
        include_str!("../FieldSelectionStub.swift"),
        include_str!("FieldInput.swift"),
    ]
    .join("\n");
    let output = Command::new("swift")
        .args(["-swift-version", "6", "-e", &source])
        .output()
        .unwrap();
    let errors = String::from_utf8_lossy(&output.stderr);
    assert!(output.status.success(), "{errors}");
}
#[test]
fn pointer_drag_releases_field_on_blank_or_glyph_press_and_keeps_selection() {
    let input = include_str!("../../swift/Input.swift");
    let decision = &input[input.find("@MainActor func releasesFieldOnPress(").unwrap()
        ..input.find("\nfunc macMouseModifiers(").unwrap()];
    let pointer = include_str!("../../swift/Pointer.swift");
    let route = &pointer[pointer.find("case .leftMouseDown:").unwrap()
        ..pointer.find("case .leftMouseDragged").unwrap()];
    assert!(
        route.contains("host.releaseFieldOnBlankPress(hit)\n        return false"),
        "left press must release the field without consuming the event"
    );
    let source = [
        "import AppKit",
        "class SceneControlView: NSView {}",
        decision,
        r#"NSApplication.shared.setActivationPolicy(.prohibited)
let frame = NSRect(x: 0, y: 0, width: 320, height: 240)
let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
let root = NSView(frame: frame)
window.contentView = root
let field = NSTextField(frame: NSRect(x: 16, y: 180, width: 160, height: 24))
field.stringValue = "draft text"
root.addSubview(field)
let text = NSTextView(frame: NSRect(x: 16, y: 40, width: 240, height: 60))
text.string = "selectable text"
text.isEditable = false
text.isSelectable = true
root.addSubview(text)
let glyph = NSView(frame: NSRect(x: 16, y: 120, width: 120, height: 40))
root.addSubview(glyph)
let button = SceneControlView(frame: NSRect(x: 200, y: 180, width: 60, height: 24))
root.addSubview(button)
@MainActor
func focusField() {
  precondition(window.makeFirstResponder(field))
  precondition((window.firstResponder as? NSView)?.isDescendant(of: field) == true)
}
@MainActor
func releaseIfBlank(_ hit: NSView) {
  if releasesFieldOnPress(hit, from: window.firstResponder, in: field) {
    precondition(window.makeFirstResponder(root))
  }
}
focusField()
releaseIfBlank(root)
precondition(window.firstResponder === root, "blank press kept the field")
focusField()
releaseIfBlank(glyph)
precondition(window.firstResponder === root, "glyph gap kept the field")
focusField()
releaseIfBlank(button)
precondition((window.firstResponder as? NSView)?.isDescendant(of: field) == true, "button blurred field")
focusField()
let editor = field.currentEditor() as! NSTextView
editor.setSelectedRange(NSRange(location: 1, length: 4))
let fieldSelection = editor.selectedRange()
releaseIfBlank(editor)
releaseIfBlank(field)
precondition((window.firstResponder as? NSView)?.isDescendant(of: field) == true, "editor blurred")
precondition(editor.selectedRange() == fieldSelection, "field drag selection")
text.setSelectedRange(NSRange(location: 2, length: 6))
let textSelection = text.selectedRange()
releaseIfBlank(text)
precondition((window.firstResponder as? NSView)?.isDescendant(of: field) == true, "text press blurred")
precondition(text.selectedRange() == textSelection, "text drag selection")
precondition(!releasesFieldOnPress(text, from: window.firstResponder, in: field), "text press intercepted")
"#,
    ]
    .join("\n");
    let output = Command::new("swift")
        .args(["-swift-version", "6", "-e", &source])
        .output()
        .unwrap();
    let errors = String::from_utf8_lossy(&output.stderr);
    assert!(output.status.success(), "{errors}");
}
