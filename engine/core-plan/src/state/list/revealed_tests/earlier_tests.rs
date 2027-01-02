use super::*;
use crate::{PlacementAck, PlacementPayload};
use exact_plan::EventKind::Reachstart;

const PAGE: usize = 5;

#[cfg(exact_host_appkit)]
fn end_feed(rows: usize, estimate: usize, height: f64) -> (Session, SlotId) {
    let s = boot(&format!(
        r#"component App
  state rows = range({rows})
  state asked = 0
  action earlier
    asked = asked + 1
  action replace(items: number[])
    rows = items
  view
    list listStyle="none" virtualized=true scroll-start="end" reachstart=earlier reach-margin="2400px" estimated-item-height={estimate} height={height} width=120 testId="feed"
      for i in rows key=i
        view height=100
"#
    ));
    let id = s.target("feed").unwrap();
    (s, id)
}

#[cfg(all(exact_host_appkit, not(exact_core_no_std)))]
#[test]
fn end_list_waits_for_upward_travel_inside_the_initial_reach_margin() {
    for estimate in [4, 100] {
        let (mut s, id) = end_feed(23, estimate, 133.);
        let prepare = crate::lists::WindowTarget::PrepareEnd;
        let frame = s.measure_window(id, 0., prepare).unwrap();
        assert_eq!(frame.edge, None);
        let mut at = frame.maximum;
        let report = |s: &mut Session, offset, maximum, live| {
            let shown = s.report_list(id, offset, maximum, live, PLACEMENT_PIXEL);
            s.report_window(id, shown).unwrap()
        };
        let mut settled = None;
        for _ in 0..10 {
            let frame = report(&mut s, at, at, false);
            assert_eq!(frame.edge, None, "layout paged with estimate {estimate}");
            drain(&mut s);
            if frame.measured && frame.maximum == at {
                settled = Some(frame.maximum);
                break;
            }
            at = frame.maximum;
        }
        let end = settled.expect("rows did not settle");
        assert!(end > 0. && end <= 2167.);
        if estimate == 100 {
            assert_eq!(end, 2167.);
        }
        assert!(!s.move_quiet_window(id, end - 10.));
        for (offset, live) in [(end - 10., false), (end - 10., true), (end, true)] {
            assert_eq!(report(&mut s, offset, end, live).edge, None);
        }
        assert_eq!(report(&mut s, end - 10., end, true).edge, Some(Reachstart));
        assert_eq!(report(&mut s, end - 10., end, true).edge, None);
        show(&mut s, core::iter::empty());
        assert_eq!(report(&mut s, 0., 0., false).edge, None);
        show(&mut s, 0..23);
        assert_eq!(report(&mut s, end, end, false).edge, None);
    }
}

#[cfg(exact_host_appkit)]
#[test]
fn end_list_with_less_than_one_point_of_travel_asks_at_zero() {
    let (mut s, id) = end_feed(1, 100, 99.5);
    let first = s.report_window(id, 0.5).unwrap();
    assert_eq!(first.maximum, 0.5);
    assert_eq!(first.edge, None);
    s.sample_list_travel(id, 0.5, first.maximum, false);
    s.sample_list_travel(id, 0., first.maximum, true);
    assert_eq!(s.report_window(id, 0.).unwrap().edge, Some(Reachstart));
}

#[cfg(exact_host_appkit)]
#[test]
fn short_end_list_asks_without_upward_travel() {
    for height in [100., 133.] {
        let (mut s, id) = end_feed(1, 100, height);
        let first = s.report_window(id, 0.).unwrap();
        assert_eq!(first.maximum, 0.);
        assert_eq!(first.edge, Some(Reachstart));
        assert_eq!(s.report_window(id, 0.).unwrap().edge, None);
        show(&mut s, core::iter::empty());
        assert_eq!(s.report_window(id, 0.).unwrap().edge, None);
        show(&mut s, [1].into_iter());
        assert_eq!(s.report_window(id, 0.).unwrap().edge, Some(Reachstart));
        assert_eq!(s.report_window(id, 0.).unwrap().edge, None);
    }
}

