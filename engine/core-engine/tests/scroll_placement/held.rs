//! What an AppKit list reports while a gesture goes on over an edit. The host moves its
//! document under the clip and reports offsets in that document (LLP 1172.002.001).
use super::*;

const SEEN: &str = "`${y}/${e.scrollTop}/${e.scrollHeight}/${e.firstVisibleKey ?? \"none\"}/${e.firstVisibleOffset}`";

fn listened() -> Lab {
    start_listening(source("scroll=moved", 200))
}

fn start_listening(source: String) -> Lab {
    let source = source
        .replace(
            "  action jump",
            &format!("  state seen = \"\"\n  state events = 0\n  action moved(x: number, y: number, e: ScrollEvent)\n    seen = {SEEN}\n    events = events + 1\n  action jump"),
        )
        .replace(
            "text \"Jump\"",
            "text \"Jump\" testId=`seen-${seen}`\n        text \"Events\" testId=`events-${events}`",
        );
    let mut lab = Lab::from_source(&source, Some(0.));
    lab.engine.set_scroll_interactive(true);
    lab.scroll(400., 7800.);
    assert!(lab.mounted("seen-400/400/8000/10/0"));
    lab
}

/// The host shows the page of 76 rows and answers in the same frame.
fn show_page(lab: &mut Lab) {
    lab.take();
    let row = lab.row().unwrap();
    assert_eq!(row.total, 3040.);
    lab.answer(row, 3040., 3450.);
    lab.take();
}

#[test]
fn rows_above_the_old_start_stay_mounted_under_a_gesture() {
    let mut lab = listened();
    lab.run_press("page");
    show_page(&mut lab);
    for (at, item) in [
        (3080., "item-77"),
        (2740., "item-68"),
        (2040., "item-51"),
        (0., "item-0"),
    ] {
        lab.scroll(at, 10840.);
        assert_eq!(lab.row(), None, "the rows moved at {at}");
        assert!(lab.mounted(item), "blank at {at}");
    }
}

#[test]
fn scroll_events_follow_the_rows_drawn_under_a_gesture() {
    let mut lab = listened();
    // The host lacks the edit, so its rows and range are still the old ones.
    lab.run_press("page");
    lab.scroll(410., 7800.);
    assert!(lab.mounted("seen-410/410/8000/10/10"));
    show_page(&mut lab);
    for (i, (at, seen)) in [
        (3080., "3080/3080/11040/1/0"),
        (2740., "2740/2740/11040/-8/20"),
        (2040., "2040/2040/11040/-25/0"),
        (0., "0/0/11040/-76/0"),
    ]
    .into_iter()
    .enumerate()
    {
        for _ in 0..2 {
            lab.scroll(at, 10840.);
            assert!(lab.mounted(&format!("seen-{seen}")), "wrong event at {at}");
            assert!(lab.mounted(&format!("events-{}", i + 3)), "events at {at}");
        }
    }
    // Rest shows the same rows, so it is not movement.
    lab.engine.set_scroll_interactive(false);
    lab.scroll(0., 10840.);
    assert!(lab.mounted("events-6"));
}

#[test]
fn scroll_events_keep_the_drawn_extent_while_a_later_edit_is_unpublished() {
    for edit in ["prepend", "add"] {
        let mut lab = listened();
        lab.run_press("page");
        show_page(&mut lab);
        lab.scroll(3140., 10840.);
        assert!(lab.mounted("seen-3140/3140/11040/2/20"), "{edit}");
        lab.run_press(edit);
        lab.scroll(3080., 10840.);
        assert!(lab.mounted("seen-3080/3080/11040/1/0"), "{edit}");
    }
}

#[test]
fn a_reachstart_prepend_keeps_the_displayed_scroll_event() {
    let source = source("scroll=moved reachstart=earlier reach-margin=\"40px\"", 200).replace(
        "  action jump",
        "  action earlier\n    if before == 76\n      before = 78\n  action jump",
    );
    let mut lab = start_listening(source);
    lab.run_press("page");
    show_page(&mut lab);
    lab.scroll(3140., 10840.);
    assert!(lab.mounted("seen-3140/3140/11040/2/20"));
    lab.scroll(0., 10840.);
    assert!(lab.mounted("seen-0/0/11040/-76/0"));
    let row = lab.row().unwrap();
    assert_eq!(row.total, 80.);
    lab.answer(row, 80., 80.);
    lab.take();
    lab.scroll(80., 10920.);
    assert!(lab.mounted("seen-80/80/11120/-76/0"));
}
