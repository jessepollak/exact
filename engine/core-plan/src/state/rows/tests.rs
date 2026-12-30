use super::*;

#[test]
fn panel_sites_resolve_whole_keys_in_the_patched_order_without_allocating() {
    let mut rows = Rows {
        path: "/1".into(),
        ..Rows::default()
    };
    let key = "é:/";
    rows.at.insert(key.into(), 0);
    let site = format!("{}/2", rows.address(key));
    let mut patch = Patch::default();
    let calls = crate::state::work_tests::allocations(|| {
        assert_eq!(rows.panel_owner(&patch, &site), Some(key));
    });
    assert_eq!(calls, 0);
    for invalid in ["/1:04:é://2", "/1:+4:é://2", "/1:1:é://2", "/1:4:é:/"] {
        assert_eq!(rows.panel_owner(&patch, invalid), None, "{invalid}");
    }
    patch.order = Some(vec!["new".into()]);
    assert_eq!(rows.panel_owner(&patch, &site), None);
    assert_eq!(rows.panel_owner(&patch, "/1:3:new/2"), Some("new"));
}

impl Rows {
    /// The nested regions the occurrences keep, with a placed parent, at every depth.
    pub fn nested_placed(&self) -> usize {
        let placed = |k: &Kept| {
            k.nested
                .iter()
                .map(|n| usize::from(n.parent.is_some()) + n.rows.nested_placed())
                .sum::<usize>()
        };
        self.kept.iter().map(placed).sum()
    }
    /// The region's charge, and the limit it is checked against.
    pub fn charge_and_limit(&mut self) -> (usize, &mut usize) {
        (self.bytes, &mut self.limit)
    }
    /// Seed: check each replacement against the limit as it is rendered.
    pub fn seed_eager(&mut self) {
        self.eager = true;
    }
    /// Seed: stage the readers and the order again inside install, after the commit.
    pub fn seed_stage_late(&mut self) {
        self.stage_late = true;
    }
    /// Seed: stage instances by copying every index node.
    pub fn seed_copy_live(&mut self) {
        self.copy_live = true;
    }
    /// Seed: every occurrence reads `cell`.
    pub fn seed_reader(&mut self, cell: usize) {
        for kept in &self.kept {
            self.readers.add(cell, &kept.identity);
        }
    }
}

pub(super) fn installed_rows(s: &crate::Session) -> (&Rows, &Instances<Value>) {
    let region = s.state.as_ref().unwrap().region.as_ref().unwrap();
    let kept = region.rows.as_ref().unwrap().1.as_ref();
    (kept.downcast_ref::<Rows>().unwrap(), &region.live)
}

#[test]
fn burst_trim_releases_row_capacity_and_keeps_subscriptions() {
    let plan = contract::compile(
        r#"component App:
  state items: number[] = [0, 1, 2, 3]
  state selected = 0
  action replace(next: number[]):
    items = next
  action select:
    selected = 2
  view:
    column:
      for i in items key=i:
        text (selected == i ? "yes" : "no")
"#,
    )
    .unwrap();
    let mut s = crate::boot(&plan, 1, Default::default()).unwrap();
    for len in [320, 4] {
        let items = Value::list((0..len).map(|i| Value::Number(i as f64)).collect());
        s.action(ActionsId(0), &[items]).unwrap();
        let rows = installed_rows(&s).0;
        assert_eq!(rows.kept.len(), len);
        for (index, row) in rows.kept.iter().enumerate() {
            assert_eq!(rows.position(&row.identity), index);
            assert_eq!(row.item.as_number(), Some(index as f64));
        }
        assert!(
            rows.kept.capacity() <= 2 * len,
            "capacity {}",
            rows.kept.capacity()
        );
        assert_eq!(rows.readers.count(1), len);
    }
    let rows = installed_rows(&s).0;
    let reads = |i: usize| -> &BTreeSet<usize> { &rows.kept[i].reads };
    assert!(core::ptr::eq(reads(0), reads(1)));
    let slot = rows.kept[2].slots[0];
    s.action(ActionsId(1), &[]).unwrap();
    assert_eq!(s.reader().get(slot).unwrap().text, "yes");
}

