import UIKit

enum StudyMode {
    case today(deckId: String?, title: String)
    case due(deckId: String?, title: String)
    case newCards(deckId: String?, title: String, limit: Int)

    var deckId: String? {
        switch self {
        case .today(let id, _), .due(let id, _), .newCards(let id, _, _): return id
        }
    }

    var title: String {
        switch self {
        case .today(_, let title), .due(_, let title), .newCards(_, let title, _): return title
        }
    }
}

final class StudyViewController: UIViewController {
    private let container: AppContainer
    private let mode: StudyMode

    private struct QueueEntry {
        var item: StudyItem
        var isRetry: Bool
    }

    private var queue: [QueueEntry] = []
    private var undoStack: [UndoSnapshot] = []
    private var initialCount: Int = 0
    private var completedUniqueCount: Int = 0
    private var forgottenCount: Int = 0
    private var isPostingLocalChange = false
    private var hasUnsyncedSessionChanges = false

    // Native navigation bar items (respects iPhone Duo folded & unfolded top tab bar)
    private lazy var closeBarButton = UIBarButtonItem(
        image: UIImage(systemName: "xmark"),
        style: .plain,
        target: self,
        action: #selector(handleClose)
    )
    private lazy var undoBarButton = UIBarButtonItem(
        image: UIImage(systemName: "arrow.uturn.backward"),
        style: .plain,
        target: self,
        action: #selector(handleUndo)
    )
    private lazy var menuBarButton = UIBarButtonItem(
        image: UIImage(systemName: "ellipsis"),
        menu: nil
    )

    // Compact progress row directly above the card
    private let progressStack = UIStackView()
    private let progressBar = UIProgressView(progressViewStyle: .default)
    private let countLabel = UILabel()

    // Card stack container
    private let stackContainer = UIView()
    private var topCardView: SwipeCardView?
    private var nextCardView: SwipeCardView?

    // Bottom grading bar (fallback to swipe)
    private let actionBar = UIStackView()
    private let forgotButton = UIButton(type: .system)
    private let rememberButton = UIButton(type: .system)

    // Session complete view
    private let completeView = UIStackView()
    private let completeTitle = UILabel()
    private let completeSubtitle = UILabel()
    private let learnMoreButton = UIButton(type: .system)
    private let doneButton = UIButton(type: .system)

    private var isModalSession: Bool {
        presentingViewController != nil || navigationController?.presentingViewController != nil
    }

