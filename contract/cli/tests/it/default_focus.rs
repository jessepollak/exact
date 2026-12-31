//! Suggest a window's first accessibility target (LLP 1172.015 E3).

const REVIEW: &str = r#"component App:
  state card = 0
  view:
    column:
      button "Next"
      text `Question ${card}` -exact-accessibility-default-focus=(card == 0)
"#;

#[test]
fn only_apple_windows_suggest_the_first_accessibility_target() {
    let path = std::path::Path::new("app.contract");
    let (plan, map) = contract::compile_path_source_mapped(path, REVIEW).unwrap();
    let mut session = contract::CompileSession::new();
    session.set_contract_overlay(path, REVIEW);
    for &host in contract::MODULE_TARGETS {
        let built = contract::check_plan_target(&plan, host, Some(&map), path);
        let saved = contract::check_plan_target(&plan, host, None, path);
        let checked = session.check_target(path, Some(host), &mut Default::default());
        if matches!(host, "ios" | "macos") {
            built.unwrap();
            saved.unwrap();
            checked.unwrap();
            continue;
        }
        let refusal = &checked.err().unwrap()[0];
        assert_eq!(refusal.span.line, 6);
        assert!(refusal
            .message
            .contains("Remove `-exact-accessibility-default-focus`"));
        assert_eq!(saved.unwrap_err()[0].message, refusal.message);
        assert_eq!(built.unwrap_err()[0].message, refusal.message);
    }
}

#[test]
fn the_suggestion_takes_a_boolean_and_answers_to_its_swiftui_name() {
    for (from, to, named) in [
        ("(card == 0)", "\"question\"", "bool"),
        (
            "-exact-accessibility-default-focus",
            "accessibilityDefaultFocus",
            "-exact-accessibility-default-focus",
        ),
    ] {
        let error = contract::compile(&REVIEW.replace(from, to))
            .unwrap_err()
            .to_string();
        assert!(error.contains(named), "{error}");
    }
}

#[test]
fn focus_of_a_control_that_is_not_a_field_is_admitted_on_apple_hosts() {
    let path = std::path::Path::new("app.contract");
    for event in ["focusin", "focusout"] {
        let source = format!(
            "component App\n  state seen = false\n  action note\n    seen = true\n  view\n    column {event}=note\n      button \"Open\" tabindex=0\n"
        );
        let (plan, map) = contract::compile_path_source_mapped(path, &source).unwrap();
        for host in ["macos", "ios", "android", "linux", "windows", "unknown", ""] {
            let result = contract::check_plan_target(&plan, host, Some(&map), path);
            if matches!(host, "macos" | "ios") {
                result.unwrap();
                continue;
            }
            let errors = result.unwrap_err();
            assert!(
                errors
                    .iter()
                    .any(|e| e.message.contains(event) && e.message.contains("non-field")),
                "{host}: {errors:?}"
            );
        }
    }
}
