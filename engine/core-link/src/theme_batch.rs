//! A dynamic parse pass borrows one immutable plan. Keep its table for the
//! pass, but bind it only during the row setter, just as for a single parse.
use exact_kernel_style::style::theme::{self, typeface};
use exact_plan::{ArmsId, Plan};
use std::cell::RefCell;

/// How the table has a colour that follows a dial.
#[derive(Clone, Copy, Default, PartialEq)]
pub(super) enum Read {
    /// At the dial's default.
    #[default]
    Default,
    /// As a mark that tells which token it is, in one of two sets that share no colour.
    #[cfg(exact_dials)]
    Mark(bool),
}

struct Batch {
    plan: *const Plan,
    /// The tuple of modes the pass reads now, and the table of each it has read.
    now: (usize, Read),
    tables: Vec<((usize, Read), theme::Table)>,
    /// Whether the plan declares `accent-color`, once a role has asked.
    accents: Option<bool>,
    /// The arm of the first node with each binding, once a length has asked.
    arms: Option<Box<[Option<ArmsId>]>>,
}

thread_local! {
    static ACTIVE: RefCell<Option<Batch>> = const { RefCell::new(None) };
}

pub(crate) struct Guard(Option<Batch>);

impl Drop for Guard {
    fn drop(&mut self) {
        ACTIVE.replace(self.0.take());
    }
}

pub(crate) fn enter(plan: &Plan) -> Option<Guard> {
    // Admission can call back into another plan. The pointer is only compared
    // while this borrow is live, and is never dereferenced.
    let batch = || Batch {
        plan,
        now: Default::default(),
        tables: Vec::new(),
        accents: None,
        arms: None,
    };
    (!ACTIVE.with_borrow(|active| active.as_ref().is_some_and(|b| std::ptr::eq(b.plan, plan))))
        .then(|| Guard(ACTIVE.replace(Some(batch()))))
}

pub(crate) fn run(plan: &Plan, parse: &mut dyn FnMut()) {
    let _guard = enter(plan);
    parse();
}

pub(crate) fn bind(plan: &Plan) -> theme::ThemeScope {
    ACTIVE.with_borrow_mut(|active| {
        let Some(batch) = active.as_mut().filter(|b| std::ptr::eq(b.plan, plan)) else {
            return theme::bind(&plan_theme_table(plan, 0, Read::Default));
        };
        let now = batch.now;
        let known = batch.tables.iter().position(|(read, _)| *read == now);
        let at = known.unwrap_or_else(|| {
            let table = plan_theme_table(plan, now.0, now.1);
            batch.tables.push((now, table));
            batch.tables.len() - 1
        });
        theme::bind(&batch.tables[at].1)
    })
}

/// What `scan` says of the whole plan. Every colour of a pass asks, so a pass scans once.
pub(super) fn accents(plan: &Plan, scan: impl FnOnce() -> bool) -> bool {
    let of = |batch: &&mut Batch| std::ptr::eq(batch.plan, plan);
    let known = ACTIVE.with_borrow_mut(|active| active.as_mut().filter(of)?.accents);
    known.unwrap_or_else(|| {
        let found = scan();
        ACTIVE.with_borrow_mut(|active| {
            if let Some(batch) = active.as_mut().filter(of) {
                batch.accents = Some(found);
            }
        });
        found
    })
}

/// The arm of the first node with this binding. A pass over the plan reads every node once for all
/// its lengths; outside one, nothing would keep that index, so the lookup stops at the node.
pub(crate) fn binding_arm(plan: &Plan, index: usize) -> Option<ArmsId> {
    ACTIVE.with_borrow_mut(
        |active| match active.as_mut().filter(|b| std::ptr::eq(b.plan, plan)) {
            Some(batch) => {
                let arms = batch.arms.get_or_insert_with(|| binding_arms(plan));
                *arms.get(index)?
            }
            None => {
                let mut nodes = plan.nodes.iter();
                nodes
                    .find(|n| n.bindings.iter().any(|b| b.0 as usize == index))?
                    .arm
            }
        },
    )
}

#[cfg(test)]
thread_local! {
    /// How many times this thread has built an index of arms.
    static ARM_INDEX_BUILDS: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

fn binding_arms(plan: &Plan) -> Box<[Option<ArmsId>]> {
    #[cfg(test)]
    ARM_INDEX_BUILDS.set(ARM_INDEX_BUILDS.get() + 1);
    let mut first = vec![None; plan.bindings.len()];
    for node in plan.nodes.iter() {
        for id in node.bindings.iter() {
            if let Some(slot) = first.get_mut(id.0 as usize) {
                slot.get_or_insert(node.arm);
            }
        }
    }
    first.into_iter().map(Option::flatten).collect()
}

/// The tuple of modes that the pass over `plan` reads now, and how it reads a dial.
#[cfg(exact_dials)]
pub(super) fn now(plan: &Plan) -> (usize, Read) {
    ACTIVE.with_borrow(|active| {
        let batch = active.as_ref().filter(|b| std::ptr::eq(b.plan, plan));
        batch.map_or_else(Default::default, |batch| batch.now)
    })
}

/// Parse with each colour as `tuple` has it.
#[cfg(exact_theme_modes)]
pub(super) fn at<R>(plan: &Plan, tuple: usize, read: Read, parse: impl FnOnce() -> R) -> R {
    struct Restore;
    impl Drop for Restore {
        fn drop(&mut self) {
            ACTIVE.with_borrow_mut(|active| {
                if let Some(batch) = active {
                    batch.now = Default::default();
                }
            });
        }
    }
    let _guard = enter(plan);
    ACTIVE.with_borrow_mut(|active| active.as_mut().expect("the pass above").now = (tuple, read));
    let _restore = Restore;
    parse()
}

pub(super) fn stack_keys(plan: &Plan) -> impl Iterator<Item = (String, u16)> + '_ {
    plan.stacks.iter().enumerate().map(|(id, stack)| {
        let names = stack.members.iter().map(|m| {
            let member = plan.stack_member(m);
            match member.family {
                Some(f) => (true, plan.str(plan.familie(f).name)),
                None => (false, member.kind.name()),
            }
        });
        (typeface::family_key(names), id as u16)
    })
}

