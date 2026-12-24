import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // So that reminders show while the app is open, and a tap on one reaches
    // flutter_local_notifications.
    UNUserNotificationCenter.current().delegate = self
    // The app switcher pictures the app once it stops being active: other
    // members are covered first. Screenshots still work.
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(coverScene(_:)),
      name: UIScene.willDeactivateNotification, object: nil)
    center.addObserver(
      self, selector: #selector(uncoverScene(_:)),
      name: UIScene.didActivateNotification, object: nil)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private static let coverTag = 0x4D49_4C41

  /// Lays the launch screen over the scene's windows.
  @objc private func coverScene(_ notification: Notification) {
    guard let scene = notification.object as? UIWindowScene else { return }
    let launch = UIStoryboard(name: "LaunchScreen", bundle: nil)
    for window in scene.windows where window.viewWithTag(Self.coverTag) == nil {
      guard let cover = launch.instantiateInitialViewController()?.view else { continue }
      cover.tag = Self.coverTag
      cover.frame = window.bounds
      cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      window.addSubview(cover)
    }
  }

  @objc private func uncoverScene(_ notification: Notification) {
    guard let scene = notification.object as? UIWindowScene else { return }
    for window in scene.windows {
      window.viewWithTag(Self.coverTag)?.removeFromSuperview()
    }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}
