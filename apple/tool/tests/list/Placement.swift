import CoreGraphics
import Foundation
import QuartzCore

// Drive the actual placement hooks with a scroll view and the main queue under test control.
@MainActor enum DispatchQueue {
  static let main = Queue()
  final class Queue {
    var work = [() -> Void]()
    func async(_ block: @escaping () -> Void) { work.append(block) }
    func drain() {
      while !work.isEmpty { work.removeFirst()() }
    }
  }
}

/// A layer no view owns: a position change animates unless its transaction disables actions.
final class SceneLayer: CALayer {
  override var position: CGPoint {
    willSet {
      if watching && !CATransaction.disableActions() { animated = true }
    }
  }
  nonisolated(unsafe) var watching = false
  nonisolated(unsafe) var animated = false
}
class UIView {
  let layer: CALayer
  let tag: Int
  init(_ tag: Int, layer: CALayer = CALayer()) { (self.tag, self.layer) = (tag, layer) }
}
class UIScrollView: UIView {
  var across = false
  var subviews: [UIView] = []
  var isDragging = false, isTracking = false, isDecelerating = false
  var contentOffset = CGPoint.zero
  var contentSize = CGSize(width: 200, height: 600) {
    didSet {
      if watching && !CATransaction.disableActions() { animated = true }
      if !isDragging { clamp() }
    }
  }
  var watching = false, animated = false
  func clamp() {
    let end = contentSize.height - bounds.height + adjustedContentInset.bottom
    contentOffset.y = min(contentOffset.y, max(-adjustedContentInset.top, end))
  }
  var bounds = CGRect(x: 0, y: 0, width: 200, height: 100)
  var adjustedContentInset = (
    top: CGFloat(0), bottom: CGFloat(0), left: CGFloat(0), right: CGFloat(0)
  )
  var didScroll: (() -> Void)?
  func setContentOffset(_ point: CGPoint, animated: Bool) {
    contentOffset = point
    didScroll?()
  }
}
/// UIKit ends an animation when a second write replaces its destination.
final class CompletionScroll: UIScrollView {
  var animatingOffset = false
  override func setContentOffset(_ point: CGPoint, animated: Bool) {
    animatingOffset = animated
    super.setContentOffset(point, animated: animated)
  }
}
func listAcross(_ scroll: UIScrollView) -> Bool { scroll.across }
func mainAxis(_ scroll: UIScrollView) -> (offset: Double, maximum: Double, across: Bool) {
  let inset = scroll.adjustedContentInset
  if scroll.across {
    return (
      scroll.contentOffset.x + inset.left,
      scroll.contentSize.width - scroll.bounds.width + inset.left + inset.right, true
    )
  }
  return (
    Double(scroll.contentOffset.y + inset.top),
    Double(scroll.contentSize.height - scroll.bounds.height + inset.top + inset.bottom), false
  )
}

