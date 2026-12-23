/// The image half of the native result queue. Linked only for scenes with image records.
extension SessionView {
  #if os(macOS)
    fileprivate func currentImageSource(_ scene: Snapshot, _ id: UInt32) -> String {
      scene.sideText(id, .imagesource)
    }
  #endif

  func showsImage(_ applied: Snapshot, _ id: UInt32, _ identity: ImageLoadIdentity) -> Bool {
    guard let node = applied.node(id),
      let row: ExactSceneImageSource = applied.row(id, .imagesource)
    else { return false }
    return ImageLoadIdentity(
      generation: node.generation, kind: row.kind, source: currentImageSource(applied, id))
      == identity
  }
}