#[test]
fn mounting_keyed_rows_leaves_unrelated_action_pages_cold() {
    let mut p = contract::compile(
        r#"component App:
  state items = ["a", "b"]
  action swap:
    items = ["b", "a"]
  view:
    column:
      for item in items key=item:
        text item
"#,
    )
    .unwrap();
    let body = p.code(p.actions[0].body).to_vec();
    p.code.to_mut().resize(64 * 1024, 0);
    p.actions[0].body.offset = p.code_len() as u32;
    p.code.to_mut().extend(body);
    p.code.to_mut().resize(80 * 1024, 0);
    let mut admitted = Admitted::<true, { u32::MAX }>::new(&p, crate::tests::DYNAMIC).unwrap();
    // Reopen the same bytes with a cold page cache to isolate mount from admission.
    let cold = Plan::decode_admitted::<{ exact_plan::table_id::ALL_MASK }>(&p.encode()).unwrap();
    assert!(cold.is_code_paged());
    admitted.plan = crate::PlanRef::new(cold);
    let session = admitted.boot(1, Default::default(), "/", 0.).unwrap();
    assert_eq!(installed_rows(&session).0.kept.len(), 2);
    assert_eq!(admitted.plan().code_cache_pages(), 1);
}

#[test]
fn placing_rows_reuses_the_reserved_slots() {
    let plan = contract::compile(
        r#"component App:
  state ids = [1,2,3]
  view:
    column:
      for i in ids key=i:
        text i.toString()
"#,
    )
    .unwrap();
    let mut s = crate::boot(&plan, 1, Default::default()).unwrap();
    let region = s.state.as_mut().unwrap().region.as_mut().unwrap();
    let rows = rows_mut(region.rows.as_mut().unwrap().1.as_mut());
    let parent = region.position.parent;
    let ids: Vec<_> = rows.kept.iter().map(|k| k.slots[0]).collect();
    assert_eq!(ids.len(), 3);
    s.core
        .turn(|turn| {
            let count = crate::state::work_tests::allocations(|| rows.placed(turn, parent));
            assert_eq!(count, 0);
            assert!(rows.kept.iter().zip(&ids).all(|(k, id)| k.slots == [*id]));
            Ok(())
        })
        .unwrap();
}

#[cfg(exact_positions)]
#[test]
fn replacing_moving_rows_retires_their_positions() {
    use exact_scene::{flag, Item, Node, Producer, Tables};
    let source = r#"type Settings = {
  shift: number,
}
component App:
  resource config = read() as shape Settings
  state t = 0
  state count = 3
  action move:
    t = t + 1
  action shrink:
    count = 1
    t = 7
  view:
    column:
      for i in range(count) key=i:
        box width=8 height=8 background-color="red" translate=`${t * (i + 1) + config.shift}px`
