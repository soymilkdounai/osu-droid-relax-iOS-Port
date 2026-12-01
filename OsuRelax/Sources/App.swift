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

/// Render resolution presets. The layout never changes; only how many pixels the game draws (lower = faster, softer).
enum RenderResolution {
    static let presets: [(key: String, title: String, longSide: CGFloat)] = [
        ("native", "Native (Default)", 0),
        ("1080", "1920 × 1080", 1920),
        ("720", "1280 × 720", 1280),
        ("540", "960 × 540", 960),
        ("360", "640 × 360", 640),
    ]

    static var nativeDescription: String {
        let b = UIScreen.main.nativeBounds
        return "Native (\(Int(max(b.width, b.height))) × \(Int(min(b.width, b.height))))"
    }

    static var currentTitle: String {
        let key = Settings.shared.string("resolution")
        if let preset = presets.first(where: { $0.key == key }), preset.longSide > 0 { return preset.title }
        return nativeDescription
    }

    /// Pixels-per-point to render at for the current setting (never above the screen's own).
    static func scale(for view: UIView) -> CGFloat {
        let native = UIScreen.main.nativeScale
        let key = Settings.shared.string("resolution")
        guard let preset = presets.first(where: { $0.key == key }), preset.longSide > 0 else { return native }
        let longPoints = max(view.bounds.width, view.bounds.height)
        guard longPoints > 0 else { return native }
        return max(0.5, min(native, preset.longSide / longPoints))
    }
}

extension Notification.Name { static let renderResolutionChanged = Notification.Name("renderResolutionChanged") }

final class GameViewController: UIViewController {
    private var resolutionObserver: NSObjectProtocol?

    func applyResolution() {
        let scale = RenderResolution.scale(for: view)
        if abs(view.contentScaleFactor - scale) > 0.001 { view.contentScaleFactor = scale }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        resolutionObserver = NotificationCenter.default.addObserver(forName: .renderResolutionChanged, object: nil, queue: .main) { [weak self] _ in
            self?.applyResolution()
        }
    }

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
        applyResolution()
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