struct ExactSceneTarget {
  let revision: UInt64
  let node: UInt32
  let generation: UInt32
}
struct ExactSceneScrollPlacement {
  var node: UInt32 = 7
  let sequence: UInt32
  let kind: UInt32
  let input_epoch: UInt32
  let run: UInt32
  var total: Float = 25
}
struct Revision {
  let presented: [UInt32] = [7]
  var scroll_placements: [ExactSceneScrollPlacement] = []
}
enum Table { case scrollplacement }
final class Snapshot {
  struct Node {
    var generation: UInt32 = 1
    var x: Float = 0, width: Float = 0
    var y: Float = 0
    var height: Float = 0
  }
  var wrappers = [UInt32: Node]()
  var parents = [UInt32: UInt32]()
  func children(_ id: UInt32) -> [UInt32] {
    if !parents.isEmpty { return parents.keys.filter { parents[$0] == id }.sorted() }
    if id == 7 { return wrappers.keys.sorted { wrappers[$0]!.y < wrappers[$1]!.y } }
    return wrappers[id] == nil ? [] : [id + 1]
  }
  var header = (session: UInt64(1), generation: UInt32(1), revision: UInt64(1))
  var mounted: Node? = Node()
  var row: ExactSceneScrollPlacement?
  var size = CGSize(width: 200, height: 600)
  func node(_ id: UInt32) -> Node? { id == 7 ? mounted : wrappers[id] }
  func parent(_ id: UInt32) -> Int64 { wrappers[id] == nil ? -1 : Int64(parents[id] ?? 7) }
  func row(_ id: UInt32, _ table: Table) -> ExactSceneScrollPlacement? { row }
}
@MainActor func scrollsLeft(_ view: SessionView, _: UInt32) -> Bool { view.leftward }
@MainActor final class SessionView {
  var leftward = false
  let session = UnsafeMutableRawPointer(bitPattern: 1)
  var snapshot: Snapshot? = Snapshot()
  var views: [UInt32: UIView] = [7: UIScrollView(7)]
  func sessionError() -> String { "unexpected refusal" }
  func refuse(_ message: String) { fatalError(message) }
  struct Report { var interactive = false }
  struct Reports {
    var pending = [UInt32: Report]()
    var skipped = Set<UInt32>()
    var applying = false
  }
  var reports = Reports()
  var holding = false
  var removeAtTake = false
  var recycleOnFlush = false
  var sent = [CGFloat]()
  func enqueueScroll(_ scroll: UIScrollView, allowQuiet: Bool, interactive: Bool) {
    sent.append(scroll.contentOffset.y)
    reports.pending[7] = Report(interactive: interactive)
  }
  func flushReports(finishedOnly: Bool = false) {
    if finishedOnly && reports.pending[7]?.interactive == true { return }
    guard reports.pending.removeValue(forKey: 7) != nil else { return }
    if recycleOnFlush {
      snapshot?.mounted = Snapshot.Node(generation: 2)
      return
    }
    removeAtTake = true
    take()
  }
  func take() {
    guard !holding else { return }
    if removeAtTake {
      removeAtTake = false
      snapshot?.row = nil
      noteListPlacementsHook(self, Revision())
      applyListPlacementsHook(self)
      return
    }
    finishListRestHook(self)
  }
}
var replaying = false
var answers = [(sequence: UInt32, run: UInt32, moved: Double, offset: Double, cancelled: Bool)]()
@MainActor func exact_session_placed(
  _ session: UnsafeMutableRawPointer, _ identity: UInt64, _ generation: UInt32,
  _ target: UnsafePointer<ExactSceneTarget>, _ sequence: UInt32, _ epoch: UInt32, _ run: UInt32,
  _ applied: Double, _ moved: Double, _ offset: Double, _ cancelled: Bool
) -> Bool {
  if replaying {
    print("ack", sequence, epoch, run, applied, moved, offset, cancelled ? 1 : 0)
  }
  answers.append((sequence, run, moved, offset, cancelled))
  return true
}
var windowed = Set<UInt32>()
@MainActor func exact_session_windowed_list(_: UnsafeMutableRawPointer, _ node: UInt32) -> Bool {
  windowed.contains(node)
}

@MainActor func exact_session_list_coast(
  _ session: UnsafeMutableRawPointer, _ id: UInt32, _ lo: inout Double, _ hi: inout Double
) -> Bool {
  (lo, hi) = (-.infinity, 888.9)
  return true
}

@MainActor func check(_ condition: Bool, _ reason: String) {
  if !condition {
    print(reason)
    exit(1)
  }
}

@MainActor func loadPicture() {
  for (offset, above) in [(CGFloat(30), false), (60, true)] {
    let view = SessionView()
    let scroll = view.views[7] as! UIScrollView
    view.snapshot!.wrappers = [20: Snapshot.Node(y: 40, height: 40)]
    scroll.isDragging = true
    beginListGestureHook(view, scroll)
    scroll.contentOffset.y = offset
    view.reports.skipped = [7]
    reportListsHook(view, above: [20])
    check(
      view.sent == (above ? [offset] : []),
      "a picture at 40 loaded for a reader at \(offset), who sent \(view.sent)")
  }
}

