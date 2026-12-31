//! `wakelock`, which a browser grants to a page that is shown (LLP 1172.008.001 D2).

use crate::{plan::Plan, projection::props::has_prop, scroll_start::BoxScript};
use exact_kernel_style::PropId;

pub(crate) const ATTRIBUTE: &str = "data-exact-wakelock";

pub(crate) const SCRIPT: BoxScript = BoxScript {
    attribute: ATTRIBUTE,
    source: include_str!("wake-lock.js"),
    holds: |plan: &Plan, site, _| has_prop(plan, site, PropId::Wakelock),
    // The script always watches the page, because a hidden box can hold the first request.
    added: "",
    ended: "document.removeEventListener('visibilitychange',settle);removeEventListener('resize',settle);root.removeEventListener('toggle',settle,true);changes.disconnect();ended=true;settle();",
};

#[cfg(test)]
mod tests;
