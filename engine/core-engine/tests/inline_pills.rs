use exact_core_engine::{CoreEngine, HostInputs};
use exact_core_plan::StyleColumn;
use exact_engine_api::{Answered, Engine, Event, Question, StyledPlatform, Verdict, Viewport};
use exact_scene::{Acknowledgement, Kind, Metrics, Paint, Snapshot};
use std::sync::{Arc, Mutex};

#[derive(Default)]
struct RecordingMeasure {
    spacers: Arc<Mutex<Vec<(String, f32)>>>,
}

impl StyledPlatform for RecordingMeasure {
    fn measure(&self, r: &exact_scene::text::Measurement<'_>) -> Metrics {
        let mut width = 0.0f32;
        let mut recorded = self.spacers.lock().unwrap();
        for run in r.runs {
            if run.text == "\u{FFFC}\u{2060}" || run.text == "\u{2060}\u{FFFC}" {
                recorded.push((run.text.to_string(), run.style.letter_spacing));
                width += run.style.letter_spacing;
            } else {
                width += run.text.len() as f32 * 8.0;
            }
        }
        Metrics::new(width.max(8.0), 20.0, 15.0)
    }
}

fn apply_next(engine: &mut CoreEngine, snapshot: &mut Snapshot) {
    let rev = engine.take_revision().unwrap().expect("revision");
    snapshot.apply(&rev).unwrap();
    assert_eq!(
        engine.acknowledge(Acknowledgement {
            session: rev.header.session,
            generation: rev.header.generation,
            revision: rev.header.revision,
        }),
        Verdict::Accepted
    );
}

#[test]
fn inline_pill_publishes_paint_insets_pressable_and_measures_horizontal_padding() {
    let source = r##"component App:
  state taps = 0
  action tap:
    taps = taps + 1
  view:
    column:
      text:
        text "See "
        text "badge" testId="badge" role="button" press=tap background-color="#ff0000" border-radius=6 padding-left=4 padding-right=5
      text `taps=${taps}` testId="status"
"##;
    let plan = contract::compile(source).unwrap();
    let spacers = Arc::new(Mutex::new(Vec::new()));
    let mut engine = CoreEngine::new(
        plan,
        1,
        HostInputs {
            viewport: Viewport {
                width: 320.0,
                height: 240.0,
                font: 16.0,
            },
            platform: Box::new(RecordingMeasure {
                spacers: Arc::clone(&spacers),
            }),
            column: StyleColumn::Web,
        },
    )
    .unwrap();
    let mut snapshot = Snapshot::default();
    engine.open("/").unwrap();
    apply_next(&mut engine, &mut snapshot);

    #[cfg(target_vendor = "apple")]
    {
        let seen = spacers.lock().unwrap();
        assert!(
            seen.iter()
                .any(|(s, w)| s == "\u{FFFC}\u{2060}" && (*w - 4.0).abs() < 0.01),
            "expected leading 4pt spacer in measurement, saw: {seen:?}"
        );
        assert!(
            seen.iter()
                .any(|(s, w)| s == "\u{2060}\u{FFFC}" && (*w - 5.0).abs() < 0.01),
            "expected trailing 5pt spacer in measurement, saw: {seen:?}"
        );
    }

    let Ok(Answered::Node(Some(badge_id))) = engine.sync(Question::Find {
        test_id: "badge".into(),
    }) else {
        panic!("missing badge node");
    };
    let badge = snapshot.item(badge_id).expect("badge snapshot item");
    assert_eq!(badge.node.kind, Kind::Text as u32);
    #[cfg(any(exact_native, target_vendor = "apple"))]
    assert!(badge.node.flags & exact_scene::flag::PRESSABLE != 0);
    let (paint, _) = snapshot.row::<Paint>(badge_id).expect("badge paint");
    assert_eq!(paint.background_light, 0xFF00_00FF);
    assert!((paint.top_left_x - 6.0).abs() < 0.01);
    #[cfg(exact_native)]
    {
        let (insets, _) = snapshot
            .row::<exact_scene::FieldInsets>(badge_id)
            .expect("badge field insets");
        assert!((insets.left - 4.0).abs() < 0.01);
        assert!((insets.right - 5.0).abs() < 0.01);
    }

    assert_eq!(
        engine.post(Event::Press { node: badge_id }),
        Verdict::Queued
    );
    assert_eq!(engine.run(), Verdict::Accepted);
    apply_next(&mut engine, &mut snapshot);
    let Ok(Answered::Node(Some(status_id))) = engine.sync(Question::Find {
        test_id: "status".into(),
    }) else {
        panic!("missing status node");
    };
    assert_eq!(
        snapshot.row::<exact_scene::Text>(status_id).unwrap().1,
        "taps=1"
    );
}