@MainActor func exercise() {
  loadPicture()
  let view = SessionView()
  let scroll = view.views[7] as! UIScrollView
  let snapshot = view.snapshot!
  func hasGesture() -> Bool { listGestureHook(view, 7, snapshot.mounted!.generation) }
  func place(_ sequence: UInt32, kind: UInt32 = 0, run: UInt32 = 1) {
    view.snapshot!.row = ExactSceneScrollPlacement(
      sequence: sequence, kind: kind, input_epoch: 0, run: kind == 0 ? 0 : run)
    noteListPlacementsHook(view, Revision())
    applyListPlacementsHook(view)
  }

  check(!hasGesture(), "idle prefetch lost its lead")
  scroll.isDragging = true
  beginListGestureHook(view, scroll)
  check(hasGesture(), "travel before the first request included prefetch lead")
  check(!listCoastHook(view, 7, 2, 890, 0), "recycled list used a previous gesture")
  check(!listCoastHook(view, 7, 1, 890, 1125), "a projection consumed the coast report")
  check(!listCoastHook(view, 7, 1, 880, 0), "reported inside the coast interval")
  check(listCoastHook(view, 7, 1, 890, 0), "missed the first slow sample outside the interval")
  check(!listCoastHook(view, 7, 1, 900, 0), "an unchanged revision triggered a second report")
  snapshot.header.revision += 1
  check(listCoastHook(view, 7, 1, 900, 0), "a new revision lost its coast report")
  place(1, kind: 1)
  check(scroll.contentOffset.y == 0, "a drag must defer the correction")
  scroll.isDragging = false
  resumeListPlacementsHook(view, scroll)
  check(hasGesture(), "the final drag sample included prefetch lead")
  snapshot.mounted = Snapshot.Node(generation: 2)
  check(!hasGesture(), "a replacement inherited the previous drag")
  place(1)
  check(scroll.contentOffset.y == 500, "a reused node inherited a stale gesture epoch")

  beginListGestureHook(view, scroll)
  let before = answers.count
  DispatchQueue.main.drain()
  check(answers.count == before, "a recycled view ended a new gesture")
  resumeListPlacementsHook(view, scroll)
  beginListGestureHook(view, scroll)
  let started = answers.count
  DispatchQueue.main.drain()
  check(answers.count == started, "a previous gesture ended the active one")
  resumeListPlacementsHook(view, scroll)
  DispatchQueue.main.drain()
  check(!hasGesture(), "a completed drag still held back prefetch")
  check(answers.count == started + 1, "the active gesture never ended")

  view.snapshot = Snapshot()
  scroll.contentOffset.y = 0
  scroll.isTracking = true
  place(1)
  check(scroll.contentOffset.y == 500, "a resting touch has no drag-end callback")
  check(answers.last?.moved == 500, "the answer lost the jump to the end")
  scroll.isTracking = false
  scroll.contentOffset.y = 200
  var synchronous = 0
  scroll.didScroll = {
    synchronous += 1
    check(view.reports.applying, "the delegate could report an offset before its answer")
  }
  place(2, kind: 1)
  place(2, kind: 1)
  scroll.didScroll = nil
  check(synchronous == 1 && !view.reports.applying, "the write did not restore scroll reporting")
  check(scroll.contentOffset.y == 225, "a deferred offset crossed mounts or a sequence ran twice")

  beginListGestureHook(view, scroll)
  scroll.isDecelerating = true
  place(3, kind: 1, run: 2)
  check(scroll.contentOffset.y == 225, "deceleration must defer a correction")
  scroll.contentOffset.y = 50
  place(4, kind: 1, run: 3)
  scroll.isDecelerating = false
  resumeListPlacementsHook(view, scroll)
  DispatchQueue.main.drain()
  check(scroll.contentOffset.y == 75, "a fresh run inherited the previous anchor")

  // A revision awaiting acknowledgement can hide a cancellation in core.
  // The old acknowledgement can also schedule its take behind the rest callback.
  for held in [false, true] {
    view.snapshot = Snapshot()
    scroll.contentOffset.y = 40
    beginListGestureHook(view, scroll)
    place(1, kind: 1)
    view.holding = held
    if held { view.removeAtTake = true } else { view.reports.pending[7] = .init() }
    resumeListPlacementsHook(view, scroll)
    DispatchQueue.main.drain()
    if held {
      applyListPlacementsHook(view)
      view.holding = false
      view.take()
    }
    check(scroll.contentOffset.y == 40, "applied a correction retired while the finger was down")
    check(!view.removeAtTake, "the outstanding revision was never taken")
  }

  view.snapshot = Snapshot()
  beginListGestureHook(view, scroll)
  place(1, kind: 1)
  view.holding = true
  resumeListPlacementsHook(view, scroll)
  DispatchQueue.main.drain()
  beginListGestureHook(view, scroll)
  view.holding = false
  view.take()
  applyListPlacementsHook(view)
  check(scroll.contentOffset.y == 40, "the prior rest interrupted a new gesture")
  resumeListPlacementsHook(view, scroll)
  DispatchQueue.main.drain()
  check(scroll.contentOffset.y == 65, "a surviving correction never landed")

  view.snapshot = Snapshot()
  beginListGestureHook(view, scroll)
  view.reports.pending[7] = .init(interactive: true)
  view.recycleOnFlush = true
  let count = answers.count
  resumeListPlacementsHook(view, scroll)
  DispatchQueue.main.drain()
  check(view.reports.pending[7] == nil, "the last scroll sample did not reach the list")
  check(answers.count == count, "a recycled node answered for the previous mount")
  view.recycleOnFlush = false

  // The edit happened at 300. Delivery can lag by 75 points and a
  // reversal can travel 125 points from there without leaving the anchor.
  view.snapshot = Snapshot()
  scroll.contentOffset.y = 300
  beginListGestureHook(view, scroll)
  scroll.contentOffset.y = 375
  place(1, kind: 1)
  scroll.contentOffset.y = 250
  resumeListPlacementsHook(view, scroll)
  DispatchQueue.main.drain()
  check(scroll.contentOffset.y == 275, "a reversal inside the anchor window lost its correction")
  check(answers.last?.cancelled == false, "delivery became a second travel origin")

  // The controller can change its top inset before a drag settles. The list
  // reports distance from its adjusted origin throughout the gesture.
  func move(_ from: CGFloat, _ to: CGFloat, by distance: CGFloat, expected: CGFloat) {
    view.snapshot = Snapshot()
    scroll.adjustedContentInset.top = from
    scroll.contentOffset.y = 300 - from
    beginListGestureHook(view, scroll)
    place(1, kind: 1)
    scroll.adjustedContentInset.top = to
    scroll.contentOffset.y = 300 + distance - to
    place(2, kind: 1)
    check(mainAxis(scroll).offset == 300 + distance, "placement interrupted the drag")
    let before = answers.count
    resumeListPlacementsHook(view, scroll)
    DispatchQueue.main.drain()
    let rest = answers[before]
    check(rest.sequence == 0 && rest.offset == Double(300 + distance), "rest used the raw origin")
    check(mainAxis(scroll).offset == expected, "the top inset changed the anchor decision")
    check(answers.last?.sequence == 2, "lost the correction after a long drag")
    check(answers.last?.offset == Double(expected), "the answer used the raw origin")
    check(answers.last?.cancelled == false, "delivery overrode the placement decision")
  }
  move(40, 0, by: 90, expected: 415)
  move(0, 40, by: 110, expected: 435)
  move(40, 0, by: 100, expected: 425)
  move(0, 40, by: -90, expected: 235)
  move(40, 0, by: -110, expected: 215)
  move(0, 40, by: -100, expected: 225)

  view.snapshot = Snapshot()
  scroll.adjustedContentInset.top = 0
  scroll.contentOffset.y = 100
  beginListGestureHook(view, scroll)
  place(1, kind: 1)
  check(!listMovementHook(view, scroll, true, false), "a range update became movement")
  check(revealListStartHook(view, scroll), "a tap below the start was refused")
  scroll.contentOffset.y = 0
  resumeListPlacementsHook(view, scroll)
  DispatchQueue.main.drain()
  check(scroll.contentOffset.y == 0, "the passive correction overrode a trip to the start")
  check(
    answers.contains { $0.sequence == 1 && $0.offset == 125 }, "the reveal left a pending total")

  // A synchronous delegate can present another edit before the first write returns.
  view.snapshot = Snapshot()
  scroll.contentOffset.y = 200
  scroll.didScroll = {
    scroll.didScroll = nil
    place(2, kind: 1, run: 5)
  }
  let recorded = answers.count
  place(1, kind: 1, run: 4)
  let replies = answers.dropFirst(recorded).sorted { $0.sequence < $1.sequence }
  check(replies.map(\.sequence) == [1, 2], "the newer edit replaced an outstanding answer")
  check(replies.map(\.run) == [4, 5], "an answer named the wrong displacement run")
  check(scroll.contentOffset.y == 250, "a nested placement lost a correction")
}
exercise()

