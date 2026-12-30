use super::*;

fn hello() -> Vec<u8> {
    contract::compile("component App:\n  view:\n    text \"Hello world\"\n")
        .unwrap()
        .encode()
}

#[test]
fn window_admission_belongs_to_one_app_and_inset() {
    let bytes = hello();
    let app = || WindowProduct::new(decode::<INSPECTION_TABLES>(&bytes, false).unwrap());
    let first = app();
    let second = app();
    let read = |product: &WindowProduct, inset| {
        product.admitted(Some(inset), || {
            let mut links = LINKS.in_column(COLUMN);
            links.uikit_row_inset = Some(inset);
            Admission::new(product.app.plan_input(), links)
        })
    };
    let compact = exact_core_plan::UIKitRowInsets {
        inner: 1280,
        outer: 1024,
    };
    let regular = exact_core_plan::UIKitRowInsets {
        outer: 1280,
        ..compact
    };
    let original = read(&first, compact).unwrap();
    assert_eq!(
        read(&first, regular).unwrap().selection().1.uikit_row_inset,
        Some(regular)
    );
    let cached = first
        .admitted(Some(compact), || panic!("repeated inspection"))
        .unwrap();
    assert!(std::ptr::eq(original.plan(), cached.plan()));
    assert!(!std::ptr::eq(
        original.plan(),
        read(&second, compact).unwrap().plan()
    ));
}

#[test]
fn window_workers_share_the_first_refusal() {
    use std::sync::atomic::{AtomicUsize, Ordering};

    let product = WindowProduct::new(decode::<INSPECTION_TABLES>(&hello(), false).unwrap());
    let start = std::sync::Barrier::new(2);
    let inspections = AtomicUsize::new(0);
    let open = || {
        start.wait();
        let result = product.admitted(None, || {
            inspections.fetch_add(1, Ordering::Relaxed);
            Err("unlinked body".into())
        });
        assert_eq!(result.err().as_deref(), Some("unlinked body"));
    };
    std::thread::scope(|scope| {
        scope.spawn(open);
        open();
    });
    assert_eq!(inspections.into_inner(), 1);
}

#[test]
fn a_window_reuses_the_admission_made_before_it_opened() {
    let product = WindowProduct::new(decode::<INSPECTION_TABLES>(&hello(), false).unwrap());
    product.admit();
    let cached = |links: exact_core_plan::Links| {
        product
            .admitted(links.uikit_row_inset, || panic!("repeated inspection"))
            .unwrap()
    };
    let early = cached(LINKS.in_column(COLUMN));
    let host = HostInputs {
        viewport: crate::DEFAULT_VIEWPORT,
        platform: Box::new(Plain(Box::new(crate::PlatformMeasure(measure)))),
        column: HOST_COLUMN,
    };
    let links = LINKS.in_column(COLUMN);
    Interim::product_with(product.app.plan_input(), 1, host, links, |_, links| {
        // The window asks for the same links the early inspection used.
        let used = early.selection().1;
        assert_eq!(used.style_column, links.style_column);
        assert_eq!(used.routes.is_some(), links.routes.is_some());
        Ok(cached(links))
    })
    .unwrap();
}

unsafe extern "C" fn measure(_: *const u8, _: usize, _: f32, _: f32, out: *mut Metrics) {
    *out = Metrics::default();
}
