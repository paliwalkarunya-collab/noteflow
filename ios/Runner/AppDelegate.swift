import Flutter
import UIKit
import Vision

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private static let pencilChannelName = "com.noteflow/apple_pencil"
  private static let visionOcrChannelName = "com.noteflow/vision_ocr"
  private static let nativeShareChannelName = "com.noteflow/native_share"
  private var pencilChannel: FlutterMethodChannel?
  private var visionOcrChannel: FlutterMethodChannel?
  private var nativeShareChannel: FlutterMethodChannel?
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

    let ocrChannel = FlutterMethodChannel(
      name: AppDelegate.visionOcrChannelName,
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    ocrChannel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "recognizeText" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.handleVisionOcr(arguments: call.arguments, result: result)
    }
    visionOcrChannel = ocrChannel

    let shareChannel = FlutterMethodChannel(
      name: AppDelegate.nativeShareChannelName,
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    shareChannel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "shareFile" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.handleNativeShare(arguments: call.arguments, result: result)
    }
    nativeShareChannel = shareChannel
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

  private func handleVisionOcr(arguments: Any?, result: @escaping FlutterResult) {
    guard #available(iOS 13.0, *) else {
      result(FlutterError(
        code: "UNSUPPORTED_IOS",
        message: "Vision text recognition requires iOS 13 or later.",
        details: nil
      ))
      return
    }
    let imageData: Data?
    if let typed = arguments as? FlutterStandardTypedData {
      imageData = typed.data
    } else if let raw = arguments as? Data {
      imageData = raw
    } else {
      imageData = nil
    }
    guard let data = imageData, data.isEmpty == false else {
      result("")
      return
    }

    DispatchQueue.global(qos: .userInitiated).async {
      let request = VNRecognizeTextRequest()
      request.recognitionLevel = .accurate
      request.usesLanguageCorrection = true

      let handler = VNImageRequestHandler(data: data, options: [:])
      do {
        try handler.perform([request])
        let observations = request.results as? [VNRecognizedTextObservation] ?? []
        let lines = observations.compactMap { $0.topCandidates(1).first?.string }
        let extracted = lines.joined(separator: "\n")
        DispatchQueue.main.async {
          result(extracted)
        }
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(
            code: "VISION_OCR_ERROR",
            message: error.localizedDescription,
            details: nil
          ))
        }
      }
    }
  }

  private func handleNativeShare(arguments: Any?, result: @escaping FlutterResult) {
    guard
      let args = arguments as? [String: Any],
      let path = args["path"] as? String,
      path.isEmpty == false
    else {
      result(false)
      return
    }
    let fileUrl = URL(fileURLWithPath: path)
    guard FileManager.default.fileExists(atPath: fileUrl.path) else {
      result(false)
      return
    }

    DispatchQueue.main.async { [weak self] in
      guard let presenter = self?.activeViewController() else {
        result(false)
        return
      }
      let activityVC = UIActivityViewController(
        activityItems: [fileUrl],
        applicationActivities: nil
      )
      if let popover = activityVC.popoverPresentationController {
        popover.sourceView = presenter.view
        popover.sourceRect = CGRect(
          x: presenter.view.bounds.midX,
          y: presenter.view.bounds.midY,
          width: 1,
          height: 1
        )
        popover.permittedArrowDirections = []
      }
      presenter.present(activityVC, animated: true) {
        result(true)
      }
    }
  }

  private func activeViewController() -> UIViewController? {
    if let controller = attachedPencilView?.next as? UIViewController {
      return controller
    }
    for scene in UIApplication.shared.connectedScenes {
      guard let windowScene = scene as? UIWindowScene else { continue }
      for window in windowScene.windows where window.isKeyWindow {
        if let root = window.rootViewController {
          return topViewController(from: root)
        }
      }
      if let root = windowScene.windows.first?.rootViewController {
        return topViewController(from: root)
      }
    }
    return nil
  }

  private func topViewController(from root: UIViewController) -> UIViewController {
    var current = root
    while let presented = current.presentedViewController {
      current = presented
    }
    return current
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