fn feed(reach: &str, rows: usize) -> (Session, SlotId) {
    let mut s = boot(&format!(
        r#"component App
  state rows = range({rows})
  state asked = 0
  action earlier
    asked = asked + 1
  action replace(items: number[])
    rows = items
  view
    list listStyle="none" virtualized=true estimated-item-height=20 height=100 width=120 {reach} testId="feed"
      for i in rows key=i
        view height=40
"#
    ));
    let id = s.target("feed").unwrap();
    settle(&mut s, id, 0.);
    assert_eq!(s.report_window(id, 0.).unwrap().edge, None);
    // The host applies placements.
    let (_, end) = s.window_position(id).unwrap();
    s.report_list(id, 0., end, false, PLACEMENT_PIXEL);
    s.publish_list(id, PLACEMENT_PIXEL, false);
    (s, id)
}

fn show(s: &mut Session, keys: impl Iterator<Item = usize>) {
    let rows = Value::list(keys.map(|i| Value::Number(i as f64)).collect());
    s.action(ActionsId(1), &[rows]).unwrap();
    drain(s);
}

/// New keys start at 1000, so a page above and a page below are distinct.
fn prepend(s: &mut Session, page: usize, rows: usize) {
    show(s, (0..page * PAGE).map(|i| 1000 + i).rev().chain(0..rows));
}

/// The host moves its rows by every displacement it was sent, and says so.
fn apply_requests(s: &mut Session, id: SlotId) {
    s.publish_list(id, PLACEMENT_PIXEL, false);
    let request = s.list_request(id).unwrap();
    let PlacementPayload::Delta { run, total } = request.payload else {
        panic!("{request:?}");
    };
    let ack = PlacementAck {
        sequence: request.sequence,
        epoch: 0,
        run,
        applied: total,
        moved: 0.,
        offset: s.window_position(id).unwrap().0,
        cancelled: false,
    };
    s.acknowledge_list(id, ack);
    assert_eq!(s.list_request(id), None);
}

fn first_visible(s: &Session, id: SlotId) -> (Value, f64) {
    let at = s.window_position(id).unwrap().0;
    s.first_visible_row(id, at, 100.).unwrap()
}

#[test]
fn an_earlier_page_at_the_start_keeps_the_first_row_in_place() {
    let (mut s, id) = feed("reachstart=earlier", 40);
    let before = first_visible(&s, id);
    let shift = s.list_shift(id).unwrap();
    prepend(&mut s, 1, 40);
    assert_eq!(first_visible(&s, id), before);
    // Measuring the new rows corrects their estimates above the same row.
    let at = s.window_position(id).unwrap().0;
    assert_eq!(at, PAGE as f64 * 20.);
    settle(&mut s, id, at);
    assert_eq!(first_visible(&s, id), before);
    let at = s.window_position(id).unwrap().0;
    assert_eq!(s.list_shift(id).unwrap() - shift, at);
}

#[test]
fn an_earlier_page_keeps_the_first_row_when_other_rows_change_with_it() {
    let (mut s, id) = feed("reachstart=earlier", 40);
    let before = first_visible(&s, id);
    show(&mut s, (1000..1005).chain((0..40).filter(|i| *i != 30)));
    assert_eq!(first_visible(&s, id), before);
    assert_eq!(s.window_position(id).unwrap().0, PAGE as f64 * 20.);
}

#[test]
fn a_list_without_earlier_pages_shows_rows_inserted_at_its_start() {
    let (mut s, id) = feed("", 40);
    prepend(&mut s, 1, 40);
    assert_eq!(s.window_position(id).unwrap().0, 0.);
    assert_eq!(s.list_shift(id), Some(0.));
    assert_eq!(first_visible(&s, id).0, Value::some(Value::str("1004")));
}

#[test]
fn measuring_rows_at_the_start_leaves_the_list_there() {
    let mut s = boot(
        r#"component App
  state asked = 0
  state tall = false
  action earlier
    asked = asked + 1
  action grow
    tall = true
  view
    list listStyle="none" virtualized=true estimated-item-height=20 height=100 width=120 reachstart=earlier testId="feed"
      for i in range(40) key=i
        view height=(tall ? 60 : 40)
"#,
    );
    let id = s.target("feed").unwrap();
    settle(&mut s, id, 0.);
    s.action(ActionsId(1), &[]).unwrap();
    drain(&mut s);
    settle(&mut s, id, 0.);
    assert_eq!(s.window_position(id).unwrap().0, 0.);
    assert_eq!(s.list_shift(id), Some(0.));
}

