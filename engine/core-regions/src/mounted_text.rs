//! Which arms and nodes hold nothing but text, answered for all of them by one pass over the plan.
use alloc::{vec, vec::Vec};
use exact_plan::{ArmsId, NodesId, NodesRow, Plan};

/// Nodes come first, then arms.
pub struct MountedText {
    other: Vec<bool>,
    nodes: usize,
}

impl MountedText {
    /// `is_text` classifies only the nodes an arm mounts at its root.
    pub fn new(p: &Plan, is_text: impl Fn(&NodesRow) -> bool) -> Self {
        let roots = p.nodes.iter().filter(|n| n.parent.is_none() && !is_text(n));
        let other = roots.filter_map(|n| host(p, None, n.arm)).collect();
        Self::spread(p, other, mounts(p))
    }

    /// `is_text` classifies every node, so static descendants count too.
    pub fn subtrees(p: &Plan, is_text: impl Fn(&NodesRow) -> bool) -> Self {
        let (mut other, mut edges) = (Vec::new(), mounts(p));
        for (i, n) in p.nodes.iter().enumerate() {
            edges.extend(host(p, n.parent, n.arm).map(|to| (i, to)));
            if !is_text(&n) {
                other.push(i);
            }
        }
        Self::spread(p, other, edges)
    }

    fn spread(p: &Plan, mut pending: Vec<usize>, mut edges: Vec<(usize, usize)>) -> Self {
        let nodes = p.nodes.len();
        let mut other = vec![false; nodes + p.arms.len()];
        edges.sort_unstable();
        while let Some(at) = pending.pop() {
            let Some(seen @ false) = other.get_mut(at) else {
                continue;
            };
            *seen = true;
            let from = edges.partition_point(|e| e.0 < at);
            let up = edges[from..].iter().take_while(|e| e.0 == at);
            pending.extend(up.map(|e| e.1));
        }
        Self { other, nodes }
    }

    /// Whether everything `arms` mount, through nested regions, components and slots, is text.
    pub fn only(&self, arms: impl IntoIterator<Item = ArmsId>) -> bool {
        arms.into_iter()
            .all(|arm| self.other.get(self.nodes + arm.0 as usize) != Some(&true))
    }

    /// Whether `id` and everything below it is text. Needs [`Self::subtrees`].
    pub fn subtree(&self, id: NodesId) -> bool {
        self.other.get(id.0 as usize) == Some(&false)
    }
}

fn host(p: &Plan, parent: Option<NodesId>, arm: Option<ArmsId>) -> Option<usize> {
    parent
        .map(|id| id.0 as usize)
        .or_else(|| arm.map(|arm| p.nodes.len() + arm.0 as usize))
}

/// `(mounted arm, node or arm that mounts it)`.
fn mounts(p: &Plan) -> Vec<(usize, usize)> {
    let id = |arm: ArmsId| p.nodes.len() + arm.0 as usize;
    let mut edges = Vec::new();
    for r in &p.regions {
        if let Some(to) = host(p, r.parent, r.arm) {
            edges.extend(r.arms.iter().map(|arm| (id(arm), to)));
        }
    }
    for u in &p.component_uses {
        if let Some(to) = host(p, u.parent, u.arm) {
            edges.push((id(p.component_def(u.def).arm), to));
        }
    }
    for s in &p.component_slots {
        if let Some(to) = host(p, s.parent, s.arm) {
            edges.extend(slot_fills(p, s.def).map(|arm| (id(arm), to)));
        }
    }
    edges
}

/// Every arm a use of `def` passes to its slots.
pub fn slot_fills(p: &Plan, def: exact_plan::ComponentDefsId) -> impl Iterator<Item = ArmsId> + '_ {
    p.component_use_frames
        .iter()
        .filter_map(move |f| f.slot_arm.filter(|_| p.component_use(f.use_id).def == def))
}
