import SwiftUI

/// 我的收藏 — liked albums and followed artists.
struct CollectionsView: View {
    private enum Tab: String, CaseIterable, Identifiable {
        case albums = "专辑"
        case artists = "歌手"

        var id: String { rawValue }
    }

    @State private var tab: Tab = .albums
    @State private var isLoading = true
    @State private var qqAlbums: [QQMusicAuth.AlbumSummary] = []
    @State private var qqArtists: [QQMusicAuth.ArtistSummary] = []

    @EnvironmentObject private var account: AccountStore
    @Environment(\.openDestination) private var openDestination
    @ObservedObject private var qqAuth = QQMusicAuth.shared
    @ObservedObject private var coverFlow = CoverFlowCatalogCenter.shared

    private var isQQMode: Bool { !account.hasAuthCookie && qqAuth.isLoggedIn }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases) { tab in
                        Text(LocalizedStringKey(tab.rawValue)).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 180)
                .padding(.horizontal, Theme.Layout.contentInset)
                .padding(.top, 12)

                if isQQMode {
                    if isLoading && qqAlbums.isEmpty && qqArtists.isEmpty {
                        ProgressView()
                            .frame(maxWidth: .infinity, minHeight: 300)
                    } else {
                        switch tab {
                        case .albums:
                            if qqAlbums.isEmpty {
                                EmptyStateView(icon: "square.stack", title: "还没有收藏专辑")
                                    .frame(minHeight: 300)
                            } else {
                                CardGrid {
                                    ForEach(qqAlbums) { album in
                                        NavigationLink {
                                            QQAlbumDetailView(album: album)
                                        } label: {
                                            CoverCardBody(
                                                coverURL: URL(string: album.coverURL),
                                                title: album.name,
                                                subtitle: album.artistName
                                            )
                                        }
                                        .buttonStyle(.interactiveCard)
                                    }
                                }
                                .padding(.horizontal, Theme.Layout.contentInset)
                            }
                        case .artists:
                            if qqArtists.isEmpty {
                                EmptyStateView(icon: "music.microphone", title: "还没有关注歌手")
                                    .frame(minHeight: 300)
                            } else {
                                CardGrid(minWidth: 140) {
                                    ForEach(qqArtists) { artist in
                                        NavigationLink {
                                            QQArtistDetailView(artist: artist)
                                        } label: {
                                            VStack(spacing: 10) {
                                                CachedAsyncImage(url: URL(string: artist.coverURL))
                                                    .frame(width: 128, height: 128)
                                                    .clipShape(Circle())
                                                Text(artist.name)
                                                    .font(.system(size: 13, weight: .medium))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                            }
                                            .frame(width: 140)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.interactiveCard)
                                    }
                                }
                                .padding(.horizontal, Theme.Layout.contentInset)
                            }
                        }
                    }
                } else if isLoading, account.likedAlbums.isEmpty, account.likedArtists.isEmpty {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    switch tab {
                    case .albums:
                        if account.likedAlbums.isEmpty {
                            EmptyStateView(icon: "square.stack", title: "还没有收藏专辑")
                                .frame(minHeight: 300)
                        } else {
                            CardGrid {
                                ForEach(account.likedAlbums) { album in
                                    let destination = Destination.album(album.id)
                                    Button {
                                        openDestination(destination)
                                    } label: {
                                        CoverCardBody(
                                            coverURL: album.picUrl?.resizedImageURL(384),
                                            title: album.name,
                                            subtitle: album.artistName
                                        )
                                    }
                                    .buttonStyle(.interactiveCard)
                                    .playlistPreloadBreathing(for: destination)
                                }
                            }
                            .padding(.horizontal, Theme.Layout.contentInset)
                        }
                    case .artists:
                        if account.likedArtists.isEmpty {
                            EmptyStateView(icon: "music.microphone", title: "还没有关注歌手")
                                .frame(minHeight: 300)
                        } else {
                            CardGrid(minWidth: 140) {
                                ForEach(account.likedArtists) { artist in
                                    NavigationLink(value: Destination.artist(artist.id)) {
                                        VStack(spacing: 10) {
                                            CachedAsyncImage(url: artist.picUrl?.resizedImageURL(256))
                                                .frame(width: 128, height: 128)
                                                .clipShape(Circle())
                                            Text(artist.name)
                                                .font(.system(size: 13, weight: .medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                        }
                                        .frame(width: 140)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.interactiveCard)
                                }
                            }
                            .padding(.horizontal, Theme.Layout.contentInset)
                        }
                    }
                }
                PlayerClearanceSpacer()
            }
        }
        .navigationTitle("我的收藏")
        .task {
            publishCoverFlow()
            if isQQMode {
                let res = await qqAuth.fetchCollections()
                qqAlbums = res.albums
                qqArtists = res.artists
            } else {
                await account.refreshSublists()
            }
            isLoading = false
            publishCoverFlow()
        }
        .onAppear { publishCoverFlow() }
        .onChange(of: tab) { _ in publishCoverFlow() }
        .onChange(of: isLoading) { _ in
            coverFlow.isLoading = isLoading
            publishCoverFlow()
        }
        .onChange(of: account.likedAlbums) { _ in publishCoverFlow() }
        .onChange(of: qqAlbums) { _ in publishCoverFlow() }
    }

    /// Supplies the album cards shown by the full-screen Cover Flow overlay.
    @MainActor
    private func publishCoverFlow() {
        coverFlow.isShowingAlbums = tab == .albums
        coverFlow.isLoading = isLoading
        guard tab == .albums else {
            coverFlow.albums = []
            return
        }
        if isQQMode {
            coverFlow.albums = qqAlbums.map { album in
                CoverFlowItem(
                    id: "qqalbum:\(album.id)",
                    coverURL: album.coverURL.resizedImageURL(768),
                    title: album.name,
                    subtitle: album.artistName,
                    platform: .qq,
                    target: .qqAlbum(mid: album.mid, name: album.name),
                    destination: .qqTrackAlbum(album)
                )
            }
        } else {
            coverFlow.albums = account.likedAlbums.map { album in
                CoverFlowItem(
                    id: "album:\(album.id)",
                    coverURL: album.picUrl?.resizedImageURL(768),
                    title: album.name,
                    subtitle: album.artistName,
                    platform: account.activePlatform,
                    target: .album(album.id, name: album.name),
                    destination: .album(album.id)
                )
            }
        }
    }
}