@MainActor func shrink(duringDrag: Bool, recycle: Bool = false, withdraw: Bool = false) {
  let view = SessionView()
  let scroll = view.views[7] as! UIScrollView
  let snapshot = view.snapshot!
  let drawing = SceneLayer()
  let row = UIView(8, layer: drawing)
  // The harness lays the row out; only the host's own moves are watched.
  func lay(_ y: CGFloat) {
    drawing.watching = false
    drawing.position.y = y
    drawing.watching = true
  }
  // The applier sets the range the host returns; only the host's own resizes are watched.
  func resize() {
    scroll.watching = false
    scroll.contentSize = listSizeHook(view, scroll, 7, snapshot.size)
    scroll.watching = true
  }
  var jumped = false
  scroll.didScroll = { jumped = jumped || !CATransaction.disableActions() }
  defer {
    check(!drawing.animated && !jumped, "the settle animated away from its offset")
    check(!scroll.animated, "the settle animated its content range")
  }
  let indicator = UIView(0)
  view.views[8] = row
  scroll.subviews = [row, indicator]
  indicator.layer.position.y = 510
  scroll.contentOffset.y = 450
  if duringDrag {
    scroll.isDragging = true
    beginListGestureHook(view, scroll)
    // Measurements above and below the reader can offset each other.
    snapshot.row = ExactSceneScrollPlacement(
      sequence: 1, kind: 1, input_epoch: 1, run: 1, total: -10)
    noteListPlacementsHook(view, Revision())
    lay(460)
    resize()
    stageListPlacementsHook(view)
    applyListPlacementsHook(view)
    check(row.layer.position.y == 470, "a measurement moved the row before the resize")
  } else {
    scroll.contentOffset.y += 30
  }

  // Remove 200 points above the reader and append 40 below.
  snapshot.size.height = 440
  snapshot.row = ExactSceneScrollPlacement(
    sequence: 2, kind: 1, input_epoch: 1, run: 1, total: -200)
  noteListPlacementsHook(view, Revision())
  lay(270)
  resize()
  stageListPlacementsHook(view)
  check(row.layer.position.y == 470, "the frame before acknowledgement lost the reading row")
  var beforePlacement = scroll.contentOffset.y
  applyListPlacementsHook(view)
  if duringDrag {
    check(scroll.contentOffset.y == 450, "the replacement interrupted a drag")
    check(
      CATransform3DIsIdentity(scroll.layer.sublayerTransform) && indicator.layer.position.y == 510,
      "the resize moved UIKit's scroll indicator")
    check(row.layer.position.y == 470, "the reading row left the screen during the drag")
    if recycle {
      snapshot.mounted = Snapshot.Node(generation: 2)
      snapshot.row = nil
      noteListPlacementsHook(view, Revision())
      check(row.layer.position.y == 270, "a new mount inherited displaced rows")
      return
    }
    if withdraw {
      scroll.isDragging = false
      snapshot.row = nil
      noteListPlacementsHook(view, Revision())
      applyListPlacementsHook(view)
      check(scroll.contentSize == snapshot.size, "a withdrawn placement kept the old end")
      check(scroll.contentOffset.y == 340, "the shorter range did not clamp the offset")
      check(row.layer.position.y == 270, "a withdrawn placement left rows displaced")
      return
    }
    noteListPlacementsHook(view, Revision())
    stageListPlacementsHook(view)
    applyListPlacementsHook(view)
    check(row.layer.position.y == 470, "a second revision moved the reading row twice")
    scroll.contentOffset.y += 30
    scroll.isDragging = false
    scroll.clamp()
    beforePlacement = scroll.contentOffset.y
    resumeListPlacementsHook(view, scroll)
    DispatchQueue.main.drain()
  }
  check(
    scroll.contentOffset.y == 280, "a shorter list lost its reader at \(scroll.contentOffset.y)")
  check(row.layer.position.y == 270, "the drag left rows displaced")
  check(scroll.contentSize == snapshot.size, "the old end remained reachable")
  check(answers.last?.offset == 280 && answers.last?.cancelled == false, "the anchor was cancelled")
  check(
    answers.last?.moved == Double(280 - beforePlacement),
    "the answer used the run total instead of the native shift")
}
/// Rows above the reader are measured again before the next revision, and a row mounts.
@MainActor func shiftAgain() {
  let view = SessionView()
  let scroll = view.views[7] as! UIScrollView
  let snapshot = view.snapshot!
  let first = UIView(8)
  let second = UIView(9)
  view.views[8] = first
  view.views[9] = second
  scroll.subviews = [first]
  scroll.contentOffset.y = 450
  scroll.isDragging = true
  beginListGestureHook(view, scroll)
  func stage(_ sequence: UInt32, _ total: Float) {
    snapshot.row = ExactSceneScrollPlacement(
      sequence: sequence, kind: 1, input_epoch: 1, run: 1, total: total)
    stageListPlacementsHook(view)
  }
  snapshot.row = ExactSceneScrollPlacement(
    sequence: 1, kind: 1, input_epoch: 1, run: 1, total: 20)
  noteListPlacementsHook(view, Revision())
  first.layer.position.y = 490
  stage(1, 20)
  check(first.layer.position.y == 470, "the first shift lost the reading row")
  // Layout moves the first row. The second mounts at its scene position.
  first.layer.position.y = 520
  second.layer.position.y = 560
  scroll.subviews = [first, second]
  stage(2, 50)
  check(first.layer.position.y == 470, "a second measurement moved the reading row")
  check(second.layer.position.y == 510, "a row mounted during the drag missed the shift")
  stage(3, 60)
  check(first.layer.position.y == 460, "a later shift was added to the last one")
  check(second.layer.position.y == 500, "a later shift was added to the last one")
  check(scroll.contentOffset.y == 450, "the shift interrupted a drag")
  weak var evicted: CALayer?
  autoreleasepool {
    let row = UIView(10)
    view.views[10] = row
    scroll.subviews = [first, second, row]
    stage(4, 60)
    evicted = row.layer
    view.views[10] = nil
    scroll.subviews = [first, second]
  }
  stage(5, 70)
  CATransaction.flush()
  check(evicted == nil, "the held shift retained an evicted row")
  check(first.layer.position.y == 450 && second.layer.position.y == 490, "survivors drifted")
  noteListPlacementsHook(view, Revision())
  check(first.layer.position.y == 520 && second.layer.position.y == 560, "rows stayed displaced")
}
/// Rows above and below the reader measure shorter than their estimates during one drag.
@MainActor func shrinkingTail() {
  let view = SessionView()
  let scroll = view.views[7] as! UIScrollView
  let snapshot = view.snapshot!
  let tail = UIView(8)
  view.views[8] = tail
  scroll.subviews = [tail]
  scroll.contentSize.height = 2000
  scroll.contentOffset.y = 900
  scroll.isDragging = true
  beginListGestureHook(view, scroll)
  var end = CGFloat(2000)
  // The last total grows the document again without passing the visual end.
  let steps: [(height: CGFloat, total: Float)] = [
    (1400, -200.3), (1100, -250.7), (1000, -350.1), (1050, -350.1), (1100, -400.9),
  ]
  for (i, step) in steps.enumerated() {
    snapshot.row = ExactSceneScrollPlacement(
      sequence: UInt32(i + 1), kind: 1, input_epoch: 1, run: 1, total: step.total)
    noteListPlacementsHook(view, Revision())
    snapshot.size.height = step.height
    tail.layer.position.y = step.height
    scroll.contentSize = listSizeHook(view, scroll, 7, snapshot.size)
    stageListPlacementsHook(view)
    applyListPlacementsHook(view)
    end = step.height - CGFloat(step.total)
    check(abs(scroll.contentSize.height - end) < 0.001, "the range passed the last row")
    check(abs(tail.layer.position.y - end) < 0.001, "the last row left the end of the range")
    check(scroll.contentOffset.y == 900, "the shorter range interrupted a drag")
  }
  scroll.contentOffset.y = end - 100 - 7.3
  func gap() -> Double { mainAxis(scroll).maximum - mainAxis(scroll).offset }
  let before = (gap: gap(), tail: tail.layer.position.y - scroll.contentOffset.y)
  scroll.isDragging = false
  resumeListPlacementsHook(view, scroll)
  DispatchQueue.main.drain()
  check(scroll.contentSize == snapshot.size, "the pending distance outlived the drag")
  check(abs(gap() - before.gap) < 0.001, "the settle moved the reader from the end")
  check(
    abs(tail.layer.position.y - scroll.contentOffset.y - before.tail) < 0.001,
    "the settle moved the last row")
}
/// A row that mounts during an animated scroll can request a correction or the end.
@MainActor func animatedReveal() {
  for kind in [UInt32(0), 1] {
    let view = SessionView()
    let scroll = CompletionScroll(7)
    let snapshot = view.snapshot!
    view.views[7] = scroll
    scroll.setContentOffset(CGPoint(x: 0, y: 200), animated: true)
    let recorded = answers.count
    for sequence in [UInt32(1), 2] {
      snapshot.row = ExactSceneScrollPlacement(
        sequence: sequence, kind: kind, input_epoch: 0, run: 1)
      noteListPlacementsHook(view, Revision())
      applyListPlacementsHook(view)
      check(scroll.animatingOffset, "a placement cancelled an animated scroll")
      check(scroll.contentOffset.y == 200, "a placement moved an animated scroll")
    }
    check(answers.count == recorded, "answered a placement that waits for the animation")
    scroll.animatingOffset = false
    resumeListPlacementsHook(view, scroll)
    DispatchQueue.main.drain()
    check(scroll.contentOffset.y == (kind == 0 ? 500 : 225), "the final placement never landed")
    check(
      answers.count == recorded + 1 && answers.last?.sequence == 2
        && answers.last?.cancelled == false, "the final placement was not answered once")
  }
}
/// A long reveal starts within 1.5 viewports of its destination, even the first one in a list
/// that never received a placement request or a gesture.
@MainActor func distantReveal() {
  func approach(
    _ from: CGFloat, _ target: CGFloat, expected: CGFloat, mounts: Bool = true,
    inset: CGFloat = 0, height: CGFloat = 5000
  ) {
    let view = SessionView()
    let scroll = CompletionScroll(7)
    view.views[7] = scroll
    (scroll.adjustedContentInset.top, scroll.adjustedContentInset.bottom) = (inset, inset)
    scroll.contentSize.height = height
    windowed = mounts ? [7] : []
    scroll.contentOffset.y = from
    scroll.didScroll = {
      check(view.reports.applying && CATransaction.disableActions(), "the step was a scroll")
    }
    approachListTargetHook(view, scroll, 7, CGPoint(x: 0, y: target))
    check(
      scroll.contentOffset.y == expected,
      "\(from) to \(target) started at \(scroll.contentOffset.y)")
    check(!view.reports.applying, "the step did not restore scroll reporting")
  }
  approach(0, 4900, expected: 4750)
  approach(4900, 0, expected: 150)
  approach(4700, 4900, expected: 4700)
  approach(0, 4900, expected: 0, mounts: false)
  approach(4920, -20, expected: 130, inset: 20)
  // An overscrolled short list has no 1.5 viewports to cross.
  approach(230, 0, expected: 100, height: 200)
}
shrinkingTail()
animatedReveal()
distantReveal()
shiftAgain()
shrink(duringDrag: true)
shrink(duringDrag: false)
shrink(duringDrag: true, recycle: true)
shrink(duringDrag: true, withdraw: true)

