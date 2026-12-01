import UIKit
import SpriteKit
import AVFoundation

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setPreferredIOBufferDuration(0.005)
        try? AVAudioSession.sharedInstance().setActive(true)
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        let host = GameViewController()
        Router.shared.host = host
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
    }
}

final class GameViewController: UIViewController {
    var skView: SKView { view as! SKView }

    override func loadView() {
        let v = SKView()
        v.isMultipleTouchEnabled = true
        v.preferredFramesPerSecond = UIScreen.main.maximumFramesPerSecond
        v.ignoresSiblingOrder = true
        view = v
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard skView.scene == nil, view.bounds.width > view.bounds.height else { return }
        // Virtual width is fixed at 1280 and the height follows the device's real aspect ratio, so every iPad and
        // iPhone gets a full-screen layout; side safe-area insets keep corner UI clear of notches.
        let size = CGSize(width: 1280, height: (1280 * view.bounds.height / view.bounds.width).rounded())
        Router.shared.sceneSize = size
        let inset = max(view.safeAreaInsets.left, view.safeAreaInsets.right)
        Router.shared.safeInset = inset * size.width / view.bounds.width
        if let demo = DemoMode.mode { DemoMode.start(demo) } else { Router.shared.showMenu(intro: true) }
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }
}
