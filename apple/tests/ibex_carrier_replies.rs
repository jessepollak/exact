#![cfg(feature = "ibex-carrier")]

use exact_js_ibex_compile::compile_module;

const MODULE: &str = r#"
export function countChars(text: string): number {
  if (text === "spin") {
    while (true) {}
  }
  return text.length * 2;
}
"#;

#[cfg(target_os = "macos")]
fn worker_session(plan: &[u8]) -> exact_apple_session::Session {
    use exact_apple_session::{core_engine, Session, DEFAULT_VIEWPORT};
    use exact_engine_api::Platform;
    use exact_scene::Metrics;

    struct Fixed;
    impl Platform for Fixed {
        fn measure(&self, text: &str, size: f32, _: f32) -> Metrics {
            Metrics {
                width: text.len() as f32 * size,
                height: size,
                baseline: size,
            }
        }
    }
    Session::prepared::<true>(core_engine(plan, 1, Box::new(Fixed), DEFAULT_VIEWPORT).unwrap())
        .unwrap()
}

#[cfg(target_os = "macos")]
#[test]
fn mac_worker_marks_replied_only_when_engine_accepts_delivery() {
    use exact_apple_session::{
        mac_calls::{
            exact_mac_calls_close, exact_mac_calls_pump, exact_mac_calls_replied,
            exact_mac_calls_start,
        },
        Session,
    };
    use std::{ffi::c_void, sync::mpsc, time::Duration};

    type Signal = mpsc::Sender<()>;
    unsafe extern "C" fn wake(ctx: *mut c_void, _refused: bool) {
        let _ = (&*ctx.cast::<Signal>()).send(());
    }
    unsafe extern "C" fn release(ctx: *mut c_void) {
        drop(Box::from_raw(ctx.cast::<Signal>()));
    }

    const ROUTED: &str = r#"
routes nav:
  home "/"
  item "/item/:slug"
component App:
  resource count = countChars(top(nav).name) as shape number else empty()
  view:
    text `Count: ${count}`
"#;
    let plan = contract::compile(ROUTED).unwrap().encode();
    let ibc = compile_module("app.ts", MODULE).unwrap().bytes;
    let (tx, rx) = mpsc::channel::<()>();
    let worker = unsafe {
        exact_mac_calls_start(
            plan.as_ptr(),
            plan.len(),
            ibc.as_ptr(),
            ibc.len(),
            std::ptr::null(),
            Box::into_raw(Box::new(tx)).cast(),
            wake,
            release,
        )
    };
    assert!(!worker.is_null());
    let mut session = worker_session(&plan);
    let ptr = (&mut session as *mut Session).cast();

    // Dispatch Home's call and wait for its answer before navigating away.
    assert!(unsafe { exact_mac_calls_pump(worker, ptr) });
    rx.recv_timeout(Duration::from_secs(10)).unwrap();
    assert!(session.open("/item/next"));
    // Pumping delivers Home's stale ticket (rejected by the engine) and issues Other's call.
    assert!(unsafe { exact_mac_calls_pump(worker, ptr) });
    assert!(!unsafe { exact_mac_calls_replied(worker) });
    // Once Other's call completes and lands as Accepted, replied flips to true.
    rx.recv_timeout(Duration::from_secs(10)).unwrap();
    assert!(unsafe { exact_mac_calls_pump(worker, ptr) });
    assert!(unsafe { exact_mac_calls_replied(worker) });
    unsafe { exact_mac_calls_close(worker) };
}
