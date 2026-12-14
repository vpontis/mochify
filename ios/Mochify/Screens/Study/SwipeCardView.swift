import UIKit

final class SwipeCardView: UIView, UIGestureRecognizerDelegate {
    enum SwipeDirection {
        case left  // Forgotten
        case right // Remembered
    }

    var onReveal: (() -> Void)?
    var onSwiped: ((SwipeDirection) -> Void)?
    var onPlayAudio: (() -> Void)?

    private(set) var isRevealed = false
    private var crossedThreshold = false

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()

    private let headerRow = UIStackView()
    private let deckPill = UILabel()
    private let retryPill = PillView()

    private let frontLabel = UILabel()

    private let backContainer = UIStackView()
    private let divider = UIView()
    private let backLabel = UILabel()
    private let notesLabel = UILabel()
    private let examplesStack = UIStackView()
    let audioBar = AudioPlayerBar()

    private let haptic = UIImpactFeedbackGenerator(style: .medium)
    private let lightHaptic = UIImpactFeedbackGenerator(style: .light)

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupView()
        setupGestures()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: SwipeCardView, _) in
            if !self.crossedThreshold {
                self.layer.borderColor = Theme.cardBorder.cgColor
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupView() {
        backgroundColor = Theme.cardSurface
        layer.cornerRadius = 26
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = Theme.cardBorder.cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.08
        layer.shadowRadius = 18
        layer.shadowOffset = CGSize(width: 0, height: 8)

        // Header pills
        deckPill.font = .systemFont(ofSize: 12, weight: .semibold)
        deckPill.textColor = .secondaryLabel
        deckPill.numberOfLines = 1

        retryPill.configure(text: "Again", color: Theme.forgotten)
        retryPill.isHidden = true

        headerRow.axis = .horizontal
        headerRow.distribution = .equalSpacing
        headerRow.alignment = .center
        headerRow.addArrangedSubview(deckPill)
        headerRow.addArrangedSubview(retryPill)
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerRow)

        // Scrollable body
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = false
        scrollView.showsVerticalScrollIndicator = false
        addSubview(scrollView)

        contentStack.axis = .vertical
        contentStack.spacing = 16
        contentStack.alignment = .fill
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)

        frontLabel.font = Theme.frontFont
        frontLabel.textColor = .label
        frontLabel.textAlignment = .left
        frontLabel.numberOfLines = 0
        frontLabel.adjustsFontSizeToFitWidth = true
        frontLabel.minimumScaleFactor = 0.65

        // Back section (stays in layout so frontLabel never shifts on reveal)
        backContainer.axis = .vertical
        backContainer.spacing = 16
        backContainer.alpha = 0
        backContainer.isUserInteractionEnabled = false

        divider.backgroundColor = .separator.withAlphaComponent(0.4)
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.heightAnchor.constraint(equalToConstant: 1).isActive = true

        backLabel.font = Theme.backFont
        backLabel.textColor = .label
        backLabel.textAlignment = .left
        backLabel.numberOfLines = 0

        notesLabel.font = Theme.notesFont
        notesLabel.textColor = .secondaryLabel
        notesLabel.numberOfLines = 0

        examplesStack.axis = .vertical
        examplesStack.spacing = 12

        audioBar.onPlayTapped = { [weak self] in self?.onPlayAudio?() }

        backContainer.addArrangedSubview(divider)
        backContainer.addArrangedSubview(backLabel)
        backContainer.addArrangedSubview(notesLabel)
        backContainer.addArrangedSubview(examplesStack)
        backContainer.addArrangedSubview(audioBar)

        contentStack.addArrangedSubview(frontLabel)
        contentStack.addArrangedSubview(backContainer)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            headerRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 22),
            headerRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -22),

            scrollView.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 16),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 22),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -22),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -22),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 8),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            contentStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -16)
        ])
    }

    private func setupGestures() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        addGestureRecognizer(tap)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        addGestureRecognizer(pan)
    }

    func configure(with item: StudyItem, isRetry: Bool) {
        deckPill.text = item.deckName.uppercased()
        retryPill.isHidden = !isRetry

        frontLabel.text = item.card.front
        frontLabel.font = item.card.front.count > 30 ? Theme.frontCompactFont : Theme.frontFont
        backLabel.text = item.card.back

        if let notes = item.card.notes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            notesLabel.text = notes
            notesLabel.isHidden = false
        } else {
            notesLabel.isHidden = true
        }

        examplesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let examples = item.card.examples
        examplesStack.isHidden = examples.isEmpty
        for ex in examples {
            let block = UIStackView()
            block.axis = .vertical
            block.spacing = 3

            let primary = UILabel()
            primary.text = ex.text
            primary.font = Theme.exampleFont
            primary.textColor = .label
            primary.numberOfLines = 0
            block.addArrangedSubview(primary)

            if let trans = ex.translation, !trans.isEmpty {
                let secondary = UILabel()
                secondary.text = trans
                secondary.font = Theme.translationFont
                secondary.textColor = .secondaryLabel
                secondary.numberOfLines = 0
                block.addArrangedSubview(secondary)
            }
            examplesStack.addArrangedSubview(block)
        }

        let hasAudio = (item.card.audioKey?.isEmpty == false) || (item.card.audioText?.isEmpty == false)
        audioBar.isHidden = !hasAudio
        audioBar.isPlaying = false

        resetToFrontState()
    }

    private func resetToFrontState() {
        isRevealed = false
        crossedThreshold = false
        transform = .identity
        layer.borderColor = Theme.cardBorder.cgColor
        layer.borderWidth = 1
        backContainer.alpha = 0
        backContainer.transform = CGAffineTransform(translationX: 0, y: 6)
        backContainer.isUserInteractionEnabled = false
        scrollView.isScrollEnabled = false
        scrollView.contentOffset = .zero
    }

    func reveal(animated: Bool = true) {
        guard !isRevealed else { return }
        isRevealed = true
        lightHaptic.impactOccurred()

        backContainer.isUserInteractionEnabled = true
        scrollView.isScrollEnabled = true

        let changes = {
            self.backContainer.alpha = 1
            self.backContainer.transform = .identity
        }

        if animated {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut], animations: changes)
        } else {
            changes()
        }

        onReveal?()
    }

    func programmaticallySwipe(_ direction: SwipeDirection) {
        animateOffScreen(direction: direction)
    }

    // MARK: - Gestures

    @objc private func handleTap() {
        if !isRevealed {
            reveal(animated: true)
        }
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: superview)
        let velocity = gesture.velocity(in: superview)

        switch gesture.state {
        case .began:
            haptic.prepare()
            crossedThreshold = false

        case .changed:
            let dx = translation.x
            let dy = translation.y * 0.25
            let angle = (dx / max(bounds.width, 320)) * 0.20
            transform = CGAffineTransform(translationX: dx, y: dy).rotated(by: angle)

            let threshold: CGFloat = 100
            let progress = min(abs(dx) / threshold, 1.0)

            if dx > 0 {
                layer.borderColor = Theme.remembered.withAlphaComponent(0.25 + 0.65 * progress).cgColor
                layer.borderWidth = 1 + 1.5 * progress
            } else if dx < 0 {
                layer.borderColor = Theme.forgotten.withAlphaComponent(0.25 + 0.65 * progress).cgColor
                layer.borderWidth = 1 + 1.5 * progress
            } else {
                layer.borderColor = Theme.cardBorder.cgColor
                layer.borderWidth = 1
            }

            let nowCrossed = abs(dx) >= threshold
            if nowCrossed != crossedThreshold {
                crossedThreshold = nowCrossed
                if nowCrossed {
                    lightHaptic.impactOccurred()
                }
            }

        case .ended, .cancelled:
            let threshold: CGFloat = 100
            let dx = translation.x
            if dx > threshold || (dx > 36 && velocity.x > 650) {
                animateOffScreen(direction: .right)
            } else if dx < -threshold || (dx < -36 && velocity.x < -650) {
                animateOffScreen(direction: .left)
            } else {
                springBack()
            }

        default:
            break
        }
    }

    private func springBack() {
        let anim = UIViewPropertyAnimator(duration: 0.42, dampingRatio: 0.72) {
            self.transform = .identity
            self.layer.borderColor = Theme.cardBorder.cgColor
            self.layer.borderWidth = 1
        }
        anim.startAnimation()
    }

    private func animateOffScreen(direction: SwipeDirection) {
        haptic.impactOccurred()
        isUserInteractionEnabled = false

        let screenWidth = window?.windowScene?.screen.bounds.width ?? superview?.bounds.width ?? 400
        let targetX: CGFloat = (direction == .right ? 1 : -1) * (screenWidth + 180)
        let targetAngle: CGFloat = direction == .right ? 0.28 : -0.28

        UIView.animate(
            withDuration: 0.26,
            delay: 0,
            options: [.curveEaseIn],
            animations: {
                self.transform = CGAffineTransform(translationX: targetX, y: 24).rotated(by: targetAngle)
                self.alpha = 0.2
            },
            completion: { _ in
                self.onSwiped?(direction)
            }
        )
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // Keep taps on controls (e.g. the Listen button) from flipping the card,
        // but let the swipe pan see them so a drag starting on a button still
        // moves the card. Once the pan begins it cancels the button's touch.
        if gestureRecognizer is UITapGestureRecognizer, touch.view is UIControl { return false }
        return true
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if let pan = gestureRecognizer as? UIPanGestureRecognizer {
            let v = pan.velocity(in: self)
            return abs(v.x) > abs(v.y) * 0.85
        }
        return true
    }
}
