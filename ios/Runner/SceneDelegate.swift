import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    attachPencilInteractionIfAvailable()
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    attachPencilInteractionIfAvailable()
  }

  private func attachPencilInteractionIfAvailable() {
    guard let appDelegate = UIApplication.shared.delegate as? AppDelegate,
          let rootView = window?.rootViewController?.view else {
      return
    }
    appDelegate.attachPencilInteraction(to: rootView)
  }
}
