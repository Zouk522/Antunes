import Combine
import SwiftUI

#if os(iOS) || os(macOS)

/// Plays whole albums and playlists from their Cover Flow cards, without opening them.
@MainActor
final class CoverFlowPlayback: ObservableObject {
    static let shared = CoverFlowPlayback()
    @Published private(set) var loading: CoverFlowTarget?
    private var request: Task<Void, Never>?

    func play(_ target: CoverFlowTarget) {
        guard loading != target else { return }
        request?.cancel()
        loading = target
        request = Task { [weak self] in
            guard let self else { return }
            do {
                switch target {
                case .album(let id, let name):
                    try await self.playAlbum(id, name: name)
                case .qqAlbum(let mid, _):
                    await self.playQQAlbum(mid)
                case .playlist(let id, let name):
                    try await self.playPlaylist(id, name: name)
                case .qqPlaylist(let id, _):
                    await self.playQQPlaylist(id)
                case .track:
                    break
                }
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled {
                    ToastCenter.shared.show(error.localizedDescription)
                }
            }
            if !Task.isCancelled { self.loading = nil }
        }
    }

    private func playAlbum(_ id: Int, name: String) async throws {
        let response = try await MusicAPI.album(id: id)
        try Task.checkCancellation()
        guard !response.songs.isEmpty else { throw MusicProviderError.missingTrack }
        PlayerService.shared.play(tracks: response.songs, source: .album(id),
                                  context: .album(id: id, name: name))
    }

    private func playQQAlbum(_ mid: String) async {
        guard let detail = await QQMusicAuth.shared.fetchAlbumDetail(albumMid: mid),
              !detail.songs.isEmpty else {
            ToastCenter.shared.show(String(localized: "专辑暂无歌曲"))
            return
        }
        guard !Task.isCancelled else { return }
        PlayerService.shared.play(tracks: detail.songs, source: .none)
    }

    /// The saved copy, or the first page, is enough to start with.
    private func playPlaylist(_ id: Int, name: String) async throws {
        let content = PlaylistContent(playlistID: id)
        await content.load()
        try Task.checkCancellation()
        guard !content.orderedTracks.isEmpty else {
            ToastCenter.shared.show(content.errorMessage ?? String(localized: "歌单暂无歌曲"))
            return
        }
        PlayerService.shared.play(tracks: content.orderedTracks, source: .playlist(id),
                                  context: .playlist(id: id, name: name))
    }

    private func playQQPlaylist(_ id: String) async {
        do {
            let detail = try await QQMusicAuth.shared.fetchPlaylistDetail(dissid: id)
            guard !Task.isCancelled else { return }
            guard !detail.tracks.isEmpty else {
                ToastCenter.shared.show(String(localized: "歌单暂无歌曲"))
                return
            }
            PlayerService.shared.play(tracks: detail.tracks, source: .none)
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { ToastCenter.shared.show(error.localizedDescription) }
        }
    }
}

/// The play control in the centered card's corner.
struct CoverFlowPlayButton: View {
    let item: CoverFlowItem
    let side: CGFloat
    let onPlay: () -> Void
    @ObservedObject private var playback = CoverFlowPlayback.shared
    @State private var isPlaying = PlayerService.shared.isPlaying
    @State private var source = PlayerService.shared.source
    @State private var trackID = PlayerService.shared.currentTrack?.id

    private var isCurrent: Bool { item.target.isCurrent(source: source, trackID: trackID) }
    private var size: CGFloat { max(36, min(48, side * 0.17)) }

    private var isPlayable: Bool {
        if case .track(let id) = item.target { return id > 0 }
        return true
    }

    var body: some View {
        if isPlayable {
            let pauses = isCurrent && isPlaying
            Button {
                if isCurrent { PlayerService.shared.togglePlayPause() } else { onPlay() }
            } label: {
                ZStack {
                    Circle().fill(.black.opacity(0.45))
                    Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.5)
                    if playback.loading == item.target {
                        ProgressView().tint(.white).controlSize(.small)
                    } else {
                        Image(systemName: pauses ? "pause.fill" : "play.fill")
                            .font(.system(size: size * 0.42, weight: .semibold))
                            .foregroundStyle(.white)
                            .offset(x: pauses ? 0 : size * 0.03)
                    }
                }
                .frame(width: size, height: size)
                // Easier to hit than it looks.
                .padding(8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(pauses ? "暂停" : "播放")
            .accessibilityIdentifier("coverFlowPlay")
            .onReceive(PlayerService.shared.$isPlaying.removeDuplicates()) { isPlaying = $0 }
            .onReceive(PlayerService.shared.$source.removeDuplicates()) { source = $0 }
            .onReceive(PlayerService.shared.$currentTrack.map { $0?.id }.removeDuplicates()) { trackID = $0 }
        }
    }
}

#endif
