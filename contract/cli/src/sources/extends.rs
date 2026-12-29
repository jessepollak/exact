//! Recursive resolution of top-level `extends "<specifier>"` in `.forma` designs.
//!
//! Resolves base designs in base-first order (rootmost base to direct parent),
//! detects cycles with the full chain in the error message, and records every
//! extended `.forma` file and consulted `package.json` on `Sources` so watchers
//! and incremental builds track them.

use super::{digest, Sources};
use crate::cx::CompileCx;
use crate::resolve::{resolve_forma_extends, Origin};
use crate::CompileError;
use contract_syntax::{DesignSource, Span};
use std::path::{Path, PathBuf};

const MAX_DEPTH: usize = 64;

fn read_text(
    cx: &mut CompileCx<'_>,
    key: &Path,
    origin: &Origin,
    app_root: &Path,
) -> Result<String, std::io::Error> {
    if let Some(overlay) = cx.design_text(key) {
        return Ok(overlay);
    }
    if let Some(policy) = cx.policy.as_mut() {
        let root = match origin {
            Origin::Package { root, .. } => root.clone(),
            _ => policy.root.clone(),
        };
        return crate::resolve::read_under_in(Some(policy), &root, key);
    }
    let _ = app_root;
    std::fs::read_to_string(key)
}

fn home_of(key: &Path, origin: &Origin, app_root: &Path) -> String {
    if let Some(home) = super::home(key, origin, app_root) {
        return home;
    }
    if let Origin::Package { name, root, .. } = origin {
        let rel = key
            .strip_prefix(root)
            .ok()
            .map(|p| p.to_string_lossy().replace('\\', "/"))
            .unwrap_or_else(|| {
                key.file_name()
                    .map_or_else(String::new, |n| n.to_string_lossy().into_owned())
            });
        return format!("{name}/{rel}");
    }
    let app_dir = app_root
        .canonicalize()
        .unwrap_or_else(|_| app_root.to_path_buf());
    key.strip_prefix(&app_dir)
        .ok()
        .map(|p| p.to_string_lossy().replace('\\', "/"))
        .unwrap_or_else(|| key.display().to_string())
}

fn label_of(path: &Path, app_root: &Path) -> String {
    let app_dir = app_root
        .canonicalize()
        .unwrap_or_else(|_| app_root.to_path_buf());
    path.strip_prefix(&app_dir)
        .ok()
        .map(|p| p.to_string_lossy().replace('\\', "/"))
        .unwrap_or_else(|| {
            path.file_name().map_or_else(
                || path.display().to_string(),
                |n| n.to_string_lossy().into_owned(),
            )
        })
}

/// Resolve the `extends` chain starting from the app's design (`app_design`),
/// returning base designs ordered base-first (rootmost to direct parent).
pub(super) fn load_chain(
    cx: &mut CompileCx<'_>,
    app_design: &DesignSource,
    app_root: &Path,
    sources: &mut Sources,
    bindable: bool,
) -> Result<Vec<DesignSource>, CompileError> {
    let Ok(parsed) = exact_forma::parse(&app_design.text) else {
        return Ok(Vec::new());
    };
    let Some(ext) = parsed.extends else {
        return Ok(Vec::new());
    };
    let app_path = PathBuf::from(&app_design.path);
    let app_key = app_path.canonicalize().unwrap_or_else(|_| app_path.clone());
    let mut visiting = vec![(app_key, label_of(&app_path, app_root))];
    let mut out = Vec::new();
    walk(
        cx,
        &app_path,
        &Origin::App,
        app_design.source_id,
        &ext,
        app_root,
        sources,
        bindable,
        &mut visiting,
        &mut out,
    )?;
    Ok(out)
}

