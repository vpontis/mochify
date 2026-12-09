import UIKit

final class DeckDetailViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate, UISearchResultsUpdating {
    private let container: AppContainer
    private var deck: Deck
    private var summary: DeckSummary?

    private var rows: [(card: Card, srs: CardSRS?)] = []
    private var selectedFilter: CardFilter = .all
    private var searchQuery: String = ""
    private var currentNowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)

    private let actionsRow = UIStackView()
    private let reviewDueButton = UIButton(type: .system)
    private let learnNewButton = UIButton(type: .system)
    private let filterControl = UISegmentedControl(items: CardFilter.allCases.map(\.title))
    private let searchController = UISearchController(searchResultsController: nil)
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
    private let emptyLabel = UILabel()

    init(container: AppContainer, deck: Deck) {
        self.container = container
        self.deck = deck
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private lazy var deckMenuButton = UIBarButtonItem(
        image: UIImage(systemName: "ellipsis"),
        menu: nil
    )

    override func viewDidLoad() {
        super.viewDidLoad()
        title = deck.name
        view.backgroundColor = Theme.background
        navigationItem.largeTitleDisplayMode = .always
        navigationItem.rightBarButtonItem = deckMenuButton

        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = "Search cards in \(deck.name)"
        navigationItem.searchController = searchController

        setupViews()
        reloadAll()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadAll),
            name: .mochifyDataDidChange,
            object: nil
        )
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadAll()
    }

    private func setupViews() {
        actionsRow.axis = .horizontal
        actionsRow.spacing = 10
        actionsRow.distribution = .fillEqually
        actionsRow.translatesAutoresizingMaskIntoConstraints = false
        actionsRow.addArrangedSubview(reviewDueButton)
        actionsRow.addArrangedSubview(learnNewButton)

        reviewDueButton.addTarget(self, action: #selector(handleReviewDue), for: .touchUpInside)
        learnNewButton.addTarget(self, action: #selector(handleLearnNew), for: .touchUpInside)

        filterControl.selectedSegmentIndex = 0
        filterControl.addTarget(self, action: #selector(filterChanged), for: .valueChanged)
        filterControl.translatesAutoresizingMaskIntoConstraints = false

        let controlsStack = UIStackView(arrangedSubviews: [actionsRow, filterControl])
        controlsStack.axis = .vertical
        controlsStack.spacing = 10
        controlsStack.translatesAutoresizingMaskIntoConstraints = false

        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.keyboardDismissMode = .onDrag
        collectionView.register(CardGridCell.self, forCellWithReuseIdentifier: CardGridCell.reuseId)

        emptyLabel.text = "No matching cards"
        emptyLabel.font = .systemFont(ofSize: 15, weight: .regular)
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.textAlignment = .center
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(controlsStack)
        view.addSubview(collectionView)
        view.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            controlsStack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            controlsStack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            controlsStack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),

            collectionView.topAnchor.constraint(equalTo: controlsStack.bottomAnchor, constant: 10),
            collectionView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: collectionView.centerYAnchor)
        ])
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { _, env in
            let width = env.container.effectiveContentSize.width
            let columns: Int
            if width >= 720 {
                columns = 4
            } else if width >= 520 {
                columns = 3
            } else {
                columns = 2
            }

            let itemSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                heightDimension: .estimated(118)
            )
            let item = NSCollectionLayoutItem(layoutSize: itemSize)

            let groupSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0),
                heightDimension: .estimated(118)
            )
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: groupSize,
                repeatingSubitem: item,
                count: columns
            )
            group.interItemSpacing = .fixed(10)

            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = 10
            section.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 16, bottom: 24, trailing: 16)
            return section
        }
    }

    @objc private func reloadAll() {
        if let summaries = try? container.database.fetchDeckSummaries(),
           let latest = summaries.first(where: { $0.deck.id == deck.id }) {
            self.summary = latest
            self.deck = latest.deck
            self.title = latest.deck.name
        }

        updateActionButtons()
        rebuildDeckMenu()

        currentNowMs = Int64(Date().timeIntervalSince1970 * 1000)
        rows = (try? container.database.searchCards(
            query: searchQuery,
            deckId: deck.id,
            filter: selectedFilter,
            nowMs: currentNowMs
        )) ?? []
        emptyLabel.isHidden = !rows.isEmpty
        collectionView.reloadData()
    }

    private func updateActionButtons() {
        let due = summary?.dueCount ?? 0
        let newCount = summary?.newCount ?? 0

        reviewDueButton.isHidden = (due == 0)
        if due > 0 {
            var cfg = UIButton.Configuration.filled()
            cfg.cornerStyle = .large
            cfg.baseBackgroundColor = Theme.accent
            cfg.title = "Review Due (\(due))"
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 11, leading: 12, bottom: 11, trailing: 12)
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .systemFont(ofSize: 15, weight: .semibold)
                return out
            }
            reviewDueButton.configuration = cfg
        }

        learnNewButton.isHidden = (newCount == 0)
        if newCount > 0 {
            let batch = min(newCount, max(1, deck.dailyNewLimit))
            var cfg = due > 0 ? UIButton.Configuration.tinted() : UIButton.Configuration.filled()
            cfg.cornerStyle = .large
            cfg.baseBackgroundColor = due > 0 ? Theme.newBadge : Theme.accent
            cfg.baseForegroundColor = due > 0 ? Theme.newBadge : .white
            cfg.title = "Learn \(batch) New"
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 11, leading: 12, bottom: 11, trailing: 12)
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .systemFont(ofSize: 15, weight: .semibold)
                return out
            }
            learnNewButton.configuration = cfg
        }

        actionsRow.isHidden = (due == 0 && newCount == 0)
    }

    // MARK: - Actions

    @objc private func filterChanged() {
        selectedFilter = CardFilter(rawValue: filterControl.selectedSegmentIndex) ?? .all
        reloadAll()
    }

    func updateSearchResults(for searchController: UISearchController) {
        searchQuery = searchController.searchBar.text ?? ""
        reloadAll()
    }

    @objc private func handleReviewDue() {
        presentStudy(mode: .due(deckId: deck.id, title: deck.name))
    }

    private func rebuildDeckMenu() {
        let options = [0, 5, 10, 15, 20, 30]
        let items = options.map { count in
            let title = count == 0 ? "Off (0 / day)" : "\(count) / day"
            return UIAction(
                title: title,
                state: deck.dailyNewLimit == count ? .on : .off
            ) { [weak self] _ in
                guard let self else { return }
                self.deck.dailyNewLimit = count
                try? self.container.database.saveDeck(self.deck)
                NotificationCenter.default.post(name: .mochifyDataDidChange, object: nil)
                self.rebuildDeckMenu()
                self.updateActionButtons()
            }
        }
        let dailyMenu = UIMenu(
            title: "New Cards per Day",
            options: .displayInline,
            children: items
        )
        deckMenuButton.menu = UIMenu(children: [dailyMenu])
    }

    @objc private func handleLearnNew() {
        let count = deck.dailyNewLimit > 0 ? deck.dailyNewLimit : 10
        presentStudy(mode: .newCards(deckId: deck.id, title: deck.name, limit: count))
    }

    private func presentStudy(mode: StudyMode) {
        let vc = StudyViewController(container: container, mode: mode)
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    // MARK: - UICollectionViewDataSource

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        rows.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: CardGridCell.reuseId, for: indexPath) as? CardGridCell else {
            return UICollectionViewCell()
        }
        let row = rows[indexPath.item]
        cell.configure(card: row.card, srs: row.srs, nowMs: currentNowMs)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let card = rows[indexPath.item].card
        let previewVC = CardPreviewViewController(container: container, card: card)
        previewVC.configureSheet()
        present(previewVC, animated: true)
    }
}

