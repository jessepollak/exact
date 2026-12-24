import AppKit
import Foundation

/// One `trace`: 8-bit luma frames appended to `frames.gray` and described by `frames.json`.
/// The main thread only renders. Scaling, conversion and writing run on `queue`.
private final class MacControlTrace {
  private static let maxPendingFrames = 8
  let dir: URL
  private let width: Int
  private let file: FileHandle
  private let queue = DispatchQueue(label: "exact.macos.control.trace", qos: .userInitiated)
  private let pendingSlots = DispatchSemaphore(value: maxPendingFrames)
  // Main thread.
  private var capturing = false
  private var lastRevision: UInt64?
  // `queue`.
  private var height = 0
  private var frames: [(atMs: Double, revision: UInt64, applyMs: Double)] = []
  private var dropped = 0
  private var failure: String?
  private var closed = false

  init(dir: URL, width: Int) throws {
    self.dir = dir
    self.width = width
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    // A reader takes frames.json as the sign of a finished trace.
    let record = dir.appendingPathComponent("frames.json")
    if FileManager.default.fileExists(atPath: record.path) {
      try FileManager.default.removeItem(at: record)
    }
    let gray = dir.appendingPathComponent("frames.gray")
    try Data().write(to: gray)
    file = try FileHandle(forWritingTo: gray)
  }

  /// A nested `take()` reports its revision before the outer one does, so a repeat is skipped
  /// unless `always` is set.
  @MainActor func capture(_ host: SessionView, always: Bool = false) -> String? {
    guard !capturing, always || host.snapshot?.header.revision != lastRevision else { return nil }
    let acquiredSlot: Bool
    if always {
      acquiredSlot = false
    } else {
      guard pendingSlots.wait(timeout: .now()) == .success else {
        queue.async { [self] in dropped += 1 }
        return nil
      }
      acquiredSlot = true
    }
    // Laying out for the capture can commit another revision.
    capturing = true
    let captured:
      Result<(rep: NSBitmapImageRep, worldsCaptured: Bool, incompleteMetal: Bool), Error>
    do {
      captured = .success(try host.captureSnapshot())
    } catch {
      captured = .failure(error)
    }
    capturing = false
    let revision = host.snapshot?.header.revision ?? 0
    let frame = (atMs: macControlNowMs(), revision: revision, applyMs: host.lastApplyMs)
    lastRevision = revision
    let rep: NSBitmapImageRep
    switch captured {
    case .success(let snap):
      if snap.incompleteMetal {
        if acquiredSlot { pendingSlots.signal() }
        let message = "incomplete metal capture"
        recordFailure(message)
        return message
      }
      rep = snap.rep
    case .failure(let error):
      if acquiredSlot { pendingSlots.signal() }
      let message = "could not capture a trace frame: \(error.localizedDescription)"
      recordFailure(message)
      return message
    }
    queue.async { [self] in
      defer { if acquiredSlot { pendingSlots.signal() } }
      guard failure == nil, !closed else { return }
      do {
        try autoreleasepool { try file.write(contentsOf: luma(rep)) }
        frames.append(frame)
      } catch {
        failure = "could not write frames.gray: \(error.localizedDescription)"
      }
    }
    return nil
  }

  private func recordFailure(_ message: String) {
    queue.async { [self] in
      if failure == nil { failure = message }
    }
  }

  private func luma(_ rep: NSBitmapImageRep) throws -> Data {
    guard let image = rep.cgImage, image.width > 0, image.height > 0 else {
      throw CocoaError(.fileWriteUnknown)
    }
    let scaled = Double(width) * Double(image.height) / Double(image.width)
    if height == 0 { height = max(1, Int(scaled.rounded())) }
    guard
      let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
      let base = context.data?.assumingMemoryBound(to: UInt8.self)
    else { throw CocoaError(.fileWriteUnknown) }
    context.interpolationQuality = .medium
    // Every frame has the first one's size. A later size, such as a sheet's, is fitted inside it.
    var target = CGRect(x: 0, y: 0, width: width, height: height)
    if Int(scaled.rounded()) != height {
      let scale = min(1, Double(height) / scaled)
      let size = CGSize(width: Double(width) * scale, height: scaled * scale)
      target = target.insetBy(
        dx: (target.width - size.width) / 2, dy: (target.height - size.height) / 2)
    }
    context.draw(image, in: target)
    var gray = Data(count: width * height)
    let (columns, rows, stride) = (width, height, context.bytesPerRow)
    gray.withUnsafeMutableBytes { out in
      for y in 0..<rows {
        for x in 0..<columns {
          let p = base + y * stride + x * 4
          out[y * columns + x] = UInt8((Int(p[0]) * 3 + Int(p[1]) * 6 + Int(p[2])) / 10)
        }
      }
    }
    return gray
  }

