use super::*;
use serde_json::json;
use sha2::{Digest, Sha256};

/// A compiled plan and its selection table.
fn compiled() -> (Vec<u8>, Vec<u8>) {
    let app = tempfile::tempdir().unwrap();
    let entry = app.path().join("app.contract");
    let source = "style Yes:\n  opacity=0.7\nstyle No:\n  opacity=0.3\ncomponent App:\n  state on = false\n  view:\n    text \"Hi\" class=(on ? Yes : No)\n";
    std::fs::write(&entry, source).unwrap();
    let (plan, map) = contract::compile_path_mapped(&entry).unwrap();
    let plan = plan.encode();
    let table = map.selection_table(&plan, app.path()).unwrap();
    (plan, table)
}

fn payload_at(table: &[u8]) -> usize {
    40 + u32::from_le_bytes(table[36..40].try_into().unwrap()) as usize
}

/// The same table with another spelling of its program.
fn with_program(table: &[u8], program: Value) -> Vec<u8> {
    let at = payload_at(table);
    let mut payload: Value = serde_json::from_slice(&table[at..table.len() - 32]).unwrap();
    payload["program"] = program;
    let mut out = table[..at].to_vec();
    out.extend(serde_json::to_vec(&payload).unwrap());
    let digest = Sha256::digest(&out);
    out.extend_from_slice(&digest);
    out
}

#[test]
fn a_version_2_table_reads_its_program_as_hex_or_as_bytes() {
    let (plan, table) = compiled();
    assert_eq!(&table[..4], b"XST\x02");
    let payload: Value =
        serde_json::from_slice(&table[payload_at(&table)..table.len() - 32]).unwrap();
    assert!(payload["program"].is_string());
    let read = |table: &[u8]| {
        let table = SelectionTable::read(table, &plan).unwrap();
        table.selection_program().unwrap().unwrap().encode()
    };
    let program = read(&table);
    assert!(!program.is_empty());
    assert_eq!(read(&with_program(&table, json!(program))), program);
}

#[test]
fn a_program_that_is_not_bytes_is_refused() {
    let (plan, table) = compiled();
    for raw in [
        json!([256]),
        json!([-1]),
        json!([1.5]),
        json!(["00"]),
        json!("0"),
        json!("0g"),
        json!(null),
        json!({}),
    ] {
        let table = SelectionTable::read(&with_program(&table, raw.clone()), &plan).unwrap();
        let error = table.selection_program().unwrap_err();
        assert!(
            error.contains("invalid selection program"),
            "{raw}: {error}"
        );
    }
}