// MARK: - CardGridCell

private final class CardGridCell: UICollectionViewCell {
    static let reuseId = "CardGridCell"

    private let frontLabel = UILabel()
    private let backLabel = UILabel()
    private let statusPill = PillView()
    private let audioIcon = UIImageView(image: UIImage(systemName: "speaker.wave.2.fill"))

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: CardGridCell, _) in
            self.contentView.layer.borderColor = Theme.cardBorder.cgColor
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        contentView.backgroundColor = Theme.cardSurface
        contentView.layer.cornerRadius = 16
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 1
        contentView.layer.borderColor = Theme.cardBorder.cgColor

        frontLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        frontLabel.textColor = .label
        frontLabel.numberOfLines = 2

        backLabel.font = .systemFont(ofSize: 13, weight: .regular)
        backLabel.textColor = .secondaryLabel
        backLabel.numberOfLines = 2

        audioIcon.tintColor = .tertiaryLabel
        audioIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        audioIcon.setContentHuggingPriority(.required, for: .horizontal)

        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let bottomRow = UIStackView(arrangedSubviews: [statusPill, spacer, audioIcon])
        bottomRow.axis = .horizontal
        bottomRow.alignment = .center
        bottomRow.spacing = 6

        let vSpacer = UIView()
        vSpacer.setContentHuggingPriority(.defaultLow, for: .vertical)

        let stack = UIStackView(arrangedSubviews: [frontLabel, backLabel, vSpacer, bottomRow])
        stack.axis = .vertical
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
            contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 112)
        ])
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.12) {
                self.contentView.alpha = self.isHighlighted ? 0.7 : 1.0
            }
        }
    }

    func configure(card: Card, srs: CardSRS?, nowMs: Int64) {
        frontLabel.text = card.front
        backLabel.text = card.back
        audioIcon.isHidden = (card.audioKey?.isEmpty != false)

        if card.suspended {
            statusPill.configure(text: "Suspended", color: Theme.forgotten)
        } else if let srs, srs.state != .new {
            if let dueAt = srs.dueAt, dueAt <= nowMs {
                statusPill.configure(text: "Due", color: Theme.accent)
            } else {
                statusPill.configure(
                    text: FSRSScheduler.formatInterval(days: srs.scheduledDays),
                    color: Theme.remembered
                )
            }
        } else {
            statusPill.configure(text: "New", color: Theme.newBadge)
        }
    }
}
