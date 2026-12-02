import Foundation

/// Read-only projection of a verified session snapshot. Missing values remain absent.
struct CarPlayMusicCardState: Equatable {
    let title: String?
    let artist: String?
    let album: String?
    let playback: CarPlayMediaMetadata.Playback?
    let artwork: Data?

    static func resolve(_ session: CarPlayMediaMetadataSession, generation: UUID) -> Self? {
        guard session.generation == generation, let value = session.snapshot, value.isValid else { return nil }
        guard value.title != nil || value.artist != nil || value.album != nil || value.playback != nil || value.artwork != nil else { return nil }
        return Self(title: value.title, artist: value.artist, album: value.album, playback: value.playback, artwork: value.artwork)
    }

    /// Limit decoded image dimensions as well as the compressed payload size.
    static func acceptsArtworkDimensions(width: Int, height: Int) -> Bool {
        width > 0 && height > 0 && width <= 4096 && height <= 4096 && width <= 8_388_608 / height
    }
}

#if canImport(UIKit) && canImport(ImageIO)
import UIKit
import ImageIO

/// Detached receiver-side card; no transport, subscription, playback controls or default layout.
/// The future compositor must supply the current session and explicitly place this view.
@MainActor
final class CarPlayMusicCardView: UIView {
    private let artworkView = UIImageView()
    private let titleLabel = UILabel()
    private let artistLabel = UILabel()
    private let albumLabel = UILabel()
    private let playbackLabel = UILabel()
    private var rendered: CarPlayMusicCardState?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        backgroundColor = .secondarySystemBackground
        artworkView.contentMode = .scaleAspectFit
        artworkView.clipsToBounds = true
        artworkView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let labels = [titleLabel, artistLabel, albumLabel, playbackLabel]
        for label in labels {
            label.numberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            label.font = .preferredFont(forTextStyle: .caption1)
            label.adjustsFontForContentSizeCategory = true
            label.textColor = .label
        }
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        let textStack = UIStackView(arrangedSubviews: labels)
        textStack.axis = .vertical
        textStack.spacing = 2
        let stack = UIStackView(arrangedSubviews: [artworkView, textStack])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let width = artworkView.widthAnchor.constraint(equalToConstant: 64)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            width, artworkView.heightAnchor.constraint(equalTo: artworkView.widthAnchor)
        ])
        clear()
    }
    required init?(coder: NSCoder) { return nil }

    func update(session: CarPlayMediaMetadataSession, generation: UUID) {
        render(CarPlayMusicCardState.resolve(session, generation: generation))
    }
    func render(_ state: CarPlayMusicCardState?) {
        guard let state else { clear(); return }
        guard state != rendered else { return }
        let artworkChanged = state.artwork != rendered?.artwork
        rendered = state
        set(titleLabel, state.title)
        set(artistLabel, state.artist)
        set(albumLabel, state.album)
        let playback: String?
        switch state.playback {
        case .playing?: playback = NSLocalizedString("Playing", comment: "CarPlay music status")
        case .paused?: playback = NSLocalizedString("Paused", comment: "CarPlay music status")
        case .stopped?: playback = NSLocalizedString("Stopped", comment: "CarPlay music status")
        case nil: playback = nil
        }
        set(playbackLabel, playback)
        if artworkChanged { artworkView.image = state.artwork.flatMap { Self.thumbnail($0) } }
        artworkView.isHidden = artworkView.image == nil
        isHidden = artworkView.isHidden && [titleLabel, artistLabel, albumLabel, playbackLabel].allSatisfy { $0.isHidden }
    }
    func clear() {
        rendered = nil
        artworkView.image = nil
        artworkView.isHidden = true
        for label in [titleLabel, artistLabel, albumLabel, playbackLabel] { set(label, nil) }
        isHidden = true
    }
    private func set(_ label: UILabel, _ text: String?) {
        label.text = text
        label.isHidden = text == nil
    }
    private static func thumbnail(_ data: Data) -> UIImage? {
        guard data.count <= 2_097_152,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              CarPlayMusicCardState.acceptsArtworkDimensions(width: width, height: height),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 256,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}
#endif