/// The theme as `tuple` of the design's modes has it. The first is the default.
fn plan_theme_table(
    plan: &Plan,
    tuple: usize,
    #[cfg_attr(not(exact_dials), allow(unused_variables))] read: Read,
) -> exact_kernel_style::style::theme::Table {
    #[cfg(test)]
    super::THEME_BUILDS.set(super::THEME_BUILDS.get() + 1);
    use exact_kernel_style::style::theme::{self, Kind};
    use std::borrow::Cow;
    let stacks: Vec<_> = stack_keys(plan).collect();
    let stack = |family: &str| {
        let key = typeface::family_key_of(family);
        stacks.iter().find(|(k, _)| *k == key).map(|(_, id)| *id)
    };
    let mut entries = Vec::new();
    #[cfg_attr(not(exact_dials), allow(unused_variables))]
    for (index, row) in plan.theme.iter().enumerate() {
        let Some(kind) = Kind::of(row.kind) else {
            continue;
        };
        let role = plan.str(row.role);
        if super::roles::role(role).is_some_and(super::roles::tint) {
            continue;
        }
        let varies = row.slices.len > 0;
        let raw = if varies {
            plan.str(plan.theme_slices[row.slices.start as usize + tuple].value)
        } else {
            plan.str(row.value)
        };
        let raw = exact_core_plan::platform_fallback(raw).unwrap_or(raw);
        let value = match kind {
            Kind::Type | Kind::Family => {
                typeface::entry(kind, raw, stack).map_or(Cow::Borrowed(raw), Cow::Owned)
            }
            #[cfg(exact_dials)]
            Kind::Color => {
                super::dials::read(plan, index, raw, read).map_or(Cow::Borrowed(raw), Cow::Owned)
            }
            _ => Cow::Borrowed(raw),
        };
        entries.push((plan.str(row.name), value, false, kind, varies));
        if kind == Kind::Color && !role.is_empty() {
            entries.push((role, Cow::Borrowed(raw), true, kind, varies));
        }
    }
    theme::kinded(
        entries
            .iter()
            .map(|(n, v, r, k, va)| (*n, v.as_ref(), *r, *k, *va)),
    )
}

#[cfg(test)]
#[test]
fn a_binding_has_the_same_arm_in_and_out_of_a_pass() {
    let mut plan = contract::compile(
        "component App:\n  state on = false\n  state items = [1, 2]\n  view:\n    column padding=4\n      if on:\n        text \"On\" width=10\n      else:\n        text \"Off\" width=20\n      for item in items key=item:\n        text `${item}` width=item\n",
    )
    .unwrap();
    // The first node with a binding decides its arm, and a decoded plan may share a range.
    let armed: Vec<_> = (0..plan.nodes.len())
        .filter(|&i| {
            let node = plan.nodes.get(i).unwrap();
            node.arm.is_some() && node.bindings.len > 0
        })
        .collect();
    let nodes = plan.nodes.to_mut();
    let unused = nodes[armed[1]].bindings;
    nodes[armed[1]].bindings = nodes[armed[0]].bindings;
    assert_ne!(nodes[armed[0]].arm, nodes[armed[1]].arm);
    let first = nodes[armed[0]].arm;
    let shared = nodes[armed[0]].bindings.iter().next().unwrap().0 as usize;
    let unused = unused.iter().next().unwrap().0 as usize;

    let indexes = || 0..plan.bindings.len() + 1;
    let arms = || -> Vec<_> { indexes().map(|i| binding_arm(&plan, i)).collect() };
    ARM_INDEX_BUILDS.set(0);
    let alone = arms();
    assert_eq!(alone[shared], first);
    assert_eq!(alone[unused], None);
    assert!(alone.iter().flatten().count() > 1);
    let other = contract::compile("component App:\n  view:\n    text \"Other\"\n").unwrap();
    run(&other, &mut || assert_eq!(arms(), alone));
    assert_eq!(ARM_INDEX_BUILDS.get(), 0);
    run(&plan, &mut || {
        assert_eq!(arms(), alone);
        assert_eq!(arms(), alone);
    });
    assert_eq!(ARM_INDEX_BUILDS.get(), 1);
}
