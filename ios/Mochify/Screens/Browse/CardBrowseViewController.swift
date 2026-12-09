import UIKit

final class CardBrowseViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UISearchResultsUpdating {
    private let container: AppContainer
    private let deckId: String?

    private var rows: [(card: Card, srs: CardSRS?)] = []
    private var selectedFilter: CardFilter = .all
    private var searchQuery: String = ""
    private var currentNowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)

    private let filterControl = UISegmentedControl(items: CardFilter.allCases.map(\.title))
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let searchController = UISearchController(searchResultsController: nil)

    init(container: AppContainer, deckId: String?, deckName: String) {
        self.container = container
        self.deckId = deckId
        super.init(nibName: nil, bundle: nil)
        self.title = deckName
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.largeTitleDisplayMode = .never

        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = "Search words, translations, notes..."
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false

        filterControl.selectedSegmentIndex = 0
        filterControl.addTarget(self, action: #selector(filterChanged), for: .valueChanged)
        filterControl.translatesAutoresizingMaskIntoConstraints = false

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 64
        tableView.keyboardDismissMode = .onDrag
        tableView.register(CardBrowseRowCell.self, forCellReuseIdentifier: CardBrowseRowCell.reuseId)

        view.addSubview(filterControl)
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            filterControl.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            filterControl.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            filterControl.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),

            tableView.topAnchor.constraint(equalTo: filterControl.bottomAnchor, constant: 8),
            tableView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        reloadCards()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadCards),
            name: .mochifyDataDidChange,
            object: nil
        )
    }

    @objc private func reloadCards() {
        currentNowMs = Int64(Date().timeIntervalSince1970 * 1000)
        rows = (try? container.database.searchCards(
            query: searchQuery,
            deckId: deckId,
            filter: selectedFilter,
            nowMs: currentNowMs
        )) ?? []
        tableView.reloadData()
    }

    @objc private func filterChanged() {
        selectedFilter = CardFilter(rawValue: filterControl.selectedSegmentIndex) ?? .all
        reloadCards()
    }

    func updateSearchResults(for searchController: UISearchController) {
        let next = searchController.searchBar.text ?? ""
        guard next != searchQuery else { return }
        searchQuery = next
        reloadCards()
    }

    // MARK: - TableView

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(
            withIdentifier: CardBrowseRowCell.reuseId,
            for: indexPath
        ) as? CardBrowseRowCell else {
            return UITableViewCell()
        }
        let row = rows[indexPath.row]
        cell.configure(card: row.card, srs: row.srs, nowMs: currentNowMs)
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let card = rows[indexPath.row].card
        let previewVC = CardPreviewViewController(container: container, card: card)
        previewVC.configureSheet()
        present(previewVC, animated: true)
    }
}

// MARK: - CardBrowseRowCell (reusable, zero per-scroll view allocation)

private final class CardBrowseRowCell: UITableViewCell {
    static let reuseId = "CardBrowseRowCell"

    private let frontLabel = UILabel()
    private let backLabel = UILabel()
    private let statusPill = PillView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        frontLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        frontLabel.textColor = .label
        frontLabel.numberOfLines = 1

        backLabel.font = .systemFont(ofSize: 14, weight: .regular)
        backLabel.textColor = .secondaryLabel
        backLabel.numberOfLines = 1

        let textStack = UIStackView(arrangedSubviews: [frontLabel, backLabel])
        textStack.axis = .vertical
        textStack.spacing = 2
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let rowStack = UIStackView(arrangedSubviews: [textStack, statusPill])
        rowStack.axis = .horizontal
        rowStack.alignment = .center
        rowStack.spacing = 12
        rowStack.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(rowStack)
        NSLayoutConstraint.activate([
            rowStack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            rowStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            rowStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16)
        ])
    }

    func configure(card: Card, srs: CardSRS?, nowMs: Int64) {
        frontLabel.text = card.front
        backLabel.text = card.back

        if card.suspended {
            statusPill.configure(text: "Suspended", color: Theme.forgotten)
        } else if let srs, srs.state != .new {
            if let dueAt = srs.dueAt, dueAt <= nowMs {
                statusPill.configure(text: "Due", color: Theme.accent)
            } else {
                statusPill.configure(text: FSRSScheduler.formatInterval(days: srs.scheduledDays), color: Theme.remembered)
            }
        } else {
            statusPill.configure(text: "New", color: Theme.newBadge)
        }
    }
}