"#;
    let plan = contract::compile(source).unwrap();
    for design in [true, false] {
        let mut s = crate::boot(&plan, 1, Default::default()).unwrap();
        let rows = installed_rows(&s).0;
        let slot = rows.kept[0].slots[0];
        let reads = rows.kept[0].reads.clone();
        let mut tables = Tables::default();
        for row in &rows.kept {
            let node = row.slots[0].slot + 1;
            tables.roots.push(node);
            tables.items.push(Item {
                node: Node {
                    node,
                    flags: flag::FOCUSABLE,
                    ..Node::default()
                },
                children: vec![],
            });
        }
        let mut producer = Producer::new(1, 1).unwrap();
        producer.walked(tables).unwrap();
        s.mount_positions(producer.snapshot()).unwrap();
        s.action(ActionsId(0), &[]).unwrap();
        assert_eq!(s.core.position(slot), Some([1., 0.]));
        if design {
            let edited = contract::compile(&source.replace("t * (i + 1)", "t + 5")).unwrap();
            let roots = &[SlotId::initial(0)];
            assert!(s
                .replace_design_plan(crate::PlanRef::new(edited), crate::DYNAMIC, roots)
                .is_err());
            assert_eq!(s.core.position(slot), Some([1., 0.]));
            s.replace_design_plan(crate::PlanRef::new(plan.clone()), crate::DYNAMIC, roots)
                .unwrap();
            assert_eq!(installed_rows(&s).0.kept[0].reads, reads);
        } else {
            s.state.as_mut().unwrap().force_whole = true;
            s.action(ActionsId(1), &[]).unwrap();
            assert_eq!(installed_rows(&s).0.kept.len(), 1);
        }
        assert_eq!(s.core.position(slot), None, "design={design}");
        assert!(installed_rows(&s).0.column.is_none());
        let row = s.reader().get(slot).unwrap();
        let declaration = s.node_site(slot).unwrap().0;
        let paint = s.style_reader().paint(declaration, &row, [0.; 2]).unwrap();
        assert_eq!(paint.translate, Some([if design { 1. } else { 7. }, 0.]));
    }
}

/// Appending outer rows while a kept window waits renders the appended rows alone, and
/// the kept windows still refuse before them.
#[test]
fn appended_rows_keep_the_windows_before_them() {
    use crate::{ActionError, Constraints};
    use exact_core_eval::ReadSite;
    use exact_plan::ActionsId;
    let p = contract::compile(
        r#"component App
  state groups = [1, 2]
  state label = "old"
  state broken = false
  action grow
    groups = [1, 2, 3]
    label = "new"
  action prepend
    groups = [3, 1, 2]
    label = "new"
  action fail
    groups = [1, 2, 4]
    broken = true
  view
    column position="relative"
      for group in groups key=group
        column position="relative"
          list listStyle="none" virtualized=true estimated-item-height=24 height=96 width=120 testId=`port-${group}`
            for i in range(32) key=(i / ((broken && group == 2) ? 0 : 1))
              text label testId=`label-${group}-${i}` height=24
          column testId=`eager-${group}`
            for j in [5] key=(j / (group == 4 ? 0 : 1))
              view height=1
"#,
    )
    .unwrap();
    let drain = |s: &mut crate::Session| {
        while let Some(revision) = s.take_revision() {
            s.acknowledge(revision.epoch).unwrap();
        }
    };
    let boot = || {
        let mut s = crate::boot(&p, 1, Constraints::new(120 * 64, 400 * 64)).unwrap();
        drain(&mut s);
        s
    };
    let works = [0, 1].map(|action| {
        let mut s = boot();
        let kept = s.target("port-1").unwrap();
        let before = s.core().table_work().read().rows_rendered;
        s.action(ActionsId(action), &[]).unwrap();
        let work = s.core().table_work().read().rows_rendered - before;
        drain(&mut s);
        assert_eq!(s.target("port-1"), Some(kept));
        for group in 1..=3 {
            let row = s.target(&format!("label-{group}-0")).unwrap();
            assert_eq!(s.reader().get(row).unwrap().text, "new");
        }
        work
    });
    if cfg!(debug_assertions) {
        // Prepending also renders the two kept rows.
        assert_eq!(works[1] - works[0], 2);
    }
    let list = (0..p.regions.len())
        .find(|&i| {
            (p.regions.get(i).and_then(|r| r.parent))
                .is_some_and(|parent| crate::lists::enabled(&p, parent))
        })
        .unwrap() as u32;
    let mut s = boot();
    let epoch = s.reader().epoch();
    let refused = s.action(ActionsId(2), &[]).unwrap_err();
    assert!(
        matches!(refused, ActionError::Trap(Trap::Reader {
            site: ReadSite::Region(region), ..
        }) if region == list),
        "{refused:?}"
    );
    assert_eq!(s.reader().epoch(), epoch);
    assert!(s.take_revision().is_none());
}