@MainActor func insertInCard() {
  let view = SessionView()
  let scroll = view.views[7] as! UIScrollView
  let snapshot = view.snapshot!
  let slot = UIView(8)
  scroll.subviews = [slot]
  view.views[8] = slot
  scroll.bounds.size.height = 200
  scroll.contentSize.height = 1000
  snapshot.parents = [8: 7, 9: 8, 10: 9, 11: 10, 12: 11]
  for id: UInt32 in [8, 9, 10] { snapshot.wrappers[id] = .init(height: 1000) }
  snapshot.wrappers[11] = .init(y: 80, height: 40)
  beginListGestureHook(view, scroll)
  scroll.contentOffset.y = 100
  let next = ExactSceneScrollPlacement(sequence: 1, kind: 2, input_epoch: 1, run: 1, total: 0)
  captureListPlacementsHook(view, Revision(scroll_placements: [next]))
  snapshot.row = next
  snapshot.wrappers[10]!.y += 8
  snapshot.wrappers[11]!.y += 80
  noteListPlacementsHook(view, Revision())
  stageListPlacementsHook(view)
  applyListPlacementsHook(view)
  check(
    scroll.contentOffset.y - slot.layer.position.y == 188, "the row in the card lost its offset")
}
insertInCard()

// A delivery can arrive between two samples or while a reveal is animating.
@MainActor func delivery() {
  let view = SessionView()
  let scroll = view.views[7] as! UIScrollView
  let snapshot = view.snapshot!
  let row = UIView(8)
  scroll.subviews = [row]
  view.views[8] = row
  scroll.bounds.size.height = 200
  scroll.contentSize.height = 8000
  scroll.contentOffset.y = 400
  for i in 0..<5 {
    snapshot.wrappers[UInt32(i + 10)] = .init(y: 400 + 40 * Float(i), height: 40)
  }
  func apply(
    _ seq: UInt32, _ deltas: [Float], _ total: Float, paid: CGFloat = 0, kind: UInt32 = 1
  ) {
    let next = ExactSceneScrollPlacement(
      sequence: seq, kind: kind, input_epoch: 1, run: 1, total: total)
    captureListPlacementsHook(view, Revision(scroll_placements: [next]))
    snapshot.row = next
    for (i, shift) in deltas.enumerated() { snapshot.wrappers[UInt32(i + 10)]!.y += shift }
    noteListPlacementsHook(view, Revision())
    scroll.contentOffset.y += paid
    stageListPlacementsHook(view)
    applyListPlacementsHook(view)
  }
  var shown: CGFloat { scroll.contentOffset.y - row.layer.position.y }
  scroll.adjustedContentInset.top = 98
  apply(1, [0, 0, 20, 20, 20], 0)
  check(shown == 420, "the first delivery counted rows under the bar")
  apply(2, Array(repeating: 104, count: 5), 80, paid: 24)
  check(shown == 524, "the native padding adjustment ran twice")
  apply(3, Array(repeating: 0, count: 5), 140, kind: 2)
  check(shown == 584, "rows that moved inside a section left the reader behind")
  apply(4, Array(repeating: 0, count: 5), 80, kind: 2)
  scroll.adjustedContentInset.top = 0
  beginListGestureHook(view, scroll)
  apply(5, [4000, 1600, 1600.00025, 1600.0005, 1600.00075], 1680)
  check(abs(shown - 2124) < 0.01, "a row that left for the end took the reader along")
  scroll.contentOffset.y = -1620
  boundListDragHook(view, scroll)
  check(abs(shown + 20) < 0.01, "a prepend suppressed native overscroll")
  scroll.contentOffset.y = 0
  _ = revealListStartHook(view, scroll)
  check(abs(shown - 1600) < 0.01 && row.layer.position.y == 0, "a reveal lost the shown origin")
  check(answers.last?.offset == shown, "the reveal acknowledged the old offset")
  scroll.contentOffset.y = 120
  apply(6, Array(repeating: 80, count: 5), 1760)
  check(shown == 120 && answers.last?.cancelled == true, "an edit interrupted a reveal")
  scroll.contentOffset.y = 0
  resumeListPlacementsHook(view, scroll)
  DispatchQueue.main.drain()
  check(shown == 0, "the reveal failed to settle at the start")
}
delivery()

