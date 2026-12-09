import UIKit

final class AudioPlayerBar: UIView {
    var onPlayTapped: (() -> Void)?

    private let playButton = UIButton(type: .system)

    var isPlaying: Bool = false {
        didSet { updatePlayButton() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        playButton.translatesAutoresizingMaskIntoConstraints = false
        playButton.addTarget(self, action: #selector(handlePlay), for: .touchUpInside)

        addSubview(playButton)
        NSLayoutConstraint.activate([
            playButton.topAnchor.constraint(equalTo: topAnchor),
            playButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            playButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            playButton.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)
        ])

        updatePlayButton()
    }

    private func updatePlayButton() {
        var config = UIButton.Configuration.tinted()
        config.cornerStyle = .capsule
        config.image = UIImage(systemName: isPlaying ? "stop.fill" : "speaker.wave.2.fill")
        config.imagePadding = 6
        config.title = isPlaying ? "Stop" : "Listen"
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14)
        config.baseForegroundColor = Theme.accent
        config.baseBackgroundColor = Theme.accent
        playButton.configuration = config
    }

    @objc private func handlePlay() {
        onPlayTapped?()
    }
}