  func discard() {
    queue.async { [self] in
      guard !closed else { return }
      closed = true
      try? file.close()
    }
  }

  private func finishOnQueue() -> (frames: Int, dropped: Int, failure: String?) {
    if !closed {
      closed = true
      do {
        try file.close()
      } catch {
        failure = failure ?? "could not close frames.gray: \(error.localizedDescription)"
      }
    }
    if let failure { return (frames.count, dropped, failure) }
    let first = frames.first?.atMs ?? 0
    let record: [String: Any] = [
      "width": width, "height": height,
      "dropped": dropped,
      "startWallMs": first, "times": frames.map { $0.atMs - first },
      "frames": frames.map {
        ["atMs": $0.atMs, "revision": $0.revision, "applyMs": $0.applyMs] as [String: Any]
      },
    ]
    do {
      try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]).write(
        to: dir.appendingPathComponent("frames.json"), options: .atomic)
    } catch {
      failure = "could not write frames.json: \(error.localizedDescription)"
    }
    return (frames.count, dropped, failure)
  }

  /// Drains pending frames on `queue`, closes `frames.gray`, publishes `frames.json` only on
  /// success, and invokes `completion` on `queue`.
  func finish(_ completion: @escaping (Int, Int, String?) -> Void) {
    queue.async { [self] in
      let result = finishOnQueue()
      completion(result.frames, result.dropped, result.failure)
    }
  }

  /// Synchronous drain used only when the host is tearing down.
  func finishSync() -> (frames: Int, dropped: Int, failure: String?) {
    queue.sync { finishOnQueue() }
  }
}

private func macControlNowMs() -> Double { Date().timeIntervalSince1970 * 1000 }

/// Interactive CLI session socket server for `exact open macos /` -> `show` -> `press` -> `type`
/// -> `close` (`LLP 1252` Slice 2). Speaks newline-delimited JSON commands over an `AF_UNIX`
/// domain socket supplied via `--exact-control-socket <path>` without touching any global state (`P12`).
final class MacControlServer {
  private weak var host: SessionView?
  private let socketPath: String
  private let ioQueue = DispatchQueue(label: "exact.macos.control.io", qos: .userInitiated)
  private var acceptSource: DispatchSourceRead?
  private var trace: MacControlTrace?

  init(socketPath: String, host: SessionView) {
    self.socketPath = socketPath
    self.host = host
  }

  deinit {
    stop()
  }

  private func setOption<T>(_ fd: Int32, _ key: Int32, _ value: T) {
    withUnsafeBytes(of: value) { bytes in
      _ = setsockopt(fd, SOL_SOCKET, key, bytes.baseAddress, socklen_t(bytes.count))
    }
  }

