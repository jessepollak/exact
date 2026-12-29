//! Native `.forma` theme extension (`extends "<specifier>"`) and shared kit
//! imports (`bds.forma` + `bds.contract`) conformance tests.

use std::path::{Path, PathBuf};
use std::process::Command;

struct Dir(PathBuf);
impl Dir {
    fn new(name: &str) -> Self {
        let path =
            std::env::temp_dir().join(format!("exact-forma-extends-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&path);
        std::fs::create_dir_all(&path).unwrap();
        Self(path.canonicalize().unwrap())
    }
    fn write(&self, rel: &str, content: &str) -> PathBuf {
        let path = self.0.join(rel);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(&path, content).unwrap();
        path
    }
}
impl Drop for Dir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

const CHECK_SVG: &str = r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M2 8l4 4 8-8-1.5-1.5L6 9 3.5 6.5z" fill="#000000"/></svg>"##;

const BDS_FORMA: &str = r#"forma bds

axes
  density = cozy | compact

dials
  brand: color = #0052ff

theme
  bg = light-dark(#ffffff, #0a0b0d)
  surface = light-dark(#f4f6f9, #14171c)
  ink = light-dark(#0a0b0d, #f5f7fa)  pair=bg,surface
  muted = light-dark(#4a5568, #a0aec0)  pair=bg,surface
  accent = light-dark(brand, #578bfa)
  space.md = 16px
    when density=compact: 12px
  radius.md = 12px
  duration.fast = 150ms
  easing.standard = cubic-bezier(0.2, 0, 0, 1)

icons
  icon.check = icon(sf "checkmark.circle", svg "check.svg")
"#;

const BDS_CONTRACT: &str = r#"component BdsCard
  props
    title: string
  view
    column background-color="surface" border-radius="radius.md" padding="space.md" transition="opacity duration.fast easing.standard" testId="bds-card"
      row gap="8px" align-items="center"
        image "symbol:icon.check" color="ink" width="16px" height="16px"
        text title color="ink"
"#;

fn write_bds_pkg(dir: &Dir, pkg_dir: &str) {
    dir.write(
        &format!("{pkg_dir}/package.json"),
        r#"{"name":"@base-org/bds-exact","version":"1.0.0","forma":"./bds.forma","exports":{".":"./bds.contract","./bds.forma":"./bds.forma"}}"#,
    );
    dir.write(&format!("{pkg_dir}/bds.forma"), BDS_FORMA);
    dir.write(&format!("{pkg_dir}/bds.contract"), BDS_CONTRACT);
    dir.write(&format!("{pkg_dir}/assets/check.svg"), CHECK_SVG);
}

fn write_app_contract(dir: &Dir, import_spec: &str) -> PathBuf {
    dir.write(
        "app/app.contract",
        &format!(
            "use BdsCard from \"{import_spec}\"\n\ncomponent App\n  view\n    column background-color=\"bg\" padding=\"space.md\" gap=\"12px\"\n      text \"Base App\" color=\"ink\"\n      text \"Badge\" color=\"app.badge\" background-color=\"surface\"\n      text \"Accent\" color=\"accent\"\n      BdsCard(title=\"Ready\")\n"
        ),
    )
}

#[test]
fn package_extends_with_bds_kit_and_overrides() {
    let dir = Dir::new("pkg-kit");
    write_bds_pkg(&dir, "app/node_modules/@base-org/bds-exact");
    dir.write(
        "app/app.forma",
        "forma app\n\nextends \"@base-org/bds-exact\"\n\ndials\n  brand: color = #003ec7\n\ntheme\n  app.badge = light-dark(#1a365d, #dbeafe)  pair=surface\n",
    );
    let entry = write_app_contract(&dir, "@base-org/bds-exact");

    let (res, warnings) = contract::compile_path_all_warned(&entry, false);
    let (plan, _) = res.expect("compiles cleanly");
    assert!(
        warnings.iter().all(|w| w.id != "forma-contrast"),
        "unexpected contrast warnings: {warnings:?}"
    );
    assert!(
        plan.theme.iter().any(|t| plan.str(t.name) == "bg"),
        "base token `bg` retained in plan"
    );
    assert!(
        plan.theme.iter().any(|t| plan.str(t.name) == "app.badge"),
        "app token `app.badge` retained in plan"
    );

    // Watcher / incremental source graph tracks the extended base `.forma`.
    let graph = contract::source_graph(&entry);
    let bds_forma = dir
        .0
        .join("app/node_modules/@base-org/bds-exact/bds.forma")
        .canonicalize()
        .unwrap();
    assert!(
        graph.sources.iter().any(|s| s.path == bds_forma),
        "source_graph must include extended bds.forma: {:?}",
        graph.sources.iter().map(|s| &s.path).collect::<Vec<_>>()
    );

    // Explicit subpath specifier `@base-org/bds-exact/bds.forma` also resolves cleanly.
    dir.write(
        "app/app.forma",
        "forma app\n\nextends \"@base-org/bds-exact/bds.forma\"\n\ntheme\n  app.badge = light-dark(#1a365d, #dbeafe)  pair=surface\n",
    );
    contract::compile_path(&entry).expect("explicit .forma subpath compiles");
}

#[test]
fn relative_extends_and_local_kit_with_workspace_policy() {
    let dir = Dir::new("relative-kit");
    dir.write("packages/bds-exact/bds.forma", BDS_FORMA);
    dir.write("packages/bds-exact/assets/check.svg", CHECK_SVG);
    dir.write("app/kits/bds.contract", BDS_CONTRACT);
    dir.write(
        "app/app.forma",
        "forma app\n\nextends \"../packages/bds-exact/bds.forma\"\n\ntheme\n  app.badge = light-dark(#1a365d, #dbeafe)  pair=surface\n",
    );
    let entry = write_app_contract(&dir, "./kits/bds.contract");

    let (res, warnings) = contract::compile_path_all_warned(&entry, false);
    res.expect("relative extends compiles");
    assert!(
        warnings.iter().all(|w| w.id != "forma-contrast"),
        "unexpected contrast warnings: {warnings:?}"
    );

    // Under WorkspacePolicy rooted at workspace dir, relative extends inside workspace succeeds.
    let policy = contract::WorkspacePolicy::new(&dir.0, 65_536, 1_048_576).unwrap();
    let src = std::fs::read_to_string(&entry).unwrap();
    let report = contract::check_path_source_with_policy(&entry, &src, &policy);
    assert!(
        report.ok,
        "expected ok under workspace policy, got: {:?}",
        report.diagnostics
    );

    // Under WorkspacePolicy rooted at `app/`, escaping via `../packages/...` is refused.
    let app_policy = contract::WorkspacePolicy::new(dir.0.join("app"), 65_536, 1_048_576).unwrap();
    let escaped = contract::check_path_source_with_policy(&entry, &src, &app_policy);
    assert!(!escaped.ok, "expected failure outside workspace policy");
    assert!(
        escaped
            .diagnostics
            .iter()
            .any(|d| d.error.id == "forma-extends"),
        "expected forma-extends refusal outside policy root, got: {:?}",
        escaped.diagnostics
    );
}

#[test]
fn transitive_extends_chain_and_cycle_refusal() {
    let dir = Dir::new("transitive-and-cycles");
    dir.write(
        "packages/bds/bds.forma",
        "forma bds\n\ntheme\n  bg = light-dark(#ffffff, #0a0b0d)\n  ink = light-dark(#111111, #eeeeee)  pair=bg\n  accent = #0052ff  scheme=fixed\n",
    );
    dir.write(
        "packages/brand/brand.forma",
        "forma brand\n\nextends \"../bds/bds.forma\"\n\ntheme\n  accent = #0033cc  scheme=fixed\n  brand.tag = light-dark(#1e3a8a, #bfdbfe)  pair=bg\n",
    );
    dir.write(
        "app/app.forma",
        "forma app\n\nextends \"../packages/brand/brand.forma\"\n\ntheme\n  app.note = light-dark(#14532d, #bbf7d0)  pair=bg\n",
    );
    let entry = dir.write(
        "app/app.contract",
        "component App\n  view\n    column background-color=\"bg\"\n      text \"a\" color=\"ink\"\n      text \"b\" color=\"accent\"\n      text \"c\" color=\"brand.tag\"\n      text \"d\" color=\"app.note\"\n",
    );
    let plan = contract::compile_path(&entry).expect("3-level transitive extends compiles");
    let accent = plan
        .theme
        .iter()
        .find(|t| plan.str(t.name) == "accent")
        .expect("accent in plan");
    assert_eq!(
        plan.str(accent.value),
        "#0033ccff",
        "brand override of bds wins"
    );
    assert!(plan.theme.iter().any(|t| plan.str(t.name) == "brand.tag"));
    assert!(plan.theme.iter().any(|t| plan.str(t.name) == "app.note"));

    // Direct 2-node cycle: app -> base -> app.
    dir.write("app/base.forma", "forma base\n\nextends \"./app.forma\"\n");
    dir.write("app/app.forma", "forma app\n\nextends \"./base.forma\"\n");
    let err = contract::compile_path(&entry).expect_err("2-node cycle refused");
    assert_eq!(err.id, "forma-extends-cycle", "got: {err:?}");
    assert!(err.message.contains("app.forma"), "{}", err.message);
    assert!(err.message.contains("base.forma"), "{}", err.message);

    // 3-node cycle: app -> brand -> bds -> brand.
    dir.write(
        "packages/bds/bds.forma",
        "forma bds\n\nextends \"../brand/brand.forma\"\n",
    );
    dir.write(
        "app/app.forma",
        "forma app\n\nextends \"../packages/brand/brand.forma\"\n",
    );
    let err3 = contract::compile_path(&entry).expect_err("3-node cycle refused");
    assert_eq!(err3.id, "forma-extends-cycle", "got: {err3:?}");
    assert!(err3.message.contains("brand.forma"), "{}", err3.message);
    assert!(err3.message.contains("bds.forma"), "{}", err3.message);
}

#[test]
fn wcag_pair_refusals_report_exact_base_and_app_file_lines() {
    let dir = Dir::new("wcag-pairs");
    let entry = dir.write(
        "app/app.contract",
        "component App\n  view\n    column background-color=\"surface\"\n      text \"hi\" color=\"ink\"\n      text \"sub\" color=\"app.sub\"\n",
    );

    // (a) Bad pair inside base theme (`bds.forma` line 5).
    dir.write(
        "packages/bds/bds.forma",
        "forma bds\n\ntheme\n  surface = light-dark(#ffffff, #0a0b0d)\n  ink = light-dark(#cccccc, #f5f7fa)  pair=surface\n",
    );
    dir.write(
        "app/app.forma",
        "forma app\n\nextends \"../packages/bds/bds.forma\"\n\ntheme\n  app.sub = light-dark(#111111, #eeeeee)  pair=surface\n",
    );
    let (res, warnings) = contract::compile_path_all_warned(&entry, false);
    res.unwrap();
    let w = warnings
        .iter()
        .find(|w| w.id == "forma-contrast")
        .expect("bad pair in base emits forma-contrast");
    assert!(
        w.file.as_deref().is_some_and(|p| p.ends_with("bds.forma")),
        "expected bds.forma, got: {:?}",
        w.file
    );
    assert_eq!(w.span.line, 5, "exact line in bds.forma: {w:?}");

    // (b) App token paired against base surface (`app.forma` line 6).
    dir.write(
        "packages/bds/bds.forma",
        "forma bds\n\ntheme\n  surface = light-dark(#ffffff, #0a0b0d)\n  ink = light-dark(#0a0b0d, #f5f7fa)  pair=surface\n",
    );
    dir.write(
        "app/app.forma",
        "forma app\n\nextends \"../packages/bds/bds.forma\"\n\ntheme\n  app.sub = light-dark(#0a0b0d, #222222)  pair=surface\n",
    );
    let (res, warnings) = contract::compile_path_all_warned(&entry, false);
    res.unwrap();
    let w = warnings
        .iter()
        .find(|w| w.id == "forma-contrast")
        .expect("app token failing dark mode contrast against base surface emits forma-contrast");
    assert!(
        w.file.as_deref().is_some_and(|p| p.ends_with("app.forma")),
        "expected app.forma, got: {:?}",
        w.file
    );
    assert_eq!(w.span.line, 6, "exact line in app.forma: {w:?}");

    // (c1) App overriding base surface breaks base `ink` pair=surface in light mode.
    dir.write(
        "app/app.forma",
        "forma app\n\nextends \"../packages/bds/bds.forma\"\n\ntheme\n  surface = light-dark(#1a1a1a, #0a0b0d)\n  app.sub = light-dark(#ffffff, #eeeeee)  pair=surface\n",
    );
    let (res, warnings) = contract::compile_path_all_warned(&entry, false);
    res.unwrap();
    let w = warnings
        .iter()
        .find(|w| w.id == "forma-contrast")
        .expect("app light surface override breaking base ink emits forma-contrast");
    assert!(
        w.file.as_deref().is_some_and(|p| p.ends_with("bds.forma")),
        "expected bds.forma, got: {:?}",
        w.file
    );
    assert_eq!(w.span.line, 5, "exact line of ink in bds.forma: {w:?}");
    assert!(
        w.message.contains("light"),
        "expected light failure: {}",
        w.message
    );

    // (c2) App overriding base surface breaks base `ink` pair=surface in dark mode.
    dir.write(
        "app/app.forma",
        "forma app\n\nextends \"../packages/bds/bds.forma\"\n\ntheme\n  surface = light-dark(#ffffff, #e5e7eb)\n  app.sub = light-dark(#111111, #111111)  pair=surface\n",
    );
    let (res, warnings) = contract::compile_path_all_warned(&entry, false);
    res.unwrap();
    let w = warnings
        .iter()
        .find(|w| w.id == "forma-contrast")
        .expect("app dark surface override breaking base ink emits forma-contrast");
    assert!(
        w.file.as_deref().is_some_and(|p| p.ends_with("bds.forma")),
        "expected bds.forma, got: {:?}",
        w.file
    );
    assert_eq!(w.span.line, 5, "exact line of ink in bds.forma: {w:?}");
    assert!(
        w.message.contains("dark"),
        "expected dark failure: {}",
        w.message
    );
}

#[test]
fn contract_forma_cli_check_eval_ir_with_extends() {
    let dir = Dir::new("forma-cli");
    write_bds_pkg(&dir, "app/node_modules/@base-org/bds-exact");
    dir.write(
        "app/app.forma",
        "forma app\n\nextends \"@base-org/bds-exact\"\n\ntheme\n  app.badge = light-dark(#1a365d, #dbeafe)  pair=surface\n",
    );
    write_app_contract(&dir, "@base-org/bds-exact");
    let bin = Path::new(env!("CARGO_BIN_EXE_contract"));
    let app_dir = dir.0.join("app");

    let check = Command::new(bin)
        .args(["forma", "check"])
        .arg(&app_dir)
        .output()
        .unwrap();
    assert!(
        check.status.success(),
        "contract forma check failed:\nstdout: {}\nstderr: {}",
        String::from_utf8_lossy(&check.stdout),
        String::from_utf8_lossy(&check.stderr)
    );

    let eval = Command::new(bin)
        .args(["forma", "eval"])
        .arg(&app_dir)
        .output()
        .unwrap();
    assert!(
        eval.status.success(),
        "{}",
        String::from_utf8_lossy(&eval.stderr)
    );
    let eval_out = String::from_utf8_lossy(&eval.stdout);
    assert!(
        eval_out.contains("bg"),
        "eval includes base token bg: {eval_out}"
    );
    assert!(
        eval_out.contains("app.badge"),
        "eval includes app token: {eval_out}"
    );

    let ir = Command::new(bin)
        .args(["forma", "ir"])
        .arg(&app_dir)
        .output()
        .unwrap();
    assert!(
        ir.status.success(),
        "{}",
        String::from_utf8_lossy(&ir.stderr)
    );
    let ir_out = String::from_utf8_lossy(&ir.stdout);
    assert!(ir_out.contains("surface"), "ir includes base token surface");
    assert!(ir_out.contains("app.badge"), "ir includes app token");
}

#[test]
fn sibling_workspace_kit_contract_and_forma_and_escape_refusal() {
    let dir = Dir::new("sibling-workspace-kit");
    dir.write("ws/package.json", r#"{"workspaces":["app","packages/*"]}"#);
    dir.write("ws/packages/bds/bds.forma", BDS_FORMA);
    dir.write("ws/packages/bds/bds.contract", BDS_CONTRACT);
    dir.write("ws/packages/bds/assets/check.svg", CHECK_SVG);
    dir.write(
        "ws/app/app.forma",
        "forma app\n\nextends \"../packages/bds/bds.forma\"\n\ndials\n  brand: color = #003ec7\n\ntheme\n  app.badge = light-dark(#1a365d, #dbeafe)  pair=surface\n",
    );
    let entry = dir.write(
        "ws/app/app.contract",
        "use BdsCard from \"../packages/bds/bds.contract\"\n\ncomponent App\n  view\n    column background-color=\"bg\" padding=\"space.md\" gap=\"12px\"\n      text \"Base App\" color=\"ink\"\n      text \"Badge\" color=\"app.badge\" background-color=\"surface\"\n      BdsCard(title=\"Ready\")\n",
    );

    // Sibling kit compiles cleanly, produces a valid development table, and passes WorkspacePolicy.
    let (plan, map) =
        contract::compile_path_mapped(&entry).expect("sibling workspace kit compiles");
    let bytes = plan.encode();
    let table = map
        .development_table(&bytes, dir.0.join("ws/app").as_path())
        .expect("development_table encodes sibling workspace files");
    contract::SourceMap::read_development_table(&table, &bytes)
        .expect("development_table decodes cleanly");

    let policy = contract::WorkspacePolicy::new(dir.0.join("ws"), 65_536, 1_048_576).unwrap();
    let src = std::fs::read_to_string(&entry).unwrap();
    let report = contract::check_path_source_with_policy(&entry, &src, &policy);
    assert!(
        report.ok,
        "workspace policy accepts sibling kit: {:?}",
        report.diagnostics
    );

    // Escaping the workspace boundary is refused for both `.contract` and `.forma`.
    dir.write(
        "outside/secret.contract",
        "component Secret\n  view\n    text \"no\"\n",
    );
    dir.write(
        "outside/secret.forma",
        "forma secret\n\ntheme\n  bg = #ffffff\n",
    );
    dir.write(
        "ws/app/app.contract",
        "use Secret from \"../../outside/secret.contract\"\n\ncomponent App\n  view\n    Secret()\n",
    );
    let err = contract::compile_path(&entry).expect_err("escape outside workspace refused");
    assert_eq!(err.id, "contract-use-path", "{err:?}");

    dir.write(
        "ws/app/app.contract",
        "component App\n  view\n    text \"hi\"\n",
    );
    dir.write(
        "ws/app/app.forma",
        "forma app\n\nextends \"../../outside/secret.forma\"\n",
    );
    let err = contract::compile_path(&entry).expect_err("forma escape outside workspace refused");
    assert_eq!(err.id, "forma-extends", "{err:?}");

    // Without an enclosing npm workspace manifest, sibling `.contract` imports remain refused.
    std::fs::remove_file(dir.0.join("ws/package.json")).unwrap();
    dir.write(
        "ws/app/app.forma",
        "forma app\n\nextends \"../packages/bds/bds.forma\"\n",
    );
    dir.write(
        "ws/app/app.contract",
        "use BdsCard from \"../packages/bds/bds.contract\"\n\ncomponent App\n  view\n    BdsCard(title=\"No\")\n",
    );
    let err = contract::compile_path(&entry).expect_err("non-workspace sibling refused");
    assert_eq!(err.id, "contract-use-path", "{err:?}");
}

#[test]
fn contract_sources_refuses_missing_extended_base_and_records_consulted() {
    let dir = Dir::new("sources-missing-base");
    let base = dir.write("app/base.forma", "forma base\n\ntheme\n  bg = #ffffff\n");
    dir.write("app/app.forma", "forma app\n\nextends \"./base.forma\"\n");
    let entry = dir.write(
        "app/app.contract",
        "component App\n  view\n    column background-color=\"bg\"\n",
    );

    // Remove the base design: source_graph and `contract sources` must report an error AND consult it.
    std::fs::remove_file(&base).unwrap();
    let graph = contract::source_graph(&entry);
    assert!(
        graph
            .errors
            .iter()
            .any(|e| e.id == "forma-extends-unreadable"),
        "expected forma-extends-unreadable in source_graph.errors, got: {:?}",
        graph.errors
    );
    assert!(
        graph.consulted.iter().any(|p| p == &base),
        "missing base must appear in consulted for watchers: {:?}",
        graph.consulted
    );

    let bin = Path::new(env!("CARGO_BIN_EXE_contract"));
    let out = Command::new(bin)
        .args(["sources"])
        .arg(&entry)
        .output()
        .unwrap();
    let json: serde_json::Value = serde_json::from_slice(&out.stdout).expect("valid sources json");
    assert!(
        !json["errors"].as_array().unwrap().is_empty(),
        "contract sources JSON errors must be non-empty: {json}"
    );
    assert!(
        json["consulted"]
            .as_array()
            .unwrap()
            .iter()
            .any(|v| v.as_str().is_some_and(|s| s.ends_with("base.forma"))),
        "contract sources JSON consulted must include missing base.forma: {json}"
    );

    // Restoring the base clears errors and includes it in sources.
    dir.write("app/base.forma", "forma base\n\ntheme\n  bg = #ffffff\n");
    let recovered = contract::source_graph(&entry);
    assert!(
        recovered.errors.is_empty(),
        "recovered errors: {:?}",
        recovered.errors
    );
    assert!(recovered.sources.iter().any(|s| s.path == base));
}

#[test]
fn standalone_forma_gen_refuses_missing_extended_base_without_writing_output() {
    let dir = Dir::new("forma-gen-missing-base");
    let design = dir.write(
        "standalone/app.forma",
        "forma app\n\nextends \"./missing.forma\"\n\ntheme\n  ink = #111111\n",
    );
    let out_file = dir.0.join("standalone/tokens.ts");
    let bin = Path::new(env!("CARGO_BIN_EXE_contract"));
    let out = Command::new(bin)
        .args(["forma", "gen", "ts"])
        .arg(&design)
        .arg("-o")
        .arg(&out_file)
        .output()
        .unwrap();
    assert!(
        !out.status.success(),
        "standalone forma gen must refuse missing base; stdout={} stderr={}",
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    );
    assert!(
        !out_file.exists(),
        "forma gen must not write partial output on refusal"
    );
}

#[test]
fn standalone_forma_check_validates_inherited_svg_assets() {
    let dir = Dir::new("forma-check-inherited-svg");
    write_bds_pkg(&dir, "standalone/node_modules/@base-org/bds-exact");
    // Overwrite check.svg with a stroked SVG (violates package template rule `forma-icon-svg`).
    dir.write(
        "standalone/node_modules/@base-org/bds-exact/assets/check.svg",
        r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M3 8l3 3 7-7" stroke="currentColor" fill="none" stroke-width="2"/></svg>"#,
    );
    let design = dir.write(
        "standalone/app.forma",
        "forma app\n\nextends \"@base-org/bds-exact\"\n\ndials\n  brand: color = #003ec7\n",
    );
    let bin = Path::new(env!("CARGO_BIN_EXE_contract"));
    let bad = Command::new(bin)
        .args(["forma", "check"])
        .arg(&design)
        .output()
        .unwrap();
    assert!(
        !bad.status.success(),
        "standalone forma check must refuse malformed inherited SVG; stdout={} stderr={}",
        String::from_utf8_lossy(&bad.stdout),
        String::from_utf8_lossy(&bad.stderr)
    );
    let stderr = String::from_utf8_lossy(&bad.stderr);
    assert!(
        stderr.contains("forma-icon-svg"),
        "expected forma-icon-svg: {stderr}"
    );
    assert!(
        stderr.contains("bds.forma"),
        "expected bds.forma location: {stderr}"
    );

    // Restoring valid filled template SVG makes standalone forma check pass.
    dir.write(
        "standalone/node_modules/@base-org/bds-exact/assets/check.svg",
        CHECK_SVG,
    );
    let good = Command::new(bin)
        .args(["forma", "check"])
        .arg(&design)
        .output()
        .unwrap();
    assert!(
        good.status.success(),
        "standalone forma check passes with valid inherited SVG: {}",
        String::from_utf8_lossy(&good.stderr)
    );
}

const STROKED_SVG: &str = r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M3 8l3 3 7-7" stroke="currentColor" fill="none" stroke-width="2"/></svg>"#;

/// `contract forma <args>` run in `dir`: whether it succeeded, and what it said.
fn forma(dir: &Path, args: &[&str]) -> (bool, String) {
    let out = Command::new(env!("CARGO_BIN_EXE_contract"))
        .arg("forma")
        .args(args)
        .current_dir(dir)
        .output()
        .unwrap();
    let said = [out.stdout, out.stderr].concat();
    (
        out.status.success(),
        String::from_utf8_lossy(&said).into_owned(),
    )
}

#[test]
fn standalone_forma_gen_reads_its_own_chain_beside_another_app() {
    let dir = Dir::new("gen-beside-app");
    dir.write(
        "app.contract",
        "component App\n  view\n    column background-color=\"bg\"\n",
    );
    dir.write("app.forma", "forma app\n\nextends \"./valid-base.forma\"\n");
    dir.write("valid-base.forma", "forma base\n\ntheme\n  bg = #ffffff\n");
    dir.write(
        "standalone.forma",
        "forma standalone\n\nextends \"./missing-base.forma\"\n",
    );
    let gen = |design: &str| forma(&dir.0, &["gen", "ts", design, "-o", "out"]);
    let (ts, css) = (dir.0.join("out/forma.ts"), dir.0.join("out/forma.css"));

    let (ok, said) = gen("standalone.forma");
    assert!(!ok && said.contains("missing-base.forma"), "{said}");
    assert!(!ts.exists() && !css.exists());

    // Its own base, and nothing of the app's.
    dir.write(
        "missing-base.forma",
        "forma other\n\ntheme\n  ink = #123456\n",
    );
    let (ok, said) = gen("standalone.forma");
    assert!(ok, "{said}");
    let css_text = std::fs::read_to_string(&css).unwrap();
    assert!(
        css_text.contains("ink") && !css_text.contains("bg"),
        "{css_text}"
    );

    // A refusal leaves what is there: a base gone again, and a design that is not there.
    let before = std::fs::read(&ts).unwrap();
    std::fs::remove_file(dir.0.join("missing-base.forma")).unwrap();
    assert!(!gen("standalone.forma").0);
    assert!(!gen("absent.forma").0);
    assert_eq!(std::fs::read(&ts).unwrap(), before);
    assert_eq!(std::fs::read_to_string(&css).unwrap(), css_text);

    // The app's own design is still the app's.
    let (ok, said) = gen("app.forma");
    assert!(ok, "{said}");
    assert!(std::fs::read_to_string(&css).unwrap().contains("bg"));
}

#[test]
fn forma_gen_refuses_an_absent_design_beside_an_app_with_package_designs() {
    let dir = Dir::new("gen-absent-design");
    let package = "app/node_modules/@base-org/bds";
    dir.write(
        &format!("{package}/package.json"),
        r#"{"name":"@base-org/bds","version":"1.0.0","forma":"./bds.forma","exports":{".":"./bds.contract"}}"#,
    );
    dir.write(
        &format!("{package}/bds.forma"),
        "forma bds\n\ntheme\n  bds.ink = #123456  scheme=fixed\n",
    );
    dir.write(
        &format!("{package}/bds.contract"),
        "component BdsCard\n  view\n    text \"Ready\" color=\"bds.ink\"\n",
    );
    let entry = dir.write(
        "app/app.contract",
        "use BdsCard from \"@base-org/bds\"\n\ncomponent App\n  view\n    column\n      BdsCard()\n",
    );
    contract::compile_path(&entry).unwrap();
    let app = dir.0.join("app");
    let (ok, said) = forma(&app, &["gen", "ts", "absent.forma", "-o", "out"]);
    assert!(!ok, "{said}");
    assert!(!app.join("out").exists());
}

#[test]
fn standalone_forma_check_admits_the_named_design_whatever_app_json_selects() {
    let dir = Dir::new("check-beside-manifest");
    write_bds_pkg(&dir, "node_modules/@base-org/bds-exact");
    let svg = "node_modules/@base-org/bds-exact/assets/check.svg";
    dir.write(svg, STROKED_SVG);
    let design = "extends \"@base-org/bds-exact\"\n";
    dir.write("custom.forma", &format!("forma custom\n\n{design}"));
    dir.write("app.forma", &format!("forma app\n\n{design}"));
    dir.write("selected.forma", "forma selected\n");
    let refuses = |design: &str| {
        let (ok, said) = forma(&dir.0, &["check", design]);
        assert!(!ok && said.contains("forma-icon-svg"), "{design}: {said}");
    };
    refuses("custom.forma");
    // One that selects another design, one that names a design that is not there, and one that
    // does not parse.
    for manifest in [
        r#"{"forma":"selected.forma"}"#,
        r#"{"forma":"absent.forma"}"#,
        "{",
    ] {
        dir.write("app.json", manifest);
        refuses("custom.forma");
        refuses("app.forma");
    }
    let (ok, said) = forma(&dir.0, &["check", "absent.forma"]);
    assert!(!ok, "{said}");

    // Nor does the app beside it refuse a design it does not build.
    dir.write(svg, CHECK_SVG);
    dir.write("app.contract", "component App\n  view\n    Nothing()\n");
    dir.write("app.ts", "export const = ;\n");
    let (ok, said) = forma(&dir.0, &["check", "custom.forma"]);
    assert!(ok, "{said}");
}

#[test]
fn a_workspace_file_and_the_apps_own_at_one_relative_path_keep_their_names() {
    let dir = Dir::new("workspace-names");
    dir.write("ws/package.json", r#"{"workspaces":["app"]}"#);
    let card = |name: &str| {
        format!("component {name}\n  params\n    fill: color = \"#ffffff\"\n  view\n    column background-color=\"param.fill\"\n")
    };
    dir.write("ws/kit/card.contract", &card("Card"));
    dir.write("ws/app/kit/card.contract", &card("Card"));
    let entry = dir.write(
        "ws/app/app.contract",
        "use Card from \"./kit/card.contract\"\nuse Card as Shared from \"../kit/card.contract\"\n\ncomponent App\n  view\n    column\n      Card()\n      Shared()\n",
    );
    contract::compile_path(&entry).unwrap();
    let params = contract::forma_params::params_of(&entry);
    let mut named: Vec<_> = params.tokens.iter().map(|t| t.identity.as_str()).collect();
    named.sort_unstable();
    assert_eq!(
        named,
        ["@/kit/card.contract#Card", "kit/card.contract#Card"]
    );

    // An app directory named `@` could hold that name, so the workspace file is refused.
    dir.write("ws/app/@/kit/card.contract", &card("Card"));
    assert!(contract::compile_path(&entry).is_err());
}