    init(container: AppContainer, mode: StudyMode) {
        self.container = container
        self.mode = mode
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        navigationItem.largeTitleDisplayMode = .never
        setupNavigationItems()
        setupLayout()
        loadInitialQueue()
        bindAudioCallbacks()
        renderCards()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleExternalDataChange),
            name: .mochifyDataDidChange,
            object: nil
        )
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateNavigationChrome()

        // When embedded in the Review tab and currently caught up, pick up any newly due/synced cards.
        if !isModalSession && queue.isEmpty {
            loadInitialQueue()
            renderCards()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        container.audioStore.stop()
        if hasUnsyncedSessionChanges {
            triggerBackgroundSync()
        }
    }

    @objc private func handleExternalDataChange() {
        guard !isPostingLocalChange, !isModalSession, queue.isEmpty else { return }
        let items = fetchItemsForCurrentMode()
        if !items.isEmpty {
            queue = items.map { QueueEntry(item: $0, isRetry: false) }
            initialCount = queue.count
            completedUniqueCount = 0
            forgottenCount = 0
            undoStack.removeAll()
            renderCards()
        } else {
            showSessionComplete()
        }
    }

    private func postDataDidChange() {
        isPostingLocalChange = true
        NotificationCenter.default.post(name: .mochifyDataDidChange, object: nil)
        isPostingLocalChange = false
    }

    // MARK: - Setup

    private func setupNavigationItems() {
        undoBarButton.isEnabled = false
        navigationItem.rightBarButtonItems = [menuBarButton, undoBarButton]
        rebuildOverflowMenu()
    }

    private func updateNavigationChrome() {
        if isModalSession {
            navigationItem.title = mode.title
            navigationItem.leftBarButtonItem = closeBarButton
        } else {
            // Keep center clear for iPhone Duo's unfolded top tab bar pill
            navigationItem.title = nil
            navigationItem.leftBarButtonItem = nil
        }
        doneButton.isHidden = !isModalSession
    }

    private func setupLayout() {
        progressBar.trackTintColor = UIColor.tertiarySystemFill
        progressBar.progressTintColor = Theme.accent
        progressBar.layer.cornerRadius = 2.5
        progressBar.clipsToBounds = true

        countLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        countLabel.textColor = .secondaryLabel
        countLabel.setContentHuggingPriority(.required, for: .horizontal)

        progressStack.axis = .horizontal
        progressStack.alignment = .center
        progressStack.spacing = 10
        progressStack.addArrangedSubview(progressBar)
        progressStack.addArrangedSubview(countLabel)
        progressStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(progressStack)

        stackContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stackContainer)

        configureGradeButton(forgotButton, symbol: "xmark", color: Theme.forgotten)
        configureGradeButton(rememberButton, symbol: "checkmark", color: Theme.remembered)
        forgotButton.addTarget(self, action: #selector(handleForgotTap), for: .touchUpInside)
        rememberButton.addTarget(self, action: #selector(handleRememberTap), for: .touchUpInside)

        actionBar.axis = .horizontal
        actionBar.distribution = .equalSpacing
        actionBar.alignment = .center
        actionBar.spacing = 72
        actionBar.addArrangedSubview(forgotButton)
        actionBar.addArrangedSubview(rememberButton)
        actionBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(actionBar)

        // Session Complete View
        completeView.axis = .vertical
        completeView.alignment = .center
        completeView.spacing = 16
        completeView.isHidden = true
        completeView.translatesAutoresizingMaskIntoConstraints = false

        let checkImage = UIImageView(image: UIImage(systemName: "checkmark.seal.fill"))
        checkImage.tintColor = Theme.remembered
        checkImage.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 52)

        completeTitle.font = .systemFont(ofSize: 28, weight: .bold)
        completeTitle.text = "Session Complete"
        completeTitle.textAlignment = .center

        completeSubtitle.font = .systemFont(ofSize: 16, weight: .regular)
        completeSubtitle.textColor = .secondaryLabel
        completeSubtitle.textAlignment = .center
        completeSubtitle.numberOfLines = 0

        var learnCfg = UIButton.Configuration.filled()
        learnCfg.cornerStyle = .capsule
        learnCfg.title = "Learn 10 New Cards"
        learnCfg.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 26, bottom: 14, trailing: 26)
        learnCfg.baseBackgroundColor = Theme.accent
        learnMoreButton.configuration = learnCfg
        learnMoreButton.addTarget(self, action: #selector(handleLearnMoreNew), for: .touchUpInside)

        var doneCfg = UIButton.Configuration.tinted()
        doneCfg.cornerStyle = .capsule
        doneCfg.title = "Done"
        doneCfg.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 32, bottom: 12, trailing: 32)
        doneButton.configuration = doneCfg
        doneButton.addTarget(self, action: #selector(handleClose), for: .touchUpInside)

        completeView.addArrangedSubview(checkImage)
        completeView.addArrangedSubview(completeTitle)
        completeView.addArrangedSubview(completeSubtitle)
        completeView.setCustomSpacing(26, after: completeSubtitle)
        completeView.addArrangedSubview(learnMoreButton)
        completeView.addArrangedSubview(doneButton)
        view.addSubview(completeView)

        let preferredWidth = stackContainer.widthAnchor.constraint(equalTo: view.safeAreaLayoutGuide.widthAnchor, constant: -36)
        preferredWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            progressStack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
            progressStack.leadingAnchor.constraint(equalTo: stackContainer.leadingAnchor, constant: 4),
            progressStack.trailingAnchor.constraint(equalTo: stackContainer.trailingAnchor, constant: -4),
            progressBar.heightAnchor.constraint(equalToConstant: 5),

            stackContainer.topAnchor.constraint(equalTo: progressStack.bottomAnchor, constant: 12),
            stackContainer.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            stackContainer.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
            stackContainer.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 18),
            stackContainer.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -18),
            preferredWidth,
            stackContainer.bottomAnchor.constraint(equalTo: actionBar.topAnchor, constant: -20),

            actionBar.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            actionBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20),

            completeView.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            completeView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 32),
            completeView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -32)
        ])
    }

    private func configureGradeButton(_ button: UIButton, symbol: String, color: UIColor) {
        var cfg = UIButton.Configuration.tinted()
        cfg.cornerStyle = .capsule
        cfg.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .bold))
        cfg.baseForegroundColor = color
        cfg.baseBackgroundColor = color
        button.configuration = cfg
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 60),
            button.heightAnchor.constraint(equalToConstant: 60)
        ])
    }

    private func bindAudioCallbacks() {
        container.audioStore.onPlaybackStateChanged = { [weak self] isPlaying in
            self?.topCardView?.audioBar.isPlaying = isPlaying
        }
    }

    // MARK: - Queue Loading

    private func fetchItemsForCurrentMode() -> [StudyItem] {
        switch mode {
        case .today(let deckId, _):
            return (try? container.database.fetchTodayQueue(deckId: deckId)) ?? []
        case .due(let deckId, _):
            return (try? container.database.fetchDueQueue(deckId: deckId, limit: 100)) ?? []
        case .newCards(let deckId, _, let limit):
            return (try? container.database.fetchNewQueue(deckId: deckId, limit: limit)) ?? []
        }
    }

    private func loadInitialQueue() {
        let items = fetchItemsForCurrentMode()
        queue = items.map { QueueEntry(item: $0, isRetry: false) }
        initialCount = queue.count
        completedUniqueCount = 0
        forgottenCount = 0
    }

    // MARK: - Rendering

    private func renderCards() {
        topCardView?.removeFromSuperview()
        nextCardView?.removeFromSuperview()
        topCardView = nil
        nextCardView = nil
        container.audioStore.stop()

        updateHUD()

        guard let current = queue.first else {
            showSessionComplete()
            return
        }

        completeView.isHidden = true
        progressStack.isHidden = false
        stackContainer.isHidden = false
        actionBar.isHidden = false
        rebuildOverflowMenu()

        if queue.count > 1 {
            let nextEntry = queue[1]
            let preview = SwipeCardView()
            preview.translatesAutoresizingMaskIntoConstraints = false
            preview.configure(with: nextEntry.item, isRetry: nextEntry.isRetry)
            preview.isUserInteractionEnabled = false
            preview.transform = CGAffineTransform(scaleX: 0.95, y: 0.95).translatedBy(x: 0, y: 12)
            preview.alpha = 0.7
            stackContainer.addSubview(preview)
            pinCard(preview)
            nextCardView = preview
        }

        let cardView = SwipeCardView()
        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.configure(with: current.item, isRetry: current.isRetry)

        cardView.onReveal = { [weak self] in
            guard let self else { return }
            if self.container.settings.autoPlayAudio {
                self.playAudio(for: current.item)
            }
        }

        cardView.onSwiped = { [weak self] direction in
            self?.completeGrade(direction: direction)
        }

        cardView.onPlayAudio = { [weak self] in
            guard let self else { return }
            if self.container.audioStore.isPlaying {
                self.container.audioStore.stop()
            } else {
                self.playAudio(for: current.item)
            }
        }

        stackContainer.addSubview(cardView)
        pinCard(cardView)
        topCardView = cardView
    }

    private func pinCard(_ cardView: UIView) {
        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: stackContainer.topAnchor),
            cardView.leadingAnchor.constraint(equalTo: stackContainer.leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: stackContainer.trailingAnchor),
            cardView.bottomAnchor.constraint(equalTo: stackContainer.bottomAnchor)
        ])
    }

    private func updateHUD() {
        let uniqueRemaining = queue.filter { !$0.isRetry }.count
        let total = max(initialCount, completedUniqueCount + max(uniqueRemaining, queue.isEmpty ? 0 : 1))
        let progress = total > 0 ? Float(completedUniqueCount) / Float(total) : 0
        progressBar.setProgress(min(progress, 1.0), animated: true)

        countLabel.text = total > 0 ? "\(completedUniqueCount)/\(total)" : ""
        undoBarButton.isEnabled = !undoStack.isEmpty
        rebuildOverflowMenu()
    }

    private func playAudio(for item: StudyItem) {
        container.audioStore.play(
            audioKey: item.card.audioKey,
            fallbackText: item.card.audioText
        )
    }

    // MARK: - Grading & Requeue

    private func completeGrade(direction: SwipeCardView.SwipeDirection) {
        guard !queue.isEmpty else { return }
        let entry = queue.removeFirst()
        let rating: ReviewRating = (direction == .right) ? .remembered : .forgotten
        let shouldRequeue = (rating == .forgotten)

        if let result = try? container.database.recordReview(
            item: entry.item,
            rating: rating,
            wasRequeued: shouldRequeue
        ) {
            hasUnsyncedSessionChanges = true
            undoStack.append(result.undo)
            let updatedItem = StudyItem(
                card: entry.item.card,
                deckName: entry.item.deckName,
                autoPlayAudio: entry.item.autoPlayAudio,
                srs: result.outcome.srs
            )

            if shouldRequeue {
                forgottenCount += 1
                let insertIdx = min(3, queue.count)
                queue.insert(QueueEntry(item: updatedItem, isRetry: true), at: insertIdx)
            } else {
                completedUniqueCount += 1
            }
        }

        if queue.isEmpty && hasUnsyncedSessionChanges {
            triggerBackgroundSync()
        }
        postDataDidChange()
        promoteNextCard()
    }

    private func promoteNextCard() {
        if let preview = nextCardView {
            UIView.animate(withDuration: 0.22, animations: {
                preview.transform = .identity
                preview.alpha = 1
            }, completion: { _ in
                self.renderCards()
            })
        } else {
            renderCards()
        }
    }

    private func showSessionComplete() {
        progressStack.isHidden = true
        stackContainer.isHidden = true
        actionBar.isHidden = true
        completeView.isHidden = false
        doneButton.isHidden = !isModalSession

        let deckId = mode.deckId
        let remainingNew = ((try? container.database.fetchNewQueue(deckId: deckId, limit: 10)) ?? []).count

        if initialCount == 0 {
            completeTitle.text = "All caught up"
            completeSubtitle.text = nil
            completeSubtitle.isHidden = true
        } else {
            completeTitle.text = "Done for now"
            completeSubtitle.text = "\(completedUniqueCount) reviewed"
            completeSubtitle.isHidden = false
        }

        learnMoreButton.isHidden = (remainingNew == 0)
        if remainingNew > 0 {
            var cfg = learnMoreButton.configuration
            cfg?.title = "Learn \(remainingNew) more"
            learnMoreButton.configuration = cfg
        }
    }

    private func rebuildOverflowMenu() {
        var actions: [UIMenuElement] = []

        let autoPlay = container.settings.autoPlayAudio
        let audioToggle = UIAction(
            title: autoPlay ? "Mute Auto-Play" : "Auto-Play Audio",
            image: UIImage(systemName: autoPlay ? "speaker.slash" : "speaker.wave.2")
        ) { [weak self] _ in
            guard let self else { return }
            self.container.settings.autoPlayAudio.toggle()
            if !self.container.settings.autoPlayAudio {
                self.container.audioStore.stop()
            }
            self.rebuildOverflowMenu()
        }
        actions.append(audioToggle)

        if !queue.isEmpty {
            let bury = UIAction(title: "Skip for Today", image: UIImage(systemName: "clock.arrow.circlepath")) { [weak self] _ in
                guard let self, !self.queue.isEmpty else { return }
                let current = self.queue.removeFirst()
                try? self.container.database.buryCardForToday(cardId: current.item.card.id)
                self.hasUnsyncedSessionChanges = true
                self.postDataDidChange()
                self.renderCards()
            }
            actions.append(bury)
        }

        menuBarButton.menu = UIMenu(children: actions)
    }

    private func triggerBackgroundSync() {
        guard container.settings.isConfigured else { return }
        hasUnsyncedSessionChanges = false
        let syncEngine = container.syncEngine
        Task.detached(priority: .utility) {
            if let summary = try? await syncEngine.sync(), summary.hasChanges {
                await MainActor.run {
                    NotificationCenter.default.post(name: .mochifyDataDidChange, object: nil)
                }
            }
        }
    }

    // MARK: - Actions

    @objc private func handleClose() {
        dismiss(animated: true)
    }

    @objc private func handleUndo() {
        guard let last = undoStack.popLast() else { return }
        try? container.database.undoReview(last)

        if last.wasRequeued {
            if let idx = queue.firstIndex(where: { $0.item.card.id == last.cardId && $0.isRetry }) {
                queue.remove(at: idx)
            }
            forgottenCount = max(0, forgottenCount - 1)
        } else {
            completedUniqueCount = max(0, completedUniqueCount - 1)
        }

        queue.insert(QueueEntry(item: last.studyItem, isRetry: false), at: 0)
        initialCount = max(initialCount, completedUniqueCount + 1)
        postDataDidChange()
        renderCards()
    }

    @objc private func handleForgotTap() {
        topCardView?.programmaticallySwipe(.left)
    }

    @objc private func handleRememberTap() {
        topCardView?.programmaticallySwipe(.right)
    }

    @objc private func handleLearnMoreNew() {
        let deckId = mode.deckId
        let newItems = (try? container.database.fetchNewQueue(deckId: deckId, limit: 10)) ?? []
        guard !newItems.isEmpty else { return }
        queue = newItems.map { QueueEntry(item: $0, isRetry: false) }
        initialCount = queue.count
        completedUniqueCount = 0
        forgottenCount = 0
        undoStack.removeAll()
        renderCards()
    }
}