#[allow(clippy::too_many_arguments)]
fn walk(
    cx: &mut CompileCx<'_>,
    from_path: &Path,
    from_origin: &Origin,
    from_source_id: u32,
    ext: &exact_forma::At<String>,
    app_root: &Path,
    sources: &mut Sources,
    bindable: bool,
    visiting: &mut Vec<(PathBuf, String)>,
    out: &mut Vec<DesignSource>,
) -> Result<(), CompileError> {
    let span = Span::at(ext.line, ext.col, ext.col, from_source_id);
    if visiting.len() > MAX_DEPTH {
        return Err(CompileError {
            pass: "use",
            id: "forma-extends-depth".into(),
            message: format!("design `extends` chain exceeds {MAX_DEPTH} levels"),
            span,
            file: Some(from_path.to_path_buf().into()),
            related: Box::new([]),
        });
    }
    let mut consulted = Vec::new();
    let resolved = resolve_forma_extends(
        cx.policy.as_mut(),
        &ext.value,
        from_path,
        from_origin,
        app_root,
        &mut consulted,
    );
    for c in consulted {
        if !sources.consulted.contains(&c) {
            sources.consulted.push(c);
        }
    }
    let resolved = resolved.map_err(|(id, message)| CompileError {
        pass: "use",
        id: id.into(),
        message,
        span,
        file: Some(from_path.to_path_buf().into()),
        related: Box::new([]),
    })?;
    if let Some(pos) = visiting.iter().position(|(k, _)| k == &resolved.key) {
        let mut chain: Vec<String> = visiting[pos..].iter().map(|(_, l)| l.clone()).collect();
        chain.push(visiting[pos].1.clone());
        return Err(CompileError {
            pass: "use",
            id: "forma-extends-cycle".into(),
            message: format!("design `extends` cycle: {}", chain.join(" -> ")),
            span,
            file: Some(from_path.to_path_buf().into()),
            related: Box::new([]),
        });
    }
    let text =
        read_text(cx, &resolved.key, &resolved.origin, app_root).map_err(|e| CompileError {
            pass: "use",
            id: "forma-extends-unreadable".into(),
            message: format!("extended design `{}`: {e}", resolved.key.display()),
            span,
            file: Some(from_path.to_path_buf().into()),
            related: Box::new([]),
        })?;
    let home = home_of(&resolved.key, &resolved.origin, app_root);
    let source_id = sources.paths.len() as u32;
    sources.paths.push(resolved.key.clone());
    sources.origins.push(resolved.origin.clone());
    sources.digests.push(digest(&text));
    sources.texts.push(text.as_str().into());
    sources.homes.resize(sources.paths.len(), None);
    *sources
        .homes
        .last_mut()
        .expect("extended design is a source") = Some(home.clone());
    sources.extended_design_paths.insert(resolved.key.clone());

    let (package, root) = match &resolved.origin {
        Origin::Package { name, root, .. } => {
            (Some(name.clone()), Some(root.display().to_string()))
        }
        _ => (None, resolved.key.parent().map(|p| p.display().to_string())),
    };

    if let Ok(parsed) = exact_forma::parse(&text) {
        if let Some(parent_ext) = parsed.extends {
            let label = label_of(&resolved.key, app_root);
            visiting.push((resolved.key.clone(), label));
            walk(
                cx,
                &resolved.key,
                &resolved.origin,
                source_id,
                &parent_ext,
                app_root,
                sources,
                bindable,
                visiting,
                out,
            )?;
            visiting.pop();
        }
    }

    out.push(DesignSource {
        path: resolved.key.display().to_string(),
        home,
        text,
        source_id,
        bindable,
        package,
        root,
    });
    Ok(())
}

/// Resolve the `extends` chain for a standalone `.forma` file or source graph tail
/// (without an active `Sources` table), returning both the result and every consulted path
/// (including missing targets when resolution fails).
pub(crate) fn resolve_standalone_with_consulted(
    design_path: &Path,
    text: &str,
    app_root: &Path,
) -> (
    Result<(Vec<DesignSource>, Vec<(PathBuf, Origin)>), CompileError>,
    Vec<PathBuf>,
) {
    let Ok(parsed) = exact_forma::parse(text) else {
        return (Ok((Vec::new(), Vec::new())), Vec::new());
    };
    let Some(ext) = parsed.extends else {
        return (Ok((Vec::new(), Vec::new())), Vec::new());
    };
    let key = design_path
        .canonicalize()
        .unwrap_or_else(|_| design_path.to_path_buf());
    let mut visiting = vec![(key, label_of(design_path, app_root))];
    let mut designs = Vec::new();
    let mut found_sources = Vec::new();
    let mut consulted = Vec::new();
    match walk_standalone(
        design_path,
        &Origin::App,
        &ext,
        app_root,
        &mut visiting,
        &mut designs,
        &mut found_sources,
        &mut consulted,
    ) {
        Ok(()) => (Ok((designs, found_sources)), consulted),
        Err(err) => (Err(err), consulted),
    }
}