// Most of the visible rows are below one that unfolds near the top.
@MainActor func unfold() {
  let view = SessionView()
  let clip = view.views[7] as! UIScrollView
  let snapshot = view.snapshot!
  let row = UIView(10)
  clip.subviews = [row]
  view.views[10] = row
  clip.bounds.size.height = 200
  clip.contentSize.height = 8000
  clip.contentOffset.y = 400
  for i in 0..<5 {
    snapshot.wrappers[UInt32(i + 10)] = .init(y: 400 + 40 * Float(i), height: 40)
  }
  beginListGestureHook(view, clip)
  let next = ExactSceneScrollPlacement(sequence: 1, kind: 1, input_epoch: 1, run: 1, total: 0)
  captureListPlacementsHook(view, Revision(scroll_placements: [next]))
  snapshot.row = next
  for id: UInt32 in 12...14 { snapshot.wrappers[id]!.y += 120 }
  noteListPlacementsHook(view, Revision())
  stageListPlacementsHook(view)
  applyListPlacementsHook(view)
  check(clip.contentOffset.y - row.layer.position.y == 400, "a row that unfolded left the view")
}
unfold()

// Deceleration can meet an edit that shortens the list below the clip.
@MainActor func coast(total: Float, height: CGFloat) -> (SessionView, UIScrollView, UIView) {
  let view = SessionView()
  let scroll = view.views[7] as! UIScrollView
  let snapshot = view.snapshot!
  let row = UIView(10)
  scroll.subviews = [row]
  view.views[10] = row
  scroll.bounds.size.height = 300
  scroll.contentSize.height = 1000
  scroll.contentOffset.y = 440
  snapshot.wrappers[10] = .init(y: 440, height: 300)
  beginListGestureHook(view, scroll)
  scroll.isDecelerating = true
  let next = ExactSceneScrollPlacement(sequence: 1, kind: 1, input_epoch: 1, run: 1, total: total)
  captureListPlacementsHook(view, Revision(scroll_placements: [next]))
  snapshot.row = next
  snapshot.wrappers[10]!.y += total
  snapshot.size.height = height
  noteListPlacementsHook(view, Revision())
  scroll.contentSize = listSizeHook(view, scroll, 7, snapshot.size)
  stageListPlacementsHook(view)
  applyListPlacementsHook(view)
  return (view, scroll, row)
}
@MainActor func shorten() {
  // Forty points arrive above and 520 leave below. The list ends at 220.
  var (view, scroll, row) = coast(total: 40, height: 520)
  check(
    scroll.contentOffset.y == 180 && row.layer.position.y == -40,
    "the shorter end counted twice at \(scroll.contentOffset.y)")
  scroll.contentOffset.y = 100
  scroll.isDecelerating = false
  resumeListPlacementsHook(view, scroll)
  DispatchQueue.main.drain()
  check(scroll.contentOffset.y == 140, "the coast could not return from the shorter end")

  (view, scroll, row) = coast(total: -320, height: 680)
  scroll.contentOffset.y = 320
  check(!revealListStartHook(view, scroll), "a tap animated away from the visible start")
  view.snapshot = Snapshot()
  scroll.contentOffset.y = 0
  check(revealListStartHook(view, scroll), "a tap at the native start was refused")
}
shorten()

