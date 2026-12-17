import Combine
import SwiftUI

/// Shares the current track artwork and palette between app surfaces.
@MainActor
final class NowPlayingArtworkStore: ObservableObject {
    /// The app-root store. A plain reference at the root (not an observed
    /// object) so palette/artwork publishes never re-evaluate the root
    /// body; only the views that read the store observe it.
    static let shared = NowPlayingArtworkStore()

    typealias ImageLoader = (URL, @escaping ImageCache.CachedImageHandler) async -> PlatformImage?

    @Published private(set) var colors: ArtworkColors = .fallback
    @Published private(set) var artwork: PlatformImage?
    @Published private(set) var trackID: Int?

    private struct Request: Equatable {
        let trackID: Int
        let artworkURL: String
        let imageURL: URL
    }

    private let imageLoader: ImageLoader
    private var request: Request?
    private var loadTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    private var artworkURL: String?
    private var artworkIsNeeded = false

    init(
        player: PlayerService?,
        imageLoader: @escaping ImageLoader = { url, onCachedImage in
            await ImageCache.shared.image(for: url, onCachedImage: onCachedImage)
        }
    ) {
        self.imageLoader = imageLoader

        guard let player else { return }
        player.$currentTrack
            .sink { [weak self] track in
                self?.update(trackID: track?.id, artworkURL: track?.album.picUrl)
            }
            .store(in: &cancellables)
    }

    convenience init() {
        self.init(player: PlayerService.shared)
    }

    func update(trackID: Int?, artworkURL: String?) {
        guard self.trackID != trackID || self.artworkURL != artworkURL else { return }

        cancelArtworkLoad()
        self.trackID = trackID
        self.artworkURL = artworkURL
        // Keep the previous artwork and palette until the new track's loads:
        // resetting to the fallback here flashed the whole page dark on
        // every track change. Only a track with no artwork at all clears.
        if trackID == nil {
            artwork = nil
            colors = .fallback
        }

        loadArtworkForCurrentTrack()
    }

    func setArtworkNeeded(_ artworkIsNeeded: Bool) {
        guard self.artworkIsNeeded != artworkIsNeeded else { return }
        self.artworkIsNeeded = artworkIsNeeded

        if artworkIsNeeded {
            loadArtworkForCurrentTrack()
        } else {
            cancelArtworkLoad()
            artwork = nil
            colors = .fallback
        }
    }

    private func loadArtworkForCurrentTrack() {
        guard artworkIsNeeded else { return }

        // R5: same 1024px cover as the lock screen and the full player, so
        // every surface shares one download / disk file / memory entry.
        guard let trackID,
              let artworkURL,
              let imageURL = artworkURL.resizedImageURL(1024) else {
            return
        }

        let request = Request(
            trackID: trackID,
            artworkURL: artworkURL,
            imageURL: imageURL
        )
        self.request = request
        let imageLoader = imageLoader
        loadTask = Task { [weak self] in
            let image = await imageLoader(request.imageURL) { [weak self] preview in
                guard !Task.isCancelled, let self, self.request == request else { return }
                self.artwork = preview
                // Sampling off the main thread: this lands on the
                // track-change frame. Preview and full cover share
                // one coalesced extraction under the same key.
                Task { [weak self] in
                    let colors = await ArtworkPalette.extractAsync(
                        from: preview, cacheKey: request.artworkURL)
                    guard let self, self.request == request else { return }
                    self.colors = colors
                }
            }
            guard !Task.isCancelled,
                  let self,
                  self.request == request else {
                return
            }

            self.loadTask = nil
            guard let image else { return }
            self.artwork = image
            let colors = await ArtworkPalette.extractAsync(
                from: image, cacheKey: request.artworkURL)
            guard !Task.isCancelled, self.request == request else { return }
            self.colors = colors
        }
    }

    private func cancelArtworkLoad() {
        loadTask?.cancel()
        loadTask = nil
        request = nil
    }
}
