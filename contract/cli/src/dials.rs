//! The dials of the app's design that `dial` and `setDial` name (LLP 1172.020 E3).

use crate::CompileError;
use contract_syntax::scope::{dial_word, expand_dials, Dials, Kind, RuntimeDial, Scope};
use contract_syntax::{Action, Binding, Component, File, Span};

/// Whether a source can use one of the words.
pub(crate) fn named(texts: &[std::sync::Arc<str>]) -> bool {
    texts
        .iter()
        .any(|t| t.contains("dial(") || t.contains("setDial("))
}

/// Whether `design` has a run-time dial, which `dial(…)` reads in a file that
/// declares no `dial`.
pub(crate) fn runtime(design: Option<&str>) -> bool {
    design
        .filter(|text| text.contains("runtime"))
        .and_then(|text| exact_forma::parse(text).ok())
        .is_some_and(|design| design.dials.iter().any(|d| d.runtime))
}

/// [`runtime`] including extended base designs (`extends "<specifier>"`).
pub(crate) fn runtime_with_extends(
    design: Option<&str>,
    extends: &[contract_syntax::DesignSource],
) -> bool {
    runtime(design) || extends.iter().any(|b| runtime(Some(b.text.as_str())))
}

/// Rewrite `dial` and `setDial` in the merged `file`, and give its root the
/// state of each run-time dial of the design. `words` is [`named`]'s answer.
pub(crate) fn expand(
    file: &mut File,
    scopes: &[Scope],
    words: bool,
) -> Result<(), Vec<CompileError>> {
    let design = file.design.as_ref();
    let runtime = design.is_some_and(|d| d.text.contains("runtime"))
        || file
            .design_extends
            .iter()
            .any(|b| b.text.contains("runtime"));
    if !runtime && !words {
        return Ok(());
    }
    let word = || "dial".to_owned();
    let has = |name| {
        file.fns.iter().any(|f| f.name == name) || file.shapes.iter().any(|s| s.name == name)
    };
    let declared = has("dial");
    // A program of one file has no names in its scope.
    let one = (scopes.len() == 1 && declared).then(word);
    let mut dials = Dials {
        own: scopes
            .iter()
            .map(|s| one.clone().or(s.names.get(&(Kind::Call, word())).cloned()))
            .collect(),
        declared,
        set_declared: has("setDial"),
        ..Dials::default()
    };
    if let Some(design) = design {
        let merged = exact_forma::parse(&design.text)
            .and_then(|d| contract_lower::fold_extended_designs(d, &file.design_extends));
        match merged {
            Err(_) => dials.unreadable = true,
            Ok(parsed) => {
                for d in &parsed.dials {
                    let name = d.name.value.clone();
                    let (line, source_id) = match contract_lower::extends_line(d.name.line) {
                        Some((band, line)) => (
                            line,
                            file.design_extends
                                .get(band)
                                .map_or(design.source_id, |b| b.source_id),
                        ),
                        None => (d.name.line, design.source_id),
                    };
                    if !d.runtime {
                        dials.fixed.push(name);
                    } else if let Some(line_info) = d.while_running() {
                        dials.runtime.push(RuntimeDial {
                            name,
                            initial: line_info.initial,
                            low: line_info.low,
                            high: line_info.high,
                            step: line_info.step,
                            persist: d.persist,
                            span: Span::at(line, d.name.col, d.name.col, source_id),
                        });
                    } else {
                        dials.unreadable = true;
                    }
                }
            }
        }
    }
    expand_dials(file, dials).map_err(|all| all.into_iter().map(CompileError::from).collect())
}

/// Give a preview's root what the app's `root` declares for its dials.
pub(crate) fn preview(
    root: &Component,
    states: &mut Vec<Binding>,
    derives: &mut Vec<Binding>,
    actions: &mut Vec<Action>,
    provides: &mut Vec<Binding>,
) {
    let of = |b: &&Binding| dial_word(&b.name);
    states.extend(root.states.iter().filter(of).cloned());
    derives.extend(root.derives.iter().filter(of).cloned());
    actions.extend(root.actions.iter().filter(|a| dial_word(&a.name)).cloned());
    provides.extend(root.provides.iter().filter(of).cloned());
}

/// The plan records which dials need the host. Only the source map can locate them.
pub(crate) fn refusals(
    plan: &exact_plan::Plan,
    host: &str,
    map: Option<&crate::SourceMap>,
) -> Vec<CompileError> {
    if matches!(
        host,
        "web" | "linux" | "android" | "windows" | "ios" | "macos"
    ) || plan.dials.is_empty()
    {
        return Vec::new();
    }
    let design = map.and_then(|map| {
        let sources = map.parts().1;
        let id = sources.app_design_source.unwrap_or_default();
        let parsed = exact_forma::parse(sources.texts.get(id)?).ok()?;
        Some((id, parsed))
    });
    let line = |name: &str| {
        let (id, design) = design.as_ref()?;
        let name = &design.dials.iter().find(|d| d.name.value == name)?.name;
        Some(Span::at(name.line, name.col, name.col, *id as _))
    };
    let refusal = |dial: exact_plan::DialsRow| {
        let name = plan.str(dial.name);
        CompileError::from(contract_lower::LowerError {
            id: "forma-dial-target",
            span: line(name).unwrap_or_default(),
            message: format!("`{name}` changes while the app runs, which {host} does not show yet. Remove `runtime` and `setDial`"),
        })
    };
    plan.dials.iter().cloned().map(refusal).collect()
}
