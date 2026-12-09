import UIKit

final class DeckListViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let container: AppContainer
    private var summaries: [DeckSummary] = []

    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let refreshControl = UIRefreshControl()
    private let emptyLabel = UILabel()

    private var totalDueCount: Int {
        summaries.reduce(0) { $0 + $1.dueCount }
    }

    private var showsReviewAllSection: Bool {
        totalDueCount > 0
    }

    init(container: AppContainer) {
        self.container = container
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Decks"
        view.backgroundColor = Theme.background

        setupTableView()
        reloadData()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadData),
            name: .mochifyDataDidChange,
            object: nil
        )
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadData()
    }

    private func setupTableView() {
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(DeckRowCell.self, forCellReuseIdentifier: DeckRowCell.reuseId)
        tableView.register(ReviewAllCell.self, forCellReuseIdentifier: ReviewAllCell.reuseId)
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 88

        refreshControl.addTarget(self, action: #selector(handlePullToRefresh), for: .valueChanged)
        tableView.refreshControl = refreshControl

        emptyLabel.text = "Syncing your decks..."
        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        emptyLabel.font = .systemFont(ofSize: 16, weight: .regular)
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(tableView)
        view.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            emptyLabel.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -32)
        ])
    }

    @objc private func reloadData() {
        summaries = (try? container.database.fetchDeckSummaries()) ?? []
        emptyLabel.isHidden = !summaries.isEmpty
        tableView.reloadData()
    }

    // MARK: - Actions

    @objc private func handlePullToRefresh() {
        guard container.settings.isConfigured else {
            refreshControl.endRefreshing()
            return
        }

        Task {
            do {
                _ = try await container.syncEngine.sync()
                await MainActor.run {
                    self.refreshControl.endRefreshing()
                    self.reloadData()
                }
            } catch {
                await MainActor.run {
                    self.refreshControl.endRefreshing()
                    let alert = UIAlertController(title: "Sync Error", message: error.localizedDescription, preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: "OK", style: .default))
                    self.present(alert, animated: true)
                }
            }
        }
    }

    private func presentStudy(mode: StudyMode) {
        let vc = StudyViewController(container: container, mode: mode)
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    // MARK: - UITableViewDataSource

    func numberOfSections(in tableView: UITableView) -> Int {
        showsReviewAllSection ? 2 : 1
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if showsReviewAllSection && section == 0 {
            return 1
        }
        return summaries.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if showsReviewAllSection && indexPath.section == 0 {
            guard let cell = tableView.dequeueReusableCell(withIdentifier: ReviewAllCell.reuseId, for: indexPath) as? ReviewAllCell else {
                return UITableViewCell()
            }
            cell.configure(dueCount: totalDueCount)
            return cell
        }

        guard let cell = tableView.dequeueReusableCell(withIdentifier: DeckRowCell.reuseId, for: indexPath) as? DeckRowCell else {
            return UITableViewCell()
        }
        cell.configure(with: summaries[indexPath.row])
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        if showsReviewAllSection && indexPath.section == 0 {
            presentStudy(mode: .due(deckId: nil, title: "All Due"))
            return
        }

        let summary = summaries[indexPath.row]
        let detailVC = DeckDetailViewController(container: container, deck: summary.deck)
        navigationController?.pushViewController(detailVC, animated: true)
    }
}

// MARK: - ReviewAllCell

private final class ReviewAllCell: UITableViewCell {
    static let reuseId = "ReviewAllCell"

    private let iconView = UIImageView(image: UIImage(systemName: "rectangle.stack.fill"))
    private let titleLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = Theme.accent
        selectedBackgroundView = {
            let v = UIView()
            v.backgroundColor = Theme.accent.withAlphaComponent(0.8)
            return v
        }()

        iconView.tintColor = .white
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textColor = .white

        let stack = UIStackView(arrangedSubviews: [iconView, titleLabel])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 15),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -15)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(dueCount: Int) {
        titleLabel.text = "Review All Due (\(dueCount))"
    }
}

// MARK: - DeckRowCell

private final class DeckRowCell: UITableViewCell {
    static let reuseId = "DeckRowCell"

    private let titleLabel = UILabel()
    private let countLabel = UILabel()
    private let duePill = PillView()
    private let newPill = PillView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        accessoryType = .disclosureIndicator
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        titleLabel.font = .systemFont(ofSize: 18, weight: .semibold)
        titleLabel.numberOfLines = 1

        countLabel.font = .systemFont(ofSize: 13, weight: .regular)
        countLabel.textColor = .secondaryLabel
        countLabel.setContentHuggingPriority(.required, for: .horizontal)

        let topRow = UIStackView(arrangedSubviews: [titleLabel, countLabel])
        topRow.axis = .horizontal
        topRow.alignment = .firstBaseline
        topRow.spacing = 8

        let pillSpacer = UIView()
        pillSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let pillsRow = UIStackView(arrangedSubviews: [duePill, newPill, pillSpacer])
        pillsRow.axis = .horizontal
        pillsRow.alignment = .center
        pillsRow.spacing = 8

        let stack = UIStackView(arrangedSubviews: [topRow, pillsRow])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8)
        ])
    }

    func configure(with summary: DeckSummary) {
        titleLabel.text = summary.deck.name
        countLabel.text = "\(summary.totalCount) cards"

        if summary.dueCount > 0 {
            duePill.configure(text: "\(summary.dueCount) due", color: Theme.accent)
        } else {
            duePill.configure(text: "0 due", color: .secondaryLabel, muted: true)
        }

        if summary.newCount > 0 {
            newPill.isHidden = false
            newPill.configure(text: "\(summary.newCount) new", color: Theme.newBadge)
        } else {
            newPill.isHidden = true
        }
    }
}
