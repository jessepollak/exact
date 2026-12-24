use super::super::*;

struct WindowWatcher {
    child: std::process::Child,
    stdin: Option<std::process::ChildStdin>,
    stdout: std::io::BufReader<std::process::ChildStdout>,
}

impl WindowWatcher {
    fn compile(dir: &Path) -> PathBuf {
        let source = dir.join("watch.swift");
        let binary = dir.join("watch");
        fs::write(
            &source,
            r#"import CoreGraphics
import Foundation
setbuf(stdout, nil)
final class StopFlag: @unchecked Sendable {
  let lock = NSLock()
  var running = true
  var targetPid: Int32 = 0
}
let state = StopFlag()
let done = DispatchSemaphore(value: 0)
DispatchQueue(label: "watch.stop").async {
  let line = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
  state.lock.lock()
  state.targetPid = Int32(line) ?? 0
  state.running = false
  state.lock.unlock()
  done.signal()
}
guard CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) != nil else { exit(2) }
print("ready")
var counts: [Int32: Int] = [:]
var samples = 0
while true {
  if let all = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] {
    for win in all {
      if let pid = win["kCGWindowOwnerPID"] as? Int32 { counts[pid, default: 0] += 1 }
    }
    samples += 1
  }
  state.lock.lock()
  let keep = state.running
  state.lock.unlock()
  if !keep { break }
  usleep(10_000)
}
done.wait()
state.lock.lock()
let pid = state.targetPid
state.lock.unlock()
print("\(samples > 0) \(counts[pid, default: 0])")
"#,
        )
        .unwrap();
        let status = Command::new("swiftc")
            .current_dir(dir)
            .args(["watch.swift", "-o", "watch"])
            .status()
            .unwrap();
        assert!(status.success(), "compile window watcher");
        binary
    }

    fn start(binary: &Path) -> Self {
        use std::io::BufRead;
        use std::process::Stdio;

        let mut child = Command::new(binary)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .unwrap();
        let stdin = child.stdin.take();
        let mut stdout = std::io::BufReader::new(child.stdout.take().unwrap());
        let mut ready = String::new();
        stdout.read_line(&mut ready).unwrap();
        assert_eq!(ready.trim(), "ready", "window watcher did not signal ready");
        Self {
            child,
            stdin,
            stdout,
        }
    }

    fn finish(mut self, pid: u32) -> (bool, usize) {
        use std::io::{BufRead, Write};

        if let Some(mut stdin) = self.stdin.take() {
            writeln!(stdin, "{pid}").unwrap();
        }
        let mut line = String::new();
        self.stdout.read_line(&mut line).unwrap();
        let status = self.child.wait().unwrap();
        assert!(status.success(), "window watcher exited with {status}");
        let mut parts = line.split_whitespace();
        let sampled = parts.next().and_then(|s| s.parse().ok()).unwrap_or(false);
        let visible = parts
            .next()
            .and_then(|s| s.parse().ok())
            .unwrap_or(usize::MAX);
        (sampled, visible)
    }
}

impl Drop for WindowWatcher {
    fn drop(&mut self) {
        self.stdin.take();
        if matches!(self.child.try_wait(), Ok(None)) {
            let _ = self.child.kill();
        }
        let _ = self.child.wait();
    }
}

