import UIKit

/// Read-only sheet for inspecting a card's examples, notes, and audio.
final class CardPreviewViewController: UIViewController {
    private let container: AppContainer
    private let card: Card
    private let audioBar = AudioPlayerBar()
    private let contentStack = UIStackView()

    func configureSheet() {
        guard let sheet = sheetPresentationController else { return }
        sheet.prefersGrabberVisible = true
        let fitDetent = UISheetPresentationController.Detent.custom(identifier: .init("cardFit")) { [weak self] context in
            guard let self else { return context.maximumDetentValue * 0.5 }
            self.loadViewIfNeeded()
            let targetWidth = max(self.view.bounds.width - 44, 280)
            let fitting = self.contentStack.systemLayoutSizeFitting(
                CGSize(width: targetWidth, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            )
            return min(fitting.height + 68, context.maximumDetentValue * 0.85)
        }
        sheet.detents = [fitDetent, .large()]
    }

    init(container: AppContainer, card: Card) {
        self.container = container
        self.card = card
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        setupContent()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        container.audioStore.stop()
    }

    private func setupContent() {
        let scrollView = UIScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        let stack = contentStack
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        let frontLabel = UILabel()
        frontLabel.text = card.front
        frontLabel.font = Theme.frontFont
        frontLabel.numberOfLines = 0

        let backLabel = UILabel()
        backLabel.text = card.back
        backLabel.font = Theme.backFont
        backLabel.textColor = .secondaryLabel
        backLabel.numberOfLines = 0

        stack.addArrangedSubview(frontLabel)
        stack.addArrangedSubview(backLabel)

        if let notes = card.notes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let notesLabel = UILabel()
            notesLabel.text = notes
            notesLabel.font = Theme.notesFont
            notesLabel.textColor = .secondaryLabel
            notesLabel.numberOfLines = 0
            stack.addArrangedSubview(notesLabel)
        }

        let examples = card.examples
        if !examples.isEmpty {
            let divider = UIView()
            divider.backgroundColor = .separator.withAlphaComponent(0.4)
            divider.heightAnchor.constraint(equalToConstant: 1).isActive = true
            stack.addArrangedSubview(divider)

            for ex in examples {
                let block = UIStackView()
                block.axis = .vertical
                block.spacing = 3

                let primary = UILabel()
                primary.text = ex.text
                primary.font = Theme.exampleFont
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
                stack.addArrangedSubview(block)
            }
        }

        let hasAudio = (card.audioKey?.isEmpty == false) || (card.audioText?.isEmpty == false)
        if hasAudio {
            audioBar.onPlayTapped = { [weak self] in
                guard let self else { return }
                if self.container.audioStore.isPlaying {
                    self.container.audioStore.stop()
                } else {
                    self.container.audioStore.play(
                        audioKey: self.card.audioKey,
                        fallbackText: self.card.audioText
                    )
                }
            }
            container.audioStore.onPlaybackStateChanged = { [weak self] playing in
                self?.audioBar.isPlaying = playing
            }
            stack.addArrangedSubview(audioBar)
        }

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -22),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -28)
        ])
    }
}
