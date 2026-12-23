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
fn field_blank_press_releases_focus_tracked_and_change_only_fields_without_pointer_router() {
    let links = include_str!("../../src/links_desktop.rs");
    assert!(
        links.contains(
            "if let host = sessionView { host.releaseFieldOnBlankPress(event, from: self) }"
        ),
        "window event delivery must route field releases outside the pointer router"
    );
    let pointer = include_str!("../../swift/Pointer.swift");
    let route = &pointer[pointer.find("case .leftMouseDown:").unwrap()
        ..pointer.find("case .leftMouseDragged").unwrap()];
    assert!(
        !route.contains("releaseFieldOnBlankPress"),
        "pointer routing must not double-fire field release"
    );
    let sheets = include_str!("../../swift/RouteSheets.swift");
    assert!(
        sheets.contains("host.releaseFieldOnBlankPress(event, from: self)"),
        "sheet windows must route field releases"
    );

    let input = include_str!("../../swift/Input.swift");
    let routing = &input[input
        .find("  @discardableResult\n  func releaseFieldOnBlankPress(_ event: NSEvent")
        .unwrap()
        ..input.find("  // Hidden commands have no layout.").unwrap()];
    let decision = &input[input.find("@MainActor func releasesFieldOnPress(").unwrap()
        ..input.find("\nfunc macMouseModifiers(").unwrap()];
    let hit = include_str!("../../swift/WindowHit.swift");
    let belongs =
        &hit[hit.find("extension NSEvent {").unwrap()..hit.find("\nextension NSView {").unwrap()];
    let view = include_str!("../../swift/SessionView.swift");
    let monitor_start = view
        .find("      if let owner = event.window, owner !== window, owner !== routeSheets.front {")
        .unwrap();
    let monitor_end = monitor_start + view[monitor_start..].find("      return event").unwrap();
    let monitor = &view[monitor_start..monitor_end];
    let source = [
        "import AppKit",
        "class SceneControlView: NSView {}",
        belongs,
        decision,
        r##"struct TestRouteSheets { var front: NSWindow? }
protocol MacGlassPanelMarker {}
final class MacGlassPanel: NSPanel, MacGlassPanelMarker {}
@MainActor func macInputWindow(_ host: SessionView) -> NSWindow? { host.inputWindow ?? host.window }
@MainActor func appSearchField(_ host: SessionView, _ id: UInt32) -> NSTextField? { nil }
@MainActor func macFieldNodeId(_ view: NSView) -> UInt32? { (view as? TestField)?.nodeId }
@MainActor func routeAppEditorKey(_ host: SessionView, _ owner: NSWindow, _ event: NSEvent) -> Bool { false }
@MainActor final class TestField: NSTextField, NSTextFieldDelegate {
  let nodeId: UInt32
  var endedEditing = 0
  init(nodeId: UInt32, frame: NSRect) {
    self.nodeId = nodeId
    super.init(frame: frame)
    stringValue = "draft text"
    delegate = self
  }
  required init?(coder: NSCoder) { fatalError() }
  func controlTextDidEndEditing(_ obj: Notification) { endedEditing += 1 }
}
@MainActor final class SessionView: NSView {
  var fieldFocus: (node: UInt32, generation: UInt32, ending: Bool)?
  var views: [UInt32: NSView] = [:]
  var focusedNode: UInt32?
  var blurred: [UInt32] = []
  var inputWindow: NSWindow?
  var routeSheets = TestRouteSheets()
  override var acceptsFirstResponder: Bool { true }
  func activeFocusedMacNodeId() -> UInt32? { focusedNode }
  @discardableResult func blurMacNode(_ nodeId: UInt32?) -> Bool {
    if let nodeId { blurred.append(nodeId) }
    let owner = macInputWindow(self)
    let root: NSResponder? = owner === window ? self : nil
    guard owner?.makeFirstResponder(root) == true else { return false }
    fieldFocus = nil
    return true
  }
  func activePointerRoot(in owner: NSWindow?) -> NSView? { owner === window ? self : nil }
  func contentHit(at point: NSPoint) -> NSView? {
    guard let content = window?.contentView else { return nil }
    var root = content
    while let parent = root.superview { root = parent }
    return root.hitTest(point)
  }
  func monitor(_ event: NSEvent) -> NSEvent? {
@MONITOR@
    return event
  }
@ROUTING@
}
NSApplication.shared.setActivationPolicy(.prohibited)
let frame = NSRect(x: 0, y: 0, width: 320, height: 240)
let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
let host = SessionView(frame: frame)
window.contentView = host
let field = TestField(nodeId: 7, frame: NSRect(x: 16, y: 180, width: 160, height: 24))
host.addSubview(field)
host.views[field.nodeId] = field
let text = NSTextView(frame: NSRect(x: 16, y: 40, width: 240, height: 60))
text.string = "selectable text"
text.isEditable = false
text.isSelectable = true
host.addSubview(text)
let glyph = NSView(frame: NSRect(x: 16, y: 120, width: 120, height: 40))
host.addSubview(glyph)
let button = SceneControlView(frame: NSRect(x: 200, y: 180, width: 60, height: 24))
host.addSubview(button)
@MainActor func press(_ point: NSPoint, _ target: NSWindow? = nil) -> NSEvent {
  let owner = target ?? window
  return NSEvent.mouseEvent(
    with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
    windowNumber: owner.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
    pressure: 1)!
}
@MainActor func focusField() {
  precondition(window.makeFirstResponder(field))
  precondition((window.firstResponder as? NSView)?.isDescendant(of: field) == true)
}
@MainActor func tracked() {
  host.fieldFocus = (field.nodeId, 1, false)
  host.focusedNode = field.nodeId
}
let blankPoint = NSPoint(x: 300, y: 220)
let glyphPoint = NSPoint(x: 24, y: 136)
let buttonPoint = NSPoint(x: 220, y: 190)
let textPoint = NSPoint(x: 24, y: 50)
focusField()
tracked()
precondition(host.releaseFieldOnBlankPress(press(blankPoint), from: window), "tracked blank press")
precondition(host.blurred == [field.nodeId], "tracked blank must blur by node")
precondition(window.firstResponder === host, "tracked blank kept field")
focusField()
tracked()
precondition(host.releaseFieldOnBlankPress(press(glyphPoint), from: window), "tracked glyph press")
precondition(host.blurred == [field.nodeId, field.nodeId], "tracked glyph must blur by node")
precondition(window.firstResponder === host, "tracked glyph kept field")
host.blurred.removeAll()
focusField()
tracked()
precondition(!host.releaseFieldOnBlankPress(press(buttonPoint), from: window), "button press")
precondition(host.blurred.isEmpty, "button blurred tracked field")
precondition((window.firstResponder as? NSView)?.isDescendant(of: field) == true, "button stole tracked field")
focusField()
tracked()
let editor = field.currentEditor() as! NSTextView
editor.setSelectedRange(NSRange(location: 1, length: 4))
let fieldSelection = editor.selectedRange()
let editorPoint = editor.convert(NSPoint(x: 10, y: editor.bounds.midY), to: nil)
precondition(!host.releaseFieldOnBlankPress(press(editorPoint), from: window), "editor press")
precondition(host.blurred.isEmpty, "editor press blurred tracked field")
precondition(editor.selectedRange() == fieldSelection, "field selection lost")
focusField()
tracked()
text.setSelectedRange(NSRange(location: 2, length: 6))
let textSelection = text.selectedRange()
precondition(!host.releaseFieldOnBlankPress(press(textPoint), from: window), "text press")
precondition(host.blurred.isEmpty, "selectable text blurred tracked field")
precondition((window.firstResponder as? NSView)?.isDescendant(of: field) == true, "text press blurred field")
precondition(text.selectedRange() == textSelection, "text selection lost")
host.fieldFocus = nil
host.focusedNode = nil
host.blurred.removeAll()
focusField()
let endsBefore = field.endedEditing
precondition(host.releaseFieldOnBlankPress(press(blankPoint), from: window), "change-only blank press")
precondition(window.firstResponder === host, "change-only blank kept editor")
precondition(field.endedEditing > endsBefore, "change-only blank did not end editing")
precondition(host.blurred.isEmpty, "change-only field must resign without a focus record")
focusField()
precondition(host.releaseFieldOnBlankPress(press(glyphPoint), from: window), "change-only glyph press")
precondition(window.firstResponder === host, "change-only glyph kept editor")
focusField()
precondition(!host.releaseFieldOnBlankPress(press(buttonPoint), from: window), "change-only button press")
precondition((window.firstResponder as? NSView)?.isDescendant(of: field) == true, "change-only button stole field")
focusField()
precondition(!host.releaseFieldOnBlankPress(press(editorPoint), from: window), "change-only editor press")
precondition((window.firstResponder as? NSView)?.isDescendant(of: field) == true, "change-only editor blurred")
focusField()
precondition(!host.releaseFieldOnBlankPress(press(textPoint), from: window), "change-only text press")
precondition((window.firstResponder as? NSView)?.isDescendant(of: field) == true, "change-only text blurred")
let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 180), styleMask: [.titled], backing: .buffered, defer: true)
let sheetRoot = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 180))
sheet.contentView = sheetRoot
let sheetField = TestField(nodeId: 9, frame: NSRect(x: 16, y: 120, width: 160, height: 24))
sheetRoot.addSubview(sheetField)
host.views[sheetField.nodeId] = sheetField
sheet.orderFront(nil)
host.inputWindow = sheet
host.fieldFocus = nil
host.focusedNode = nil
precondition(sheet.makeFirstResponder(sheetField))
precondition((sheet.firstResponder as? NSView)?.isDescendant(of: sheetField) == true)
let sheetEndsBefore = sheetField.endedEditing
let sheetPress = press(NSPoint(x: 220, y: 160), sheet)
let monitorResult = host.monitor(sheetPress)
precondition(monitorResult === sheetPress, "plain sheet monitor consumed blank press")
precondition(!((sheet.firstResponder as? NSView)?.isDescendant(of: sheetField) == true), "plain sheet blank kept editor")
precondition(sheetField.endedEditing > sheetEndsBefore, "plain sheet blank did not end change-only editing")
"##,
    ]
    .join("\n")
    .replace("@ROUTING@", routing)
    .replace("@MONITOR@", monitor);
    let output = Command::new("swift")
        .args(["-swift-version", "6", "-e", &source])
        .output()
        .unwrap();
    let errors = String::from_utf8_lossy(&output.stderr);
    assert!(output.status.success(), "{errors}");
}