pub(in super::super) fn run() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path();
    let write = |name: &str, text: &str| fs::write(root.join(name), text).unwrap();
    write(
        "app.json",
        r#"{"app":{"id":"org.example.capture","name":"Capture"}}"#,
    );
    write(
        "app.contract",
        "component App:\n  state n = 0\n  action add:\n    n = n + 1\n  view:\n    column:\n      button press=add testId=\"add\":\n        text `Count ${n}`\n      scroll height=100 width=300 testId=\"rows\":\n        column height=600:\n          text \"Top\"\n",
    );
    let watcher_bin = WindowWatcher::compile(root);
    let cache = workspace_root().join("target/macos-control-capture");
    let host = exact_macos::build::build_or_stamp_dev_host(root, &cache).unwrap();
    let root = root.display();
    let means = ["dark", "light"].map(|scheme| {
        let out = format!("{root}/{scheme}");
        let shot = |name: &str| format!(r#"{{"op":"snapshot","path":"{out}-{name}.png"}}"#);
        let start = format!(r#"{{"op":"trace","action":"start","dir":"{out}","width":360}}"#);
        let stop = r#"{"op":"trace","action":"stop"}"#;
        let metrics = r#"{"op":"metrics"}"#;
        let press = r#"{"op":"press","testId":"add"}"#;
        let wheel = r#"{"op":"scroll","testId":"rows","deltaY":40}"#;
        let layout_rows = r#"{"op":"layout","testId":"rows"}"#;
        let layout_add = r#"{"op":"layout","testId":"add"}"#;
        let layout_window = r#"{"op":"layout"}"#;
        let resize = r#"{"op":"resize","width":520,"height":440}"#;
        let bad_scrolls = [
            r#"{"op":"scroll","testId":"rows","deltaY":"40"}"#,
            r#"{"op":"scroll","testId":"rows","deltaY":true}"#,
            r#"{"op":"scroll","testId":"rows","offset":"40"}"#,
            r#"{"op":"scroll","testId":"rows","offset":true}"#,
            r#"{"op":"scroll","testId":"rows","y":false}"#,
            r#"{"op":"scroll","testId":"rows","offset":10,"y":20}"#,
            r#"{"op":"scroll","testId":"rows","offset":10,"deltaY":20}"#,
            r#"{"op":"scroll","testId":"rows","deltaY":20,"y":10}"#,
            r#"{"op":"resize","width":"520","height":440}"#,
            r#"{"op":"resize","width":true,"height":440}"#,
            r#"{"op":"resize","width":0,"height":440}"#,
            r#"{"op":"resize","width":520,"height":-10}"#,
            r#"{"op":"layout","testId":"missing"}"#,
        ];
        let watcher = WindowWatcher::start(&watcher_bin);
        let (pid, replies) = super::control_replies_with_args(
            &host.executable,
            &["--exact-appearance", scheme],
            [
                &shot("top"),
                layout_rows,
                layout_add,
                wheel,
                layout_rows,
                &shot("scrolled"),
                metrics,
                &start,
                press,
                metrics,
                stop,
                resize,
                layout_window,
                stop,
                bad_scrolls[0],
                bad_scrolls[1],
                bad_scrolls[2],
                bad_scrolls[3],
                bad_scrolls[4],
                bad_scrolls[5],
                bad_scrolls[6],
                bad_scrolls[7],
                bad_scrolls[8],
                bad_scrolls[9],
                bad_scrolls[10],
                bad_scrolls[11],
                bad_scrolls[12],
            ],
        );
        let (sampled, visible) = watcher.finish(pid);
        let [
            top,
            rows_top,
            add_layout,
            _,
            rows_scrolled,
            _,
            before,
            _,
            _,
            after,
            stopped,
            resized,
            window_layout,
            again,
            bad @ ..,
        ] = &replies;
        assert!(
            replies[..13].iter().all(|reply| reply["ok"] == true),
            "{replies:?}"
        );
        assert_eq!(again["ok"], false);
        assert!(bad.iter().all(|reply| reply["ok"] == false), "{bad:?}");
        assert_eq!(rows_top["frame"]["width"].as_f64(), Some(300.0), "{rows_top}");
        assert_eq!(rows_top["frame"]["height"].as_f64(), Some(100.0), "{rows_top}");
        assert_eq!(rows_top["scroll"]["offsetY"].as_f64(), Some(0.0), "{rows_top}");
        assert_eq!(rows_top["scroll"]["contentHeight"].as_f64(), Some(600.0), "{rows_top}");
        assert_eq!(rows_top["scroll"]["viewportHeight"].as_f64(), Some(100.0), "{rows_top}");
        assert!(
            rows_scrolled["scroll"]["offsetY"].as_f64() > Some(0.0),
            "{rows_scrolled}"
        );
        assert!(add_layout["frame"]["width"].as_f64() > Some(0.0), "{add_layout}");
        assert!(add_layout["frame"]["height"].as_f64() > Some(0.0), "{add_layout}");
        assert!(add_layout.get("scroll").is_none(), "{add_layout}");
        assert!(resized["revision"].is_u64(), "{resized}");
        assert_eq!(window_layout["frame"]["width"].as_f64(), Some(520.0), "{window_layout}");
        assert_eq!(window_layout["frame"]["height"].as_f64(), Some(440.0), "{window_layout}");
        assert_eq!(
            window_layout["scrollViews"].as_array().map(Vec::len),
            Some(1),
            "{window_layout}"
        );
        assert!(top["atMs"].as_f64() < after["atMs"].as_f64());
        assert!(after["lastApplyMs"].as_f64() > Some(0.0));
        for key in ["revision", "commits"] {
            assert!(after[key].as_u64() > before[key].as_u64(), "{replies:?}");
        }
        let read = |name: &str| fs::read(format!("{out}{name}")).unwrap();
        assert!(
            read("-top.png") != read("-scrolled.png"),
            "deltaY did not scroll"
        );
        assert_eq!((sampled, visible), (true, 0));
        let record: serde_json::Value = serde_json::from_slice(&read("/frames.json")).unwrap();
        let frames = record["frames"].as_array().unwrap();
        assert!(
            frames.len() >= 3 && stopped["frames"] == frames.len(),
            "{record}"
        );
        assert_eq!(stopped["dropped"], 0, "{stopped}");
        assert_eq!(record["dropped"], 0, "{record}");
        assert_eq!(frames.last().unwrap()["revision"], after["revision"]);
        let size =
            (record["width"].as_u64().unwrap() * record["height"].as_u64().unwrap()) as usize;
        let gray = read("/frames.gray");
        assert_eq!(
            (record["width"].as_u64(), gray.len()),
            (Some(360), size * frames.len())
        );
        assert!(
            gray[..size] != gray[gray.len() - size..],
            "the press left no visible change"
        );
        run_swift(&[&format!(
            "import AppKit\nlet rep = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: \"{out}-top.png\")))!\nvar tones = Set<Int>()\nfor y in 0..<rep.pixelsHigh / 4 {{ for x in 0..<rep.pixelsWide / 4 {{ tones.insert(Int(rep.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!.greenComponent * 255)) }} }}\nprecondition(tones.count > 8)"
        )]);
        gray.iter().map(|&p| u64::from(p)).sum::<u64>() / gray.len() as u64
    });
    assert!(
        means[0] < 90 && means[1] > 165,
        "dark and light means: {means:?}"
    );
}
