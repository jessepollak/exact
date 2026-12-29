//! Base themes extended via top-level `extends "<specifier>"` in `.forma`.
//!
//! Extended base themes are full designs (axes, dials, tokens, icons, params,
//! components, exports) merged base-first before the app design and before D11
//! package designs. Each base occupies its own line band below `packages::LINE`
//! so fold and check diagnostics resolve to the exact base file and line.

use crate::LowerError;
use contract_syntax::{DesignSource, Span};
use exact_forma as forma;
use std::collections::HashSet;

/// Where extended base lines start: below D11 package lines (`packages::LINE`).
pub(crate) const LINE: u32 = 1 << 27;
/// Each extended base design's band of lines.
const BAND: u32 = 1 << 20;

/// Extended base `band`'s `line` as the merged design numbers it.
pub fn banded(band: usize, line: u32) -> u32 {
    LINE + band as u32 * BAND + line
}

/// A merged design's line in an extended base's band: the base's index and
/// the line in its file.
pub(crate) fn band(line: u32) -> Option<(usize, u32)> {
    (LINE..super::packages::LINE)
        .contains(&line)
        .then(|| (((line - LINE) / BAND) as usize, (line - LINE) % BAND))
}

/// A merged design's line, where it was written in an extended base file.
pub(crate) fn span(sources: &[u32], line: u32, col: u32) -> Option<Span> {
    let (idx, real_line) = band(line)?;
    let source_id = sources.get(idx).copied()?;
    Some(Span::at(real_line, col, col, source_id))
}

/// `message` with each `line N` in an extended base's band restored to its
/// file line number.
pub fn unband(message: &str) -> String {
    let mut out = String::with_capacity(message.len());
    let mut rest = message;
    while let Some(at) = rest.find("line ") {
        let (head, tail) = rest.split_at(at + "line ".len());
        out.push_str(head);
        let end = tail
            .find(|c: char| !c.is_ascii_digit())
            .unwrap_or(tail.len());
        match tail[..end].parse::<u32>() {
            Ok(n) if (LINE..super::packages::LINE).contains(&n) => {
                out.push_str(&((n - LINE) % BAND).to_string());
            }
            _ => out.push_str(&tail[..end]),
        }
        rest = &tail[end..];
    }
    out.push_str(rest);
    out
}

fn shift_design(mut design: forma::Design, band_offset: u32) -> forma::Design {
    for a in &mut design.axes {
        a.name.line += band_offset;
    }
    for d in &mut design.dials {
        d.name.line += band_offset;
        d.value.line += band_offset;
    }
    let shift_token = |t: &mut forma::Token| {
        t.name.line += band_offset;
        t.value.line += band_offset;
        for w in &mut t.whens {
            w.line += band_offset;
            w.value.line += band_offset;
        }
    };
    for t in &mut design.tokens {
        shift_token(t);
    }
    for t in &mut design.icons {
        shift_token(t);
    }
    for t in &mut design.params {
        shift_token(t);
    }
    for c in &mut design.components {
        c.name.line += band_offset;
        for p in &mut c.params {
            p.name.line += band_offset;
            p.value.line += band_offset;
        }
    }
    if let Some(exports) = &mut design.exports {
        for e in exports {
            e.line += band_offset;
        }
    }
    design
}