/// A kept row's nested region can remove the row's last node before the appended rows render.
#[test]
fn appended_rows_follow_a_kept_row_that_loses_its_last_node() {
    use crate::Constraints;
    use exact_plan::ActionsId;
    let works = ["text \"head\" height=24", ""].map(|head| {
        let source = r#"component App
  state groups = [1, 2]
  state label = "old"
  state shown = true
  action grow
    groups = [1, 2, 3]
    label = "new"
    shown = false
  view
    column position="relative"
      for group in groups key=group
        column position="relative"
          list listStyle="none" virtualized=true estimated-item-height=24 height=96 width=120 testId=`port-${group}`
            for i in range(32) key=i
              text label testId=`label-${group}-${i}` height=24
          column position="relative"
            for j in [1] key=j
              column
                HEAD
                if shown
                  text "first" testId=`first-${group}` height=24
                if shown
                  text "last" testId=`last-${group}` height=24
"#
        .replace("HEAD", head);
        let p = contract::compile(&source).unwrap();
        let mut s = crate::boot(&p, 1, Constraints::new(120 * 64, 400 * 64)).unwrap();
        let drain = |s: &mut crate::Session| {
            while let Some(revision) = s.take_revision() {
                s.acknowledge(revision.epoch).unwrap();
            }
        };
        drain(&mut s);
        let kept = s.target("port-2").unwrap();
        assert!(s.target("last-2").is_some());
        let before = s.core().table_work().read().rows_rendered;
        s.action(ActionsId(0), &[]).unwrap();
        let work = s.core().table_work().read().rows_rendered - before;
        drain(&mut s);
        assert_eq!(s.target("port-2"), Some(kept));
        for group in 1..=3 {
            let row = s.target(&format!("label-{group}-0")).unwrap();
            assert_eq!(s.reader().get(row).unwrap().text, "new");
            assert!(s.target(&format!("first-{group}")).is_none());
            assert!(s.target(&format!("last-{group}")).is_none());
        }
        work
    });
    if cfg!(debug_assertions) {
        // An emptied tail has no last node, so the two kept rows render as well.
        assert_eq!(works[1] - works[0], 2);
    }
}

/// Finding where the kept rows end does not walk a large collection that closes them.
#[test]
fn appended_rows_select_the_end_of_a_large_kept_collection() {
    use crate::Constraints;
    use exact_plan::ActionsId;
    let p = contract::compile(
        r#"component App
  state groups = [1, 2]
  state label = "old"
  action grow
    groups = [1, 2, 3]
    label = "new"
  view
    column position="relative"
      for group in groups key=group
        column position="relative"
          list listStyle="none" virtualized=true estimated-item-height=24 height=96 width=120 testId=`port-${group}`
            for i in range(32) key=i
              text label testId=`label-${group}-${i}` height=24
          column testId=`tail-${group}`
            for j in range(group == 2 ? 2000 : 1) key=j
              view height=1
"#,
    )
    .unwrap();
    let mut s = crate::boot(&p, 1, Constraints::new(120 * 64, 400 * 64)).unwrap();
    while let Some(revision) = s.take_revision() {
        s.acknowledge(revision.epoch).unwrap();
    }
    let tail = s.target("tail-2").unwrap();
    let order = |s: &crate::Session| s.core().collection(tail).unwrap().order().counters();
    assert_eq!(s.core().collection(tail).unwrap().order().len(), 2000);
    let before = order(&s).tree_steps;
    s.action(ActionsId(0), &[]).unwrap();
    let steps = order(&s).tree_steps - before;
    assert!(s.target("tail-3").is_some());
    assert!(steps <= 16, "{steps} tree steps");
}
