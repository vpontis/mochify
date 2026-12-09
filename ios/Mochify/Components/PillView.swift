import UIKit

/// Reusable capsule pill badge with consistent padding, typography, and alignment.
final class PillView: UIView {
    private let stack = UIStackView()
    private let iconView = UIImageView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        layer.masksToBounds = true

        iconView.contentMode = .scaleAspectFit
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        iconView.isHidden = true

        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.numberOfLines = 1
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.setContentHuggingPriority(.required, for: .horizontal)

        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(iconView)
        stack.addArrangedSubview(label)

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9)
        ])

        setContentHuggingPriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }

    private var lastText: String?
    private var lastMuted: Bool?

    func configure(text: String, color: UIColor, icon: String? = nil, muted: Bool = false) {
        if lastText == text && lastMuted == muted && icon == nil && iconView.isHidden {
            if !muted {
                backgroundColor = color.withAlphaComponent(0.14)
                label.textColor = color
            }
            return
        }
        lastText = text
        lastMuted = muted

        label.text = text
        if muted {
            backgroundColor = UIColor.tertiarySystemFill
            label.textColor = .secondaryLabel
            iconView.tintColor = .secondaryLabel
        } else {
            backgroundColor = color.withAlphaComponent(0.14)
            label.textColor = color
            iconView.tintColor = color
        }

        if let icon {
            iconView.image = UIImage(systemName: icon)
            iconView.isHidden = false
        } else {
            iconView.image = nil
            iconView.isHidden = true
        }
    }
}