  func start() {
    unlink(socketPath)
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return }
    func fail(_ message: String) {
      fputs("exact-macos control server: \(message)\n", stderr)
      close(fd)
    }
    setOption(fd, SO_NOSIGPIPE, Int32(1))
    let flags = fcntl(fd, F_GETFL, 0)
    if flags >= 0 { _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK) }
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
    let length = socketPath.utf8.count
    guard length < maxLen else {
      return fail(
        "socket path length \(length) exceeds sun_path limit \(maxLen - 1): \(socketPath)")
    }
    withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: socketPath.utf8) }
    let len = socklen_t(MemoryLayout<sockaddr_un>.size)
    let bound = withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, len) }
    }
    guard bound == 0, listen(fd, 8) == 0 else {
      return fail("bind/listen failed for \(socketPath): errno=\(errno)")
    }
    let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: ioQueue)
    src.setEventHandler { [weak self] in self?.acceptClient(fd) }
    src.setCancelHandler { close(fd) }
    acceptSource = src
    src.resume()
  }

  func stop() {
    acceptSource?.cancel()
    acceptSource = nil
    unlink(socketPath)
    if let active = trace {
      trace = nil
      if let failure = active.finishSync().failure {
        fputs("exact-macos control server: \(failure)\n", stderr)
      }
    }
  }

  private func acceptClient(_ fd: Int32) {
    while case let clientFd = accept(fd, nil, nil), clientFd >= 0 {
      // On macOS/BSD, `accept()` inherits `O_NONBLOCK` from the listening socket. Clear it so off-main
      // blocking reads honor `SO_RCVTIMEO` instead of failing immediately with `EAGAIN` (`Wave 5d Bug #1`).
      let cflags = fcntl(clientFd, F_GETFL, 0)
      if cflags >= 0 && (cflags & O_NONBLOCK) != 0 {
        _ = fcntl(clientFd, F_SETFL, cflags & ~O_NONBLOCK)
      }
      setOption(clientFd, SO_NOSIGPIPE, Int32(1))
      let timeout = timeval(tv_sec: 5, tv_usec: 0)
      setOption(clientFd, SO_RCVTIMEO, timeout)
      setOption(clientFd, SO_SNDTIMEO, timeout)
      handleClientOffMain(clientFd)
    }
  }

  private static func retryInterrupted(_ operation: () -> Int) -> Int {
    var count: Int
    repeat {
      count = operation()
    } while count < 0 && errno == EINTR
    return count
  }

  private func handleClientOffMain(_ clientFd: Int32) {
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      // Perform blocking socket reads off `.main` and off the accept queue so a slow client never
      // stalls the AppKit run loop or other clients.
      var requestBytes = Data()
      var buf = [UInt8](repeating: 0, count: 8_192)
      while requestBytes.count < 65_536 {
        let limit = min(buf.count, 65_536 - requestBytes.count)
        let n = Self.retryInterrupted { read(clientFd, &buf, limit) }
        guard n > 0 else { break }
        requestBytes.append(contentsOf: buf[..<n])
        if buf[..<n].contains(0x0A) { break }
      }
      // Frame NDJSON at the first newline so pipelined clients parse cleanly.
      let end = requestBytes.firstIndex(of: 0x0A) ?? requestBytes.endIndex
      let parsed = try? JSONSerialization.jsonObject(with: requestBytes[..<end]) as? Message
      DispatchQueue.main.async { [weak self] in
        let respond: (Message) -> Void = { reply in
          DispatchQueue.global(qos: .userInitiated).async {
            Self.writeReplyAndClose(clientFd, reply: reply)
          }
        }
        guard let self else { return respond(Self.failure("host closed")) }
        self.handleRequest(parsed, reply: respond)
      }
    }
  }

  private static func writeReplyAndClose(_ clientFd: Int32, reply: Message) {
    defer { close(clientFd) }
    guard var out = try? JSONSerialization.data(withJSONObject: reply, options: [.sortedKeys])
    else { return }
    out.append(0x0A)
    out.withUnsafeBytes { ptr in
      guard let base = ptr.baseAddress else { return }
      var written = 0
      while written < ptr.count {
        let n = retryInterrupted { write(clientFd, base + written, ptr.count - written) }
        guard n > 0 else { break }
        written += n
      }
    }
  }

  private typealias Message = [String: Any]

  private static func failure(_ reason: String) -> Message {
    ["ok": false, "error": reason]
  }

  private static func jsonNumber(_ value: Any) -> Double? {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
    let number = n.doubleValue
    return number.isFinite ? number : nil
  }

  @MainActor
  private func handleRequest(_ request: Message?, reply: @escaping (Message) -> Void) {
    guard let cmd = request else { return reply(Self.failure("invalid request")) }
    guard let host else { return reply(Self.failure("host closed")) }
    if (cmd["op"] as? String) == "trace", (cmd["action"] as? String) == "stop" {
      guard let trace else { return reply(Self.failure("trace not started")) }
      host.revisionCommitted = nil
      self.trace = nil
      _ = trace.capture(host, always: true)
      trace.finish { frames, dropped, failure in
        if let failure {
          reply(Self.failure(failure))
        } else {
          reply(["ok": true, "frames": frames, "dropped": dropped, "dir": trace.dir.path])
        }
      }
      return
    }
    reply(handleSyncRequest(cmd, host: host))
  }

  @MainActor
  private func handleSyncRequest(_ cmd: Message, host: SessionView) -> Message {
    func currentURL() -> String { host.session.map { queryAppSessionURL($0) } ?? "/" }
    func show(_ ok: Bool) -> Message {
      let url = currentURL()
      let texts =
        host.snapshot.map { scene in
          scene.all.compactMap { id in
            let text = scene.text(id)
            return text.isEmpty ? nil : text
          }
        } ?? []
      return [
        "ok": ok,
        "url": url,
        "revision": host.snapshot?.header.revision ?? 0,
        "view_count": host.views.count,
        "texts": texts,
      ]
    }

    func open(_ url: String) -> Message {
      guard let session = host.session else { return Self.failure("session not ready") }
      let ok = Array(url.utf8).withUnsafeBufferPointer {
        exact_session_open(session, $0.baseAddress, $0.count)
      }
      if ok { host.take() }
      return show(ok)
    }
    func revision() -> UInt64 { host.snapshot?.header.revision ?? 0 }
    func absolute(_ key: String) -> URL? {
      (cmd[key] as? String).flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
    }
    func startTrace() -> Message {
      guard trace == nil else { return Self.failure("trace already started") }
      guard let dir = absolute("dir") else { return Self.failure("dir must be an absolute path") }
      let width: Int =
        cmd["width"].map { Self.jsonNumber($0).flatMap(Int.init(exactly:)) ?? 0 } ?? 720
      guard (1...8192).contains(width) else {
        return Self.failure("width must be an integer from 1 to 8192")
      }
      do {
        let started = try MacControlTrace(dir: dir, width: width)
        if let failure = started.capture(host, always: true) {
          started.discard()
          return Self.failure(failure)
        }
        trace = started
        host.revisionCommitted = { [weak host, weak started] in
          if let host { _ = started?.capture(host) }
        }
        return ["ok": true, "dir": dir.path, "width": width]
      } catch {
        return Self.failure("could not start the trace: \(error.localizedDescription)")
      }
    }
    let testId = cmd["testId"] as? String
    func target() -> UInt32? {
      guard let testId else { return nil }
      return host.testIds.first(where: { $0.value == testId })?.key
    }
    func control() -> NSView? { target().flatMap { host.views[$0] } }
    func field() -> UInt32? { testId.flatMap(host.nodeByTestId) }
    func rectJSON(_ rect: CGRect) -> Message {
      [
        "x": Double(rect.origin.x),
        "y": Double(rect.origin.y),
        "width": Double(rect.size.width),
        "height": Double(rect.size.height),
      ]
    }
    func scrollJSON(_ scroll: NSScrollView) -> Message {
      let clip = scroll.contentView
      return [
        "offsetY": Double(clip.bounds.minY + clip.contentInsets.top),
        "contentHeight": Double(clip.documentRect.height),
        "viewportHeight": Double(clip.bounds.height),
      ]
    }
    func scrollView(for view: NSView) -> NSScrollView? {
      if let scroll = view as? NSScrollView { return scroll }
      if let child = view.subviews.first(where: { $0 is NSScrollView }) as? NSScrollView {
        return child
      }
      return view.enclosingScrollView
    }
    let op = cmd["op"] as? String ?? ""
    switch op {
    case "ping":
      return ["ok": true, "host": "macos"]
    case "open":
      return open(cmd["url"] as? String ?? "/")
    case "show":
      return show(true)
    case "press":
      guard let id = target() else { return Self.failure("unknown testId") }
      return show(host.performAccessiblePress(id))
    case "type":
      guard let value = cmd["text"] as? String, let id = field()
      else { return Self.failure("unknown field testId") }
      return show(host.postScriptText(id, value))
    case "scroll":
      guard let id = target() else { return Self.failure("unknown scroll testId") }
      let rawOffset = cmd["offset"]
      let rawDeltaY = cmd["deltaY"]
      let rawY = cmd["y"]
      let scrollArgCount = [rawOffset != nil, rawDeltaY != nil, rawY != nil].filter { $0 }.count
      guard scrollArgCount <= 1 else {
        return Self.failure("scroll takes at most one of offset, deltaY or y")
      }
      if let rawDeltaY {
        // As on the web, a positive delta scrolls towards the end. AppKit's sign is the reverse.
        guard let delta = Self.jsonNumber(rawDeltaY),
          let wheel = Int32(exactly: -delta.rounded()),
          let scroll = host.views[id] as? NSScrollView,
          let event = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: wheel, wheel2: 0,
            wheel3: 0
          ).flatMap(NSEvent.init(cgEvent:))
        else { return Self.failure("invalid deltaY or scroll testId") }
        scroll.scrollWheel(with: event)
        return show(true)
      }
      let offset: Double
      if let raw = rawOffset ?? rawY {
        guard let value = Self.jsonNumber(raw) else {
          return Self.failure("scroll offset must be a number")
        }
        offset = value
      } else {
        offset = 0
      }
      let ok = scriptAppScroll(host, id, offset)
      if ok { _ = scriptAppScrollSettle(host, id) }
      return show(ok)
    case "url":
      if let url = cmd["url"] as? String, !url.isEmpty, host.session != nil { return open(url) }
      return ["ok": true, "url": currentURL()]
    case "key":
      let chars = (cmd["key"] as? String) ?? (cmd["chars"] as? String) ?? ""
      let code = UInt16((cmd["keyCode"] as? NSNumber)?.intValue ?? 0)
      guard !chars.isEmpty || code != 0,
        let ev = NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime,
          windowNumber: host.window?.windowNumber ?? 0, context: nil, characters: chars,
          charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)
      else { return Self.failure("invalid key") }
      return show(host.dispatchMacKeyEvent(ev))
    case "submit":
      guard let id = field() else { return Self.failure("unknown field testId") }
      return show(deliverAppFieldSubmit(host, id))
    case "contextmenu":
      guard let id = target(), let v = host.views[id] else { return Self.failure("unknown testId") }
      let pt = v.convert(NSPoint(x: v.bounds.midX, y: v.bounds.midY), to: host)
      var res = show(host.triggerContextMenu(for: id, at: pt))
      res["items"] = host.lastContextMenuItems.map(\.title)
      return res
    case "select":
      guard let value = cmd["value"] as? String, let v = control()
      else { return Self.failure("unknown select testId") }
      return show(scriptMacSelectControl(v, value))
    case "toggle":
      guard let v = control() else { return Self.failure("unknown control testId") }
      return show(scriptMacToggleControl(v))
    case "range":
      let value =
        (cmd["value"] as? String) ?? (cmd["value"] as? NSNumber).map { String($0.doubleValue) }
      guard let value, let v = control() else { return Self.failure("unknown range testId") }
      return show(scriptMacRangeControl(v, value))
    case "snapshot":
      guard let path = absolute("path") else {
        return Self.failure("path must be an absolute path")
      }
      do {
        let (rep, _, incompleteMetal) = try host.captureSnapshot()
        if incompleteMetal { return Self.failure("incomplete metal capture") }
        try host.writeSnapshotPNG(rep, to: path)
      } catch {
        return Self.failure("could not save the snapshot: \(error.localizedDescription)")
      }
      return ["ok": true, "revision": revision(), "atMs": macControlNowMs()]
    case "trace":
      switch cmd["action"] as? String {
      case "start": return startTrace()
      default: return Self.failure("trace action must be start or stop")
      }
    case "metrics":
      return [
        "ok": true, "revision": revision(), "atMs": macControlNowMs(),
        "lastApplyMs": host.lastApplyMs, "commits": host.commitCount,
      ]
    case "resize":
      guard let width = cmd["width"].flatMap(Self.jsonNumber),
        let height = cmd["height"].flatMap(Self.jsonNumber),
        width > 0, height > 0
      else { return Self.failure("resize width and height must be positive numbers") }
      guard let window = host.window else { return Self.failure("window not ready") }
      window.setContentSize(NSSize(width: width, height: height))
      host.layoutSubtreeIfNeeded()
      return show(true)
    case "layout":
      host.layoutSubtreeIfNeeded()
      if let rawTestId = cmd["testId"], !(rawTestId is NSNull) {
        guard let id = target(), let view = host.views[id] else {
          return Self.failure("unknown testId")
        }
        var reply: Message = [
          "ok": true,
          "frame": rectJSON(view.convert(view.bounds, to: host)),
        ]
        if let scroll = scrollView(for: view) {
          reply["scroll"] = scrollJSON(scroll)
        }
        return reply
      }
      let scrollViews: [Message] = host.views
        .sorted { $0.key < $1.key }
        .compactMap { id, view in
          guard let scroll = view as? NSScrollView else { return nil }
          var entry: Message = [
            "frame": rectJSON(scroll.convert(scroll.bounds, to: host)),
            "scroll": scrollJSON(scroll),
          ]
          if let name = host.testIds[id] { entry["testId"] = name }
          return entry
        }
      return [
        "ok": true,
        "frame": rectJSON(host.bounds),
        "scrollViews": scrollViews,
      ]
    case "back":
      return show(host.performNavigationBack())
    case "close":
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { NSApp.terminate(nil) }
      return ["ok": true]
    default:
      return Self.failure("unknown op \(op)")
    }
  }
}