/// Resolve the `extends` chain for a standalone `.forma` file.
pub(crate) fn resolve_standalone(
    design_path: &Path,
    text: &str,
    app_root: &Path,
) -> Result<(Vec<DesignSource>, Vec<(PathBuf, Origin)>, Vec<PathBuf>), String> {
    let (res, consulted) = resolve_standalone_with_consulted(design_path, text, app_root);
    let (designs, found_sources) = res.map_err(|e| {
        let file = e.file.as_deref().unwrap_or(Path::new(""));
        format!(
            "{}:{}:{}: {}: {}",
            file.display(),
            e.span.line,
            e.span.col,
            e.id,
            e.message
        )
    })?;
    Ok((designs, found_sources, consulted))
}

fn standalone_error(
    from_path: &Path,
    ext: &exact_forma::At<String>,
    id: &str,
    message: String,
) -> CompileError {
    CompileError {
        pass: "design",
        id: id.into(),
        message,
        span: Span::at(ext.line, ext.col, ext.col, 0),
        file: Some(from_path.to_path_buf().into_boxed_path()),
        related: Vec::new().into(),
    }
}

#[allow(clippy::too_many_arguments)]
fn walk_standalone(
    from_path: &Path,
    from_origin: &Origin,
    ext: &exact_forma::At<String>,
    app_root: &Path,
    visiting: &mut Vec<(PathBuf, String)>,
    out: &mut Vec<DesignSource>,
    found_sources: &mut Vec<(PathBuf, Origin)>,
    consulted: &mut Vec<PathBuf>,
) -> Result<(), CompileError> {
    if visiting.len() > MAX_DEPTH {
        return Err(standalone_error(
            from_path,
            ext,
            "forma-extends-depth",
            format!("design `extends` chain exceeds {MAX_DEPTH} levels"),
        ));
    }
    let resolved = resolve_forma_extends(
        None,
        &ext.value,
        from_path,
        from_origin,
        app_root,
        consulted,
    )
    .map_err(|(id, message)| standalone_error(from_path, ext, id, message))?;
    if let Some(pos) = visiting.iter().position(|(k, _)| k == &resolved.key) {
        let mut chain: Vec<String> = visiting[pos..].iter().map(|(_, l)| l.clone()).collect();
        chain.push(visiting[pos].1.clone());
        return Err(standalone_error(
            from_path,
            ext,
            "forma-extends-cycle",
            format!("design `extends` cycle: {}", chain.join(" -> ")),
        ));
    }
    let text = std::fs::read_to_string(&resolved.key).map_err(|e| {
        standalone_error(
            from_path,
            ext,
            "forma-extends-unreadable",
            format!("extended design `{}`: {e}", resolved.key.display()),
        )
    })?;
    let home = home_of(&resolved.key, &resolved.origin, app_root);
    let (package, root) = match &resolved.origin {
        Origin::Package { name, root, .. } => {
            (Some(name.clone()), Some(root.display().to_string()))
        }
        _ => (None, resolved.key.parent().map(|p| p.display().to_string())),
    };
    if let Ok(parsed) = exact_forma::parse(&text) {
        if let Some(parent_ext) = parsed.extends {
            let label = label_of(&resolved.key, app_root);
            visiting.push((resolved.key.clone(), label));
            walk_standalone(
                &resolved.key,
                &resolved.origin,
                &parent_ext,
                app_root,
                visiting,
                out,
                found_sources,
                consulted,
            )?;
            visiting.pop();
        }
    }
    found_sources.push((resolved.key.clone(), resolved.origin));
    out.push(DesignSource {
        path: resolved.key.display().to_string(),
        home,
        text,
        source_id: 0,
        bindable: false,
        package,
        root,
    });
    Ok(())
}
