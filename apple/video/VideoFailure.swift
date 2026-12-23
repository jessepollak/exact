import Foundation

/// Deliver a video's load failure through the native image result queue.
/// Linked only when a plan binds `error` on a `Video` node.
extension ImageLoadHost {
  private static let videoKind = UInt32.max

  static func syncVideo(_ host: SessionView, id: UInt32, generation: UInt32, source: String) {
    syncSource(host, id: id, generation: generation, kind: videoKind, source: source)
  }

  static func videoFailed(
    _ host: SessionView, id: UInt32, generation: UInt32, source: String, view: AnyObject
  ) {
    notify(
      host, id: id, generation: generation, kind: videoKind, source: source, view: view,
      event: .imageerror
    ) { applied in
      let row: ExactSceneVideoMedia? = applied.row(id, .videomedia)
      guard row != nil, applied.node(id)?.generation == generation else { return false }
      let current = stringBytes {
        exact_snapshot_side_text(applied.raw, SceneTable.videomedia.rawValue, UInt64(id), $0)
      }
      return current.utf8.elementsEqual(source.utf8)
    }
  }
}
