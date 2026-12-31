fn page(column: &str) -> String {
    format!("component App:\n  view:\n    column {column}:\n      text \"Step 3\"\n")
}

#[test]
fn only_a_page_with_a_request_brings_its_script() {
    let html = crate::expr_tests::build(&page("wakelock=\"screen\"")).unwrap();
    assert!(html.contains(" data-exact-wakelock=\"screen\""), "{html}");
    assert!(html.contains("wakeLock.request(") && !html.contains("/*covered*/"));
    let plain = crate::expr_tests::build(&page("width=100")).unwrap();
    assert!(!plain.contains("wakeLock"), "{plain}");
}

#[test]
fn an_embedded_module_lets_go_when_it_ends() {
    let (_dir, mut request) = crate::regressions_tests::fixture(&page("wakelock=\"screen\""));
    request.development = false;
    let built = crate::build_embed(&request, &Default::default());
    assert_eq!(built.exit_code, 0, "{:?}", built.findings);
    let module = std::fs::read_to_string(request.out.join("index.js")).unwrap();
    let end = "'abort',()=>{document.removeEventListener('visibilitychange',settle);";
    assert!(module.contains(end), "{module}");
    assert!(module.contains("ended=true;settle();"), "{module}");
}
