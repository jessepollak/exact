#[cfg(target_os = "macos")]
#[test]
fn macos_appkit_inline_runs_pills_and_pressable_spans() {
    use std::{fs, process::Command};
    let parts = [
        include_str!("../swift/TextBox.swift"),
        include_str!("../swift/ActualSize.swift"),
        include_str!("../swift/IdentifiedView.swift"),
        include_str!("../swift/Borders.swift"),
        include_str!("../swift/Controls.swift"),
        include_str!("../swift/Text.swift"),
        include_str!("../swift/InlineRuns.swift"),
        include_str!("../swift/InlineLinks.swift"),
        include_str!("../swift/InlineToolTips.swift"),
        include_str!("../../../apple/selection/ParagraphStorage.swift"),
        include_str!("../swift/SelectableParagraph.swift"),
        include_str!("InlineRunsParity.swift"),
    ];
    let tmp = tempfile::tempdir().unwrap();
    let dir = tmp.path();
    fs::write(dir.join("main.swift"), parts.join("\n")).unwrap();
    let compile = Command::new("xcrun")
        .current_dir(dir)
        .args(["swiftc", "main.swift"])
        .output()
        .unwrap();
    assert!(
        compile.status.success(),
        "swiftc failed:\n{}",
        String::from_utf8_lossy(&compile.stderr)
    );
    let run = Command::new(dir.join("main")).output().unwrap();
    assert!(
        run.status.success(),
        "AppKit parity probe failed:\nstdout: {}\nstderr: {}",
        String::from_utf8_lossy(&run.stdout),
        String::from_utf8_lossy(&run.stderr)
    );
    assert!(String::from_utf8_lossy(&run.stdout).contains("INLINE_RUNS_PARITY_OK"));
}