/// Overlay `child` onto `base`: child replaces any base item of the same name
/// whole, while keeping intra-file duplicates intact for `exact-forma` to
/// catch.
fn overlay(base: &mut forma::Design, child: forma::Design) {
    if !child.name.is_empty() {
        base.name = child.name;
    }
    if !child.axes.is_empty() {
        let names: HashSet<&str> = child.axes.iter().map(|a| a.name.value.as_str()).collect();
        base.axes.retain(|a| !names.contains(a.name.value.as_str()));
        base.axes.extend(child.axes);
    }
    if !child.dials.is_empty() {
        let names: HashSet<&str> = child.dials.iter().map(|d| d.name.value.as_str()).collect();
        base.dials
            .retain(|d| !names.contains(d.name.value.as_str()));
        base.dials.extend(child.dials);
    }
    if !child.tokens.is_empty() {
        let names: HashSet<&str> = child.tokens.iter().map(|t| t.name.value.as_str()).collect();
        base.tokens
            .retain(|t| !names.contains(t.name.value.as_str()));
        base.tokens.extend(child.tokens);
    }
    if !child.icons.is_empty() {
        let names: HashSet<&str> = child.icons.iter().map(|t| t.name.value.as_str()).collect();
        base.icons
            .retain(|t| !names.contains(t.name.value.as_str()));
        base.icons.extend(child.icons);
    }
    if !child.params.is_empty() {
        let names: HashSet<&str> = child.params.iter().map(|t| t.name.value.as_str()).collect();
        base.params
            .retain(|t| !names.contains(t.name.value.as_str()));
        base.params.extend(child.params);
    }
    if !child.components.is_empty() {
        let names: HashSet<&str> = child
            .components
            .iter()
            .map(|c| c.name.value.as_str())
            .collect();
        base.components
            .retain(|c| !names.contains(c.name.value.as_str()));
        base.components.extend(child.components);
    }
    if let Some(exports) = child.exports {
        base.exports = Some(exports);
    }
    base.extends = None;
}

/// Merge `bases` (base-first: rootmost to direct parent) under `app`.
pub(crate) fn merge(
    app: Option<forma::Design>,
    bases: &[DesignSource],
) -> (Option<forma::Design>, Vec<LowerError>) {
    if bases.is_empty() {
        return (app, Vec::new());
    }
    let Some(app) = app else {
        return (None, Vec::new());
    };
    let max_bases = (super::packages::LINE - LINE) / BAND;
    let mut refused = Vec::new();
    let mut merged = forma::Design::default();
    for (k, source) in bases.iter().enumerate() {
        let refuse = |id: &'static str, line: u32, col: u32, message: String| LowerError {
            id,
            message,
            span: Span::at(line, col, col, source.source_id),
        };
        if k as u32 >= max_bases || source.text.lines().count() as u32 >= BAND {
            refused.push(refuse(
                "forma-extends",
                1,
                1,
                format!(
                    "extended design `{}`: an app extends at most {max_bases} base designs of at most {} lines each",
                    source.path,
                    BAND - 1
                ),
            ));
            continue;
        }
        match forma::parse(&source.text) {
            Ok(parsed) => {
                let band_offset = banded(k, 0);
                overlay(&mut merged, shift_design(parsed, band_offset));
            }
            Err(all) => {
                refused.extend(
                    all.into_iter()
                        .map(|d| refuse(d.id, d.line, d.col, d.message)),
                );
            }
        }
    }
    overlay(&mut merged, app);
    (Some(merged), refused)
}

/// Merge `bases` under `app`, returning banded `exact_forma::Diagnostic`s on
/// base parse failures (used by `try_folding` and CLI folding paths).
pub(crate) fn merge_for_fold(
    app: forma::Design,
    bases: &[DesignSource],
) -> Result<forma::Design, Vec<forma::Diagnostic>> {
    if bases.is_empty() {
        return Ok(app);
    }
    let max_bases = (super::packages::LINE - LINE) / BAND;
    let mut errors = Vec::new();
    let mut merged = forma::Design::default();
    for (k, source) in bases.iter().enumerate() {
        let band_offset = banded(k, 0);
        if k as u32 >= max_bases || source.text.lines().count() as u32 >= BAND {
            errors.push(forma::Diagnostic {
                id: "forma-extends",
                message: format!(
                    "extended design `{}`: an app extends at most {max_bases} base designs of at most {} lines each",
                    source.path,
                    BAND - 1
                ),
                line: 1,
                col: 1,
            });
            continue;
        }
        match forma::parse(&source.text) {
            Ok(parsed) => overlay(&mut merged, shift_design(parsed, band_offset)),
            Err(all) => {
                for mut d in all {
                    d.line += band_offset;
                    errors.push(d);
                }
            }
        }
    }
    if !errors.is_empty() {
        return Err(errors);
    }
    overlay(&mut merged, app);
    Ok(merged)
}
