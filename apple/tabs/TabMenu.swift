import UIKit

@MainActor
func opensTabMenu(_ scene: Snapshot, _ id: UInt32) -> Bool {
  let binding: ExactSceneContextMenu? = scene.row(id, .contextmenu)
  return binding != nil
}

/// Returns the menu for its owner to retain, since an interaction holds its delegate weakly.
@MainActor
func bindTabMenu(
  _ host: SessionView, _ bar: UITabBar?, _ current: AnyObject?, _ tab: @escaping TabAtPoint
) -> AnyObject? {
  let menu = current as? TabMenu
  if let menu, menu.interaction?.view === bar, bar != nil { return menu }
  menu?.remove()
  guard let bar else { return nil }
  let next = TabMenu(host, tab)
  let interaction = UIContextMenuInteraction(delegate: next)
  next.interaction = interaction
  bar.addInteraction(interaction)
  return next
}

/// UIKit draws the tabs, so the interaction covers the bar and answers over a tab with a menu.
@MainActor
final class TabMenu: NSObject, UIContextMenuInteractionDelegate {
  weak var interaction: UIContextMenuInteraction?
  private weak var host: SessionView?
  private let tab: TabAtPoint
  private var opening: NSObject?
  private var frame = CGRect.zero

  init(_ host: SessionView, _ tab: @escaping TabAtPoint) {
    self.host = host
    self.tab = tab
  }

  func remove() {
    if let interaction { interaction.view?.removeInteraction(interaction) }
    opening = nil
  }

  func contextMenuInteraction(
    _ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint
  ) -> UIContextMenuConfiguration? {
    guard let host, let scene = host.snapshot, let (id, frame) = tab(location),
      let node = scene.node(id), let binding: ExactSceneContextMenu = scene.row(id, .contextmenu),
      let menu = scene.node(binding.target)
    else { return nil }
    self.frame = frame
    let before = scene.header
    let opening = NSObject()
    self.opening = opening
    // UIKit can ask for the rows, or deliver a pick, after the scene has moved on.
    let valid: @MainActor (Snapshot) -> Bool = { [weak self, weak opening] live in
      guard let self, let opening, self.opening === opening,
        live.header.session == before.session, live.header.generation == before.generation,
        live.node(id)?.generation == node.generation,
        let row: ExactSceneContextMenu = live.row(id, .contextmenu)
      else { return false }
      return row.target == menu.node && live.node(row.target)?.generation == menu.generation
    }
    return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak host] _ in
      UIMenu(children: [
        UIDeferredMenuElement.uncached { complete in
          guard let host, host.acknowledgement == nil, let current = host.snapshot, valid(current),
            let target = current.nativeTarget(id), host.postNativeInput(target, .contextmenu)
          else { return complete([]) }
          host.runPosted(shown: true, immediately: true) { [weak host] delivered in
            guard delivered, let host, let applied = host.snapshot, valid(applied) else {
              return complete([])
            }
            complete(menuElements(host, applied, menu, valid: valid))
          }
        }
      ])
    }
  }

  func contextMenuInteraction(
    _ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
    highlightPreviewForItemWithIdentifier identifier: NSCopying
  ) -> UITargetedPreview? {
    guard let bar = interaction.view, bar.window != nil else { return nil }
    // UIKit lifts the preview's view out of place, so a clear one stands in for the tab.
    let stand = UIView(frame: CGRect(origin: .zero, size: frame.size))
    let parameters = UIPreviewParameters()
    parameters.backgroundColor = .clear
    parameters.shadowPath = UIBezierPath()
    let center = CGPoint(x: frame.midX, y: frame.midY)
    return UITargetedPreview(
      view: stand, parameters: parameters, target: UIPreviewTarget(container: bar, center: center))
  }
}
