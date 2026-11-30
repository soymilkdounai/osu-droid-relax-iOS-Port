import UIKit

/// Mod selection sheet.
final class ModPickerController: UIViewController {
    var onChange: () -> Void = {}
    private var mods = Mods.saved
    private var buttons: [ModKind: UIButton] = [:]

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(white: 0.08, alpha: 1)
        let title = UILabel()
        title.text = "Mods"
        title.font = .systemFont(ofSize: 22, weight: .bold)
        title.textColor = .white
        let note = UILabel()
        note.text = "Relax is on by default. Turn it off to tap the circles yourself. Relax and Autoplay never change the score multiplier."
        note.font = .systemFont(ofSize: 13)
        note.numberOfLines = 0
        note.textColor = UIColor(white: 1, alpha: 0.65)
        let grid = UIStackView()
        grid.axis = .vertical
        grid.spacing = 12
        let kinds = ModKind.allCases
        for chunk in stride(from: 0, to: kinds.count, by: 4).map({ Array(kinds[$0..<min($0 + 4, kinds.count)]) }) {
            let row = UIStackView()
            row.distribution = .fillEqually
            row.spacing = 12
            for kind in chunk {
                let b = UIButton(type: .system)
                var config = UIButton.Configuration.plain()
                config.image = Assets.texture(kind.icon).cgImage().map { UIImage(cgImage: $0, scale: 1, orientation: .up).withRenderingMode(.alwaysOriginal) }
                config.title = kind.title
                config.imagePlacement = .top
                config.baseForegroundColor = .white
                config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = .systemFont(ofSize: 12); return a }
                b.configuration = config
                b.layer.cornerRadius = 12
                b.heightAnchor.constraint(equalToConstant: 96).isActive = true
                b.addAction(UIAction { [weak self] _ in self?.toggle(kind) }, for: .touchUpInside)
                buttons[kind] = b
                row.addArrangedSubview(b)
            }
            while row.arrangedSubviews.count < 4 { row.addArrangedSubview(UIView()) }
            grid.addArrangedSubview(row)
        }
        let done = UIButton(type: .system)
        done.setTitle("Done", for: .normal)
        done.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        let multiplier = UILabel()
        multiplier.tag = 7
        multiplier.textColor = .white
        multiplier.font = .monospacedSystemFont(ofSize: 15, weight: .semibold)
        let stack = UIStackView(arrangedSubviews: [title, note, grid, multiplier, done])
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 24),
                                     stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
                                     stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24)])
        refresh()
    }

    private func toggle(_ kind: ModKind) {
        mods.toggle(kind)
        Mods.saved = mods
        refresh()
        onChange()
    }

    private func refresh() {
        for (kind, b) in buttons {
            b.backgroundColor = mods.has(kind) ? UIColor(red: 1, green: 0.4, blue: 0.67, alpha: 0.85) : UIColor(white: 0.18, alpha: 1)
        }
        // Relax and Autoplay are multiplier 1, so toggling them never moves the score multiplier.
        (view.viewWithTag(7) as? UILabel)?.text = String(format: "Score multiplier: x%.2f", mods.multiplier)
    }
}
