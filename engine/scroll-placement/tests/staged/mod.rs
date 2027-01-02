use super::*;

#[test]
fn a_host_that_holds_rows_drops_only_the_displacement_it_was_not_sent() {
    for sent in [0., 80.] {
        let mut core = Planner::new(policy(Start::Start, false), PIXEL).expiring_staged(true);
        let turn = |displacement| Turn {
            geometry: Geometry {
                count: 100,
                extent: 4000.,
                viewport: BOUNDS,
                insets: [0.; 2],
                end_measured: true,
            },
            displacement,
            reveal: false,
            to_end: false,
        };
        let report = |offset| Report {
            epoch: 1,
            offset,
            maximum: 3400.,
            live: true,
            origin: Origin::User,
        };
        core.turn(turn(0.));
        core.stage(20.);
        core.report(report(3200.));
        assert!(
            core.staged(),
            "there was no host offset when the edit was staged"
        );
        core.stage(0.);
        core.report(report(3000.));
        let issued = core.turn(turn(sent));
        core.report(report(1000.));
        core.stage(20.);
        core.report(report(1000. - BOUNDS));
        assert!(
            core.staged(),
            "sent {sent}: a viewport of travel keeps the edit"
        );
        core.report(Report {
            origin: Origin::Layout,
            ..report(999. - BOUNDS)
        });
        assert!(core.staged(), "layout is not reader travel");
        core.report(report(999. - BOUNDS));
        assert!(!core.staged(), "sent {sent}");
        assert_eq!(core.unapplied(), sent);
        assert_eq!(core.pending(), issued);

        core.stage(40.);
        core.report(report(999.));
        assert!(core.staged(), "the next edit has its own origin");
        core.report(report(1000.));
        assert!(
            !core.staged(),
            "travel in either direction expires the edit"
        );
        assert_eq!(core.pending(), issued);
    }
}
