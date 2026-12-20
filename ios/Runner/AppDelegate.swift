import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private static let pencilChannelName = "com.noteflow/apple_pencil"
  private var pencilChannel: FlutterMethodChannel?
  private weak var attachedPencilView: UIView?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    let result = super.application(application, didFinishLaunchingWithOptions: launchOptions)
    if let rootView = window?.rootViewController?.view {
      attachPencilInteraction(to: rootView)
    }
    return result
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: AppDelegate.pencilChannelName,
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      if call.method == "isSupported" {
        if #available(iOS 12.1, *) {
          result(true)
        } else {
          result(false)
        }
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    pencilChannel = channel
  }

  @objc func attachPencilInteraction(to view: UIView) {
    guard #available(iOS 12.1, *) else {
      return
    }
    if attachedPencilView === view {
      return
    }
    let alreadyAttached = view.interactions.contains { $0 is UIPencilInteraction }
    if alreadyAttached {
      attachedPencilView = view
      return
    }
    let interaction = UIPencilInteraction()
    interaction.delegate = self
    view.addInteraction(interaction)
    attachedPencilView = view
  }

  private func emitPencilGesture(_ method: String) {
    DispatchQueue.main.async { [weak self] in
      self?.pencilChannel?.invokeMethod(method, arguments: nil)
    }
  }
}

@available(iOS 12.1, *)
extension AppDelegate: UIPencilInteractionDelegate {
  func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
    emitPencilGesture("doubleTap")
  }

  @available(iOS 17.5, *)
  func pencilInteraction(
    _ interaction: UIPencilInteraction,
    didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze
  ) {
    guard squeeze.phase == .ended else {
      return
    }
    emitPencilGesture("squeeze")
  }
}
