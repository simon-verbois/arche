import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  private var privacyView: UIView?

  override func sceneWillResignActive(_ scene: UIScene) {
    super.sceneWillResignActive(scene)
    showPrivacyView(scene)
  }

  override func sceneDidEnterBackground(_ scene: UIScene) {
    super.sceneDidEnterBackground(scene)
    showPrivacyView(scene)
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    privacyView?.removeFromSuperview()
    privacyView = nil
    super.sceneDidBecomeActive(scene)
  }

  private func showPrivacyView(_ scene: UIScene) {
    guard privacyView == nil,
      let windowScene = scene as? UIWindowScene,
      let window = windowScene.windows.first(where: { $0.isKeyWindow })
        ?? windowScene.windows.first
    else { return }

    let cover = UIView(frame: window.bounds)
    cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    cover.backgroundColor = UIColor(red: 11 / 255, green: 27 / 255, blue: 51 / 255, alpha: 1)

    let wordmark = UILabel()
    wordmark.text = "ARCHE."
    wordmark.textColor = UIColor(red: 234 / 255, green: 243 / 255, blue: 255 / 255, alpha: 1)
    wordmark.font = UIFont.systemFont(ofSize: 42, weight: .heavy)
    wordmark.accessibilityLabel = "Arche"
    wordmark.translatesAutoresizingMaskIntoConstraints = false
    cover.addSubview(wordmark)
    NSLayoutConstraint.activate([
      wordmark.centerXAnchor.constraint(equalTo: cover.centerXAnchor),
      wordmark.centerYAnchor.constraint(equalTo: cover.centerYAnchor),
    ])

    window.addSubview(cover)
    privacyView = cover
  }
}