#[cfg(exact_host_appkit)]
#[test]
fn appkit_reports_expired_edits_in_the_already_published_frame() {
    // The next edit can arrive before or after the publication that drops this one.
    for publishes in [true, false] {
        let (mut s, id) = feed("reachstart=earlier", 100);
        let at = 800.;
        let maximum = s.window_position(id).unwrap().1;
        s.report_list(id, at, maximum, true, PLACEMENT_PIXEL);
        settle(&mut s, id, at);
        prepend(&mut s, 1, 100);
        s.publish_list(id, PLACEMENT_PIXEL, false);
        let request = s.list_request(id).unwrap();
        let PlacementPayload::Delta { total, .. } = request.payload else {
            panic!("{request:?}");
        };
        assert!(total > 0.);
        let published_maximum = s.window_position(id).unwrap().1;
        prepend(&mut s, 2, 100);
        let report = |s: &mut Session, offset| {
            s.report_list(id, offset, published_maximum, true, PLACEMENT_PIXEL)
        };
        let edge = at - 100.;
        let expired = report(&mut s, edge) - edge - total;
        assert!(expired > 0.);
        assert_eq!(report(&mut s, edge - 1.), edge - 1. + total);
        assert_eq!(s.window_position(id).unwrap().0, edge + total);
        assert_eq!(s.list_request(id), Some(request));
        if publishes {
            assert!(!s.publish_list(id, PLACEMENT_PIXEL, false));
            assert_eq!(s.list_request(id), Some(request), "the expired edit asked");
        }

        // The next edit asks for its own movement only.
        let before = s.window_position(id).unwrap().0;
        prepend(&mut s, 3, 100);
        let added = s.window_position(id).unwrap().0 - before;
        assert!(s.publish_list(id, PLACEMENT_PIXEL, false));
        let PlacementPayload::Delta { total: next, .. } = s.list_request(id).unwrap().payload
        else {
            panic!("{:?}", s.list_request(id));
        };
        assert_eq!(added, expired, "each page is as tall");
        assert_eq!(next, total + added);
    }
}

#[cfg(not(any(target_family = "wasm", exact_core_no_std)))]
#[test]
fn a_page_smaller_than_the_edge_waits_for_the_reader() {
    let (mut s, id) = feed("reach-margin=\"200% 0%\" reachstart=earlier", 40);
    prepend(&mut s, 1, 40);
    let at = s.window_position(id).unwrap().0;
    settle(&mut s, id, at);
    apply_requests(&mut s, id);
    let at = s.window_position(id).unwrap().0;
    let maximum = 45. * 40. - 100.;
    let report = |s: &mut Session, offset: f64, live: bool| {
        let shown = s.report_list(id, offset, maximum, live, PLACEMENT_PIXEL);
        s.measure_window_at(id, shown, crate::lists::WindowTarget::Anchor, None, live)
            .unwrap()
            .edge
    };
    for _ in 0..5 {
        assert_eq!(report(&mut s, at, false), None, "a layout report paged");
    }
    // A clamp or a repeated sample is not travel, and neither is moving down.
    assert_eq!(report(&mut s, at - 10., false), None);
    assert_eq!(report(&mut s, at, true), None);
    assert_eq!(report(&mut s, at + 10., true), None);
    assert_eq!(report(&mut s, at - 10., true), Some(Reachstart));
    assert_eq!(report(&mut s, at - 20., true), None);
}

#[test]
fn a_list_too_short_to_scroll_asks_again_after_a_page() {
    let (mut s, id) = feed("reachstart=earlier", 1);
    show(&mut s, [1000, 0].into_iter());
    assert_eq!(s.report_window(id, 0.).unwrap().edge, Some(Reachstart));
    assert_eq!(s.report_window(id, 0.).unwrap().edge, None);
}
