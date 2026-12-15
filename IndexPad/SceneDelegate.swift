import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {

    var window: UIWindow?

    func scene(_ scene: UIScene,
               willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.backgroundColor = UIColor(red: 0.059, green: 0.067, blue: 0.082, alpha: 1)
        window.rootViewController = WebViewController()
        self.window = window
        window.makeKeyAndVisible()
    }

    // 从后台回到前台：交给页面决定是否需要重新验证
    func sceneDidBecomeActive(_ scene: UIScene) {
        WebViewController.current?.notifyResume()
    }
}