@MainActor func placeStrip() {
  let view = SessionView()
  let scroll = view.views[7] as! UIScrollView
  scroll.across = true
  scroll.contentSize.width = 1000
  scroll.adjustedContentInset.right = 12
  scroll.contentOffset.y = 7
  let snapshot = view.snapshot!
  snapshot.row = ExactSceneScrollPlacement(sequence: 1, kind: 0, input_epoch: 0, run: 0)
  noteListPlacementsHook(view, Revision())
  applyListPlacementsHook(view)
  check(scroll.contentOffset == CGPoint(x: 812, y: 7), "strip did not open at the right edge")
  scroll.contentOffset.x = 300
  check(revealListStartHook(view, scroll), "status tap refused")
  check(!listGestureHook(view, 7, snapshot.mounted!.generation), "status tap began a strip gesture")
  snapshot.wrappers[10] = .init(x: 290, width: 96)
  let edit = ExactSceneScrollPlacement(sequence: 2, kind: 1, input_epoch: 0, run: 1)
  captureListPlacementsHook(view, Revision(scroll_placements: [edit]))
  snapshot.row = edit
  snapshot.wrappers[10]!.x += 50
  noteListPlacementsHook(view, Revision())
  applyListPlacementsHook(view)
  check(scroll.contentOffset == CGPoint(x: 350, y: 7), "strip lost the visible card")
  view.leftward = true
  scroll.adjustedContentInset.left = 10
  snapshot.row = ExactSceneScrollPlacement(sequence: 3, kind: 0, input_epoch: 0, run: 0)
  noteListPlacementsHook(view, Revision())
  applyListPlacementsHook(view)
  check(scroll.contentOffset == CGPoint(x: -10, y: 7), "the last clip is at the left edge")
}
placeStrip()
