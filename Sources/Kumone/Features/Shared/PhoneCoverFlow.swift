import QuartzCore
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

#if os(iOS) || os(macOS)

/// The back control is owned by the main window while Cover Flow is up, so it
/// stays put while the row is pushed in and out.
@MainActor
final class CoverFlowControls {
    static let shared = CoverFlowControls()
    private(set) var back: (() -> Void)?
    private var owner: UUID?

    var isAttached: Bool { owner != nil }

    func attach(_ owner: UUID, back: (() -> Void)?) {
        self.owner = owner
        self.back = back
    }

    func detach(_ owner: UUID) {
        guard self.owner == owner else { return }
        self.owner = nil
        back = nil
    }
}

private struct PushedDestinationKey: EnvironmentKey {
    static let defaultValue: Destination? = nil
}

extension EnvironmentValues {
    /// The navigation entry a pushed page belongs to, even after it shows another platform's page.
    var pushedDestination: Destination? {
        get { self[PushedDestinationKey.self] }
        set { self[PushedDestinationKey.self] = newValue }
    }
}

extension View {
    /// Offers a detail page's songs to Cover Flow across iPhone, iPad, and Mac.
    func phoneCoverFlow(title: String, tracks: [Track], isLoading: Bool, cover: String?,
                        source: PlaySource, context: PlayContext?,
                        origin: QueuePlaylistOrigin? = nil) -> some View {
        modifier(CoverFlowSongsPublisher(songs: .init(title: title, tracks: tracks, isLoading: isLoading,
                                                      cover: cover, source: source, context: context, origin: origin)))
    }
}

struct PhoneFlowSongs: Equatable {
    /// Shown centered above the row.
    let title: String
    let tracks: [Track]
    /// More than these may still come; without it an empty page has nothing to lay out.
    let isLoading: Bool
    /// Stands in for songs without a cover.
    let cover: String?
    let source: PlaySource
    let context: PlayContext?
    /// Local aggregate / QQ playlists carry an origin used by the Dock's recently played list.
    let origin: QueuePlaylistOrigin?

    init(title: String, tracks: [Track], isLoading: Bool, cover: String?,
         source: PlaySource, context: PlayContext?, origin: QueuePlaylistOrigin? = nil) {
        self.title = title
        self.tracks = tracks
        self.isLoading = isLoading
        self.cover = cover
        self.source = source
        self.context = context
        self.origin = origin
    }
}

/// The detail pages' songs, by navigation entry.
@MainActor
final class PhoneFlowCenter: ObservableObject {
    static let shared = PhoneFlowCenter()
    @Published private(set) var songs: [Destination: PhoneFlowSongs] = [:]
    /// Where each row stopped.
    var focus: [CoverFlowOverlay.Page: String] = [:]
    private var order: [Destination] = []
    private var cards: [Destination: [CoverFlowItem]] = [:]

    /// Laid out once per list, so turning a long one stays smooth.
    func cards(of destination: Destination) -> [CoverFlowItem] {
        if let known = cards[destination] { return known }
        guard let songs = songs[destination] else { return [] }
        let built = CoverFlowItem.songs(songs)
        cards[destination] = built
        return built
    }

    func publish(_ value: PhoneFlowSongs, for destination: Destination) {
        order.removeAll { $0 == destination }
        order.append(destination)
        // Only pages still on a navigation stack are asked for; the rest fade out of use.
        while order.count > 12 {
            let oldest = order.removeFirst()
            songs[oldest] = nil
            cards[oldest] = nil
        }
        guard songs[destination] != value else { return }
        if songs[destination]?.tracks != value.tracks || songs[destination]?.cover != value.cover {
            cards[destination] = nil
        }
        songs[destination] = value
    }
}

private struct CoverFlowSongsPublisher: ViewModifier {
    let songs: PhoneFlowSongs
    @Environment(\.pushedDestination) private var destination

    func body(content: Content) -> some View {
        content
            .onAppear { publish(songs) }
            .onChange(of: songs, perform: publish)
    }

    private func publish(_ songs: PhoneFlowSongs) {
        guard let destination else { return }
        PhoneFlowCenter.shared.publish(songs, for: destination)
    }
}

/// The saved albums shown by the collections Cover Flow. `CollectionsView`
/// publishes here while it is on screen; the overlay only reads it.
@MainActor
final class CoverFlowCatalogCenter: ObservableObject {
    static let shared = CoverFlowCatalogCenter()
    @Published var albums: [CoverFlowItem] = []
    @Published var isShowingAlbums = true
    @Published var isLoading = false
    /// Not observed: it changes with every cover that passes.
    var focusedAlbum: String?
}

/// Full-canvas Cover Flow over the active song page, or over the saved albums
/// of 我的收藏. Shared by iPhone landscape, iPad, and Mac.
struct CoverFlowOverlay: View {
    enum Page: Hashable {
        case albums
        case songs(Destination)

        init?(path: [Destination]) {
            switch path.last {
            case .collections?: self = .albums
            case .playlist?, .radarPlaylist?, .chartPlaylist?, .album?, .daily?, .recents?,
                 .cloud?, .downloaded?, .localPlaylist?, .allPlatformLiked?, .recommendationSongs?,
                 .qqTrackAlbum?:
                self = .songs(path[path.count - 1])
            default:
                #if os(iOS)
                switch path.last {
                case .createdPlaylist?, .otherCreatedPlaylist?, .createdQQPlaylist?,
                     .createdQQSavedPlaylist?:
                    self = .songs(path[path.count - 1])
                default:
                    return nil
                }
                #else
                return nil
                #endif
            }
        }

        #if os(iOS)
        init?(tab: IOSTab, path: [Destination], collectionsTab: Bool = true) {
            guard let page = Page(path: path) else { return nil }
            if page == .albums, !collectionsTab { return nil }
            self = page
        }

        /// Whether the given navigation state currently has a Cover Flow row to show.
        @MainActor
        static func isAvailable(tab: IOSTab, path: [Destination], collectionsTab: Bool) -> Bool {
            guard let page = Page(path: path) else { return false }
            return page != .albums || collectionsTab
        }
        #endif
    }

    let page: Page
    /// The page below this one, when it has a row of its own.
    let previous: Page?
    /// Pops the navigation entry below the overlay.
    let onBack: (() -> Void)?
    /// Pushes a destination whose songs the overlay is turning into.
    var openDestination: (Destination) -> Void = { _ in }
    /// iPhone only displays Cover Flow when turned sideways; iPad and Mac are width-driven.
    var requiresLandscape = true
    /// Hide status bar and home indicator on iPhone landscape; keep them visible on iPad.
    var hidesSystemOverlays = true
    /// Slide in on mount (navigation transition); set false for an in-place style toggle.
    var animatesEntrySlide = true
    /// Top padding for the centered page title.
    var topInset: CGFloat = 6
    /// Horizontal margin reserved on each side of the title for floating controls.
    var titleHorizontalInset: CGFloat = 80
    /// Height reserved below the row for the floating chrome bar.
    var bottomInset: CGFloat = 96

    @ObservedObject private var center = PhoneFlowCenter.shared
    @ObservedObject private var catalog = CoverFlowCatalogCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    /// The page whose row is mounted.
    @State private var shown: Page?
    @State private var flip = CoverFlowFlip()
    @State private var size = CGSize.zero
    @State private var isTurning = false
    @State private var isWaiting = false
    @State private var turn: Task<Void, Never>?
    /// The row being left, while its picture slides away.
    @State private var hidesRow = false
    /// Being pushed in: Core Animation draws the floor too.
    @State private var hidesFloor = false
    @State private var controlsOwner = UUID()

    private var displayed: Page { shown ?? page }

    private func canDisplay(in size: CGSize) -> Bool {
        size.width > 0 && size.height > 0 && (!requiresLandscape || size.width > size.height)
    }

    var body: some View {
        GeometryReader { proxy in
            let active = canDisplay(in: proxy.size)
            ZStack {
                if active {
                    let items = items(of: displayed)
                    if hasRow(displayed) || isTurning {
                        let _ = attachControls()
                        flow(items)
                    } else {
                        let _ = CoverFlowControls.shared.detach(controlsOwner)
                    }
                } else {
                    let _ = CoverFlowControls.shared.detach(controlsOwner)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .onAppear {
                size = proxy.size
                if animatesEntrySlide && !reduceMotion && turn == nil && !flip.isActive && canDisplay(in: proxy.size) {
                    shown = page
                    enter(in: proxy.size)
                }
            }
            .onChange(of: proxy.size) { next in
                // A turned phone or resized window lays everything out anew.
                size = next
                settle(on: displayed)
            }
        }
        .ignoresSafeArea()
        .onAppear {
            guard turn == nil && !flip.isActive else { return }
            settle(on: page)
            enter()
        }
        .onChange(of: page) { next in
            // During a turn this is the page it leads to; its row mounts behind the turning cover.
            if isTurning { mount(next) } else { settle(on: next) }
        }
        .onDisappear {
            CoverFlowControls.shared.detach(controlsOwner)
            turn?.cancel()
            flip.end()
        }
    }

    @ViewBuilder
    private func flow(_ items: [CoverFlowItem]) -> some View {
        flowContent(items)
            .clipped()
            .modifier(CoverFlowSystemOverlayModifier(hides: hidesSystemOverlays))
            .transition(.opacity)
            .onAppear {
                // A search field underneath must not keep the keyboard up.
                dismissUnderlyingFocus()
            }
            .onDisappear { CoverFlowControls.shared.detach(controlsOwner) }
    }

    private func dismissUnderlyingFocus() {
        #if os(iOS)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #elseif os(macOS)
        NSApp.keyWindow?.makeFirstResponder(nil)
        #endif
    }

    /// Hands the main window's back button what it does while this row is up.
    private func attachControls() {
        CoverFlowControls.shared.attach(controlsOwner, back: onBack.map { back in { leave(back) } })
    }

    /// The floor and the row: what moves when Cover Flow comes or goes.
    private func flowContent(_ items: [CoverFlowItem]) -> some View {
        ZStack {
            Color(white: CoverFlowReflection.floor(colorScheme)).opacity(hidesFloor ? 0 : 1)
            ZStack {
                if hidesRow {
                    Color.clear
                } else if !items.isEmpty {
                    CoverFlowView(items: items, initialID: initial(of: displayed), bottomInset: bottomInset,
                                  topInset: topInset, showsControls: !isTurning, onFocus: focus,
                                  onPlay: play, onOpen: open)
                        .allowsHitTesting(!isTurning)
                } else if !isTurning {
                    emptyState
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(displayed)
            .transition(.opacity)
            // iOS 16 gives touches to the hosted view's container even when the view declines
            // them; the row below ignores its own while it turns.
            CoverFlowFlipHost(flip: flip).allowsHitTesting(false)
            if isWaiting { ProgressView().controlSize(.large) }
            titleBar
            if onBack != nil, !hidesRow, !isTurning {
                Button {
                    if let onBack { leave(onBack) }
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")
                .padding(.leading, 16)
                .padding(.top, topInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .opacity(hidesRow || isTurning ? 0 : 1)
                .allowsHitTesting(!(hidesRow || isTurning))
            }
        }
    }

    /// The page's name, centered at the top, level with the back button.
    private var titleBar: some View {
        let rowHeight: CGFloat = 44
        return Text(title(of: displayed))
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(height: rowHeight)
            .padding(.horizontal, titleHorizontalInset)
            .padding(.top, topInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .opacity(hidesRow || isTurning ? 0 : 1)
            .allowsHitTesting(false)
            .accessibilityAddTraits(.isHeader)
    }

    private func title(of page: Page) -> String {
        switch page {
        case .albums: return String(localized: "我的收藏")
        case .songs: return songs(of: page)?.title ?? ""
        }
    }

    // MARK: - Switching

    /// Cover Flow brought up over an ordinary page, as a tab or a page pushed on: the floor
    /// and row come in from the side the page does. The live row is hidden meanwhile and
    /// takes over, at the same place, once the picture is in.
    private func enter(in knownSize: CGSize? = nil) {
        guard !reduceMotion, animatesEntrySlide else { return }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            isTurning = true
            hidesRow = true
            hidesFloor = true
        }
        if let knownSize, canDisplay(in: knownSize) {
            let cards = items(of: displayed)
            flip.enter(row: cards, index: cards.isEmpty ? 0 : start(of: displayed, in: cards),
                       forward: true, size: knownSize,
                       bottomInset: bottomInset, scale: displayScale,
                       floor: CoverFlowReflection.floor(colorScheme))
            turn = Task {
                guard await pause(CoverFlowFlip.Timing.slide + 0.02) else { return }
                await handOver()
            }
            return
        }
        turn = Task {
            // The size is known once laid out.
            guard await pause(0) else { return }
            guard canDisplay(in: size) else { return await handOver() }
            let cards = items(of: displayed)
            flip.enter(row: cards, index: cards.isEmpty ? 0 : start(of: displayed, in: cards),
                       forward: true, size: size,
                       bottomInset: bottomInset, scale: displayScale,
                       floor: CoverFlowReflection.floor(colorScheme))
            guard await pause(CoverFlowFlip.Timing.slide + 0.02) else { return }
            await handOver()
        }
    }

    /// Hands over from the picture to the live row. The live row, with its caption and
    /// play button, is drawn under the picture first, and the picture, drawn to match it,
    /// then goes. Cutting straight over would leave a frame without the row; hiding the
    /// caption and button until the end would show them coming back.
    private func handOver() async {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            hidesFloor = false
            hidesRow = false
            isTurning = false
        }
        guard flip.isActive, await pause(0.05) else { return }
        flip.fadeOut(duration: 0.1)
        guard await pause(0.11) else { return }
        flip.end()
    }

    /// Mounts the row behind the floor, pushes its picture in, then hands over to it.
    private func arrive(at next: Page) async {
        hidesRow = false
        guard await waitForCards(of: next) else { return }
        isWaiting = false
        let cards = items(of: next)
        if !cards.isEmpty {
            let index = start(of: next, in: cards)
            guard await loadCovers(of: cards, around: index, within: 0.3) else { return }
            isWaiting = false
            flip.pushOut(fades: false)
            let rest = flip.slideIn(row: cards, index: index)
            guard await pause(rest + 0.03) else { return }
        } else {
            // An empty row shows once the last one is out of the way.
            flip.pushOut(fades: true)
            guard await pause(CoverFlowFlip.Timing.slide) else { return }
        }
        await handOver()
    }

    /// The covers the pushed picture will show, loaded first so it does not come in gray
    /// and then change. Whatever is still on its way after `within` fills in later.
    /// False when the push was called off.
    private func loadCovers(of cards: [CoverFlowItem], around index: Int, within seconds: Double) async -> Bool {
        let urls = cards[max(0, index - 6)..<min(cards.count, index + 7)].compactMap(\.coverURL)
            .filter { ImageCache.shared.cachedImage(for: $0) == nil }
        guard !urls.isEmpty else { return true }
        for url in urls {
            Task { _ = await ImageCache.shared.image(for: url) }
        }
        let deadline = CACurrentMediaTime() + seconds
        while CACurrentMediaTime() < deadline {
            if urls.allSatisfy({ ImageCache.shared.cachedImage(for: $0) != nil }) { return true }
            guard await pause(0.02) else { return false }
        }
        return !Task.isCancelled
    }

    private func hasRow(_ page: Page) -> Bool {
        switch page {
        case .albums: return catalog.isShowingAlbums
        case .songs: return true
        }
    }

    /// Songs not yet published, or still on their way; saved albums while the grid loads.
    private var isLoadingRow: Bool {
        switch displayed {
        case .albums: return catalog.isLoading
        case .songs: return songs?.isLoading ?? true
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if isLoadingRow {
            ProgressView().controlSize(.large)
        } else {
            VStack(spacing: 10) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 40, weight: .regular))
                    .foregroundStyle(.secondary)
                Text(emptyMessage)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.bottom, bottomInset)
            .accessibilityElement(children: .combine)
        }
    }

    private var emptyMessage: String {
        switch displayed {
        case .albums: return String(localized: "暂无收藏的专辑")
        case .songs: return String(localized: "暂无歌曲")
        }
    }

    // MARK: - Turning

    /// The iPod's way into an album: the centered cover turns over while the rest move
    /// aside, and the next row gathers around its back. Going back turns it the other way.
    private func go(to next: Page, forward: Bool, navigate: @escaping () -> Void) {
        // While songs are awaited the cover rests, and may turn back.
        guard !isTurning || isWaiting else { return }
        turn?.cancel()
        isWaiting = false
        var row = items(of: displayed)
        var index = row.firstIndex { $0.id == lastFocus(on: displayed) } ?? 0
        if flip.isActive, let resting = flip.resting {
            row = [resting]
            index = 0
        }
        guard canDisplay(in: size), row.indices.contains(index) else { return navigate() }
        let known = items(of: next)
        let back = known.isEmpty ? row[index] : known[start(of: next, in: known)]
        if !reduceMotion {
            flip.begin(row: row, index: index, back: back, forward: forward, size: size,
                       bottomInset: bottomInset, scale: displayScale,
                       floor: CoverFlowReflection.floor(colorScheme))
        }
        isTurning = true
        turn = Task {
            // The turn is under way before the page below starts to open.
            guard await pause(0.02) else { return }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still, navigate)
            guard await pause(reduceMotion ? 0.05 : CoverFlowFlip.Timing.leave - 0.06),
                  await waitForCards(of: next) else { return }
            isWaiting = false
            let cards = items(of: next)
            if flip.isActive {
                var rest = flip.startedAt + CoverFlowFlip.Timing.flip - CACurrentMediaTime()
                if !cards.isEmpty {
                    flip.arrive(row: cards, index: start(of: next, in: cards))
                    rest = max(rest, CoverFlowFlip.Timing.arrive)
                }
                guard await pause(max(0, rest) + 0.03) else { return }
            }
            flip.end()
            // Without cards the row shows that it is empty, or still loading.
            withAnimation(.easeOut(duration: 0.22)) { isTurning = false }
        }
    }

    private func leave(_ navigate: @escaping () -> Void) {
        if let previous {
            go(to: previous, forward: false, navigate: navigate)
        } else {
            flip.end()
            navigate()
        }
    }

    private func mount(_ page: Page) {
        var still = Transaction()
        still.disablesAnimations = !reduceMotion
        if reduceMotion { still.animation = .easeInOut(duration: 0.25) }
        withTransaction(still) { shown = page }
    }

    private func settle(on page: Page) {
        turn?.cancel()
        flip.end()
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            shown = page
            hidesFloor = false
            hidesRow = false
            isTurning = false
            isWaiting = false
        }
    }

    private func pause(_ seconds: Double) async -> Bool {
        (try? await Task.sleep(for: .seconds(seconds))) != nil
    }

    /// Songs just opened may still be on their way. False when the turn was called off.
    private func waitForCards(of next: Page) async -> Bool {
        guard case .songs(let destination) = next else { return true }
        let start = Date()
        while !Task.isCancelled {
            let waited = Date().timeIntervalSince(start)
            if let songs = PhoneFlowCenter.shared.songs[destination] {
                if !songs.tracks.isEmpty || !songs.isLoading { return true }
            } else if waited > 2 {
                return true
            }
            if waited > 10 { return true }
            if waited > 0.4 { isWaiting = true }
            guard await pause(0.03) else { return false }
        }
        return false
    }

    // MARK: - Cards

    private var songs: PhoneFlowSongs? { songs(of: displayed) }

    private func songs(of page: Page) -> PhoneFlowSongs? {
        guard case .songs(let destination) = page else { return nil }
        return center.songs[destination]
    }

    private func items(of page: Page) -> [CoverFlowItem] {
        switch page {
        case .albums: return catalog.albums
        case .songs(let destination): return center.cards(of: destination)
        }
    }

    private func initial(of page: Page) -> String? {
        // What is playing from here comes first, then where the row was left.
        if let songs = songs(of: page), PlayerService.shared.source == songs.source,
           let current = PlayerService.shared.currentTrack,
           songs.tracks.contains(where: { $0.id == current.id }) {
            return String(current.id)
        }
        return lastFocus(on: page)
    }

    private func lastFocus(on page: Page) -> String? {
        switch page {
        case .albums: return catalog.focusedAlbum
        case .songs: return center.focus[page]
        }
    }

    private func start(of page: Page, in cards: [CoverFlowItem]) -> Int {
        let id = initial(of: page)
        return cards.firstIndex { $0.id == id } ?? 0
    }

    private func focus(_ id: String) {
        switch displayed {
        case .albums: catalog.focusedAlbum = id
        case .songs: center.focus[displayed] = id
        }
    }

    // MARK: - Actions

    private func play(_ item: CoverFlowItem) {
        guard case .track(let id) = item.target else { return CoverFlowPlayback.shared.play(item.target) }
        guard let songs, let track = songs.tracks.first(where: { $0.id == id }) else { return }
        PlayerService.shared.play(tracks: songs.tracks, source: songs.source, origin: songs.origin,
                                  startAt: track, context: songs.context)
    }

    private func open(_ item: CoverFlowItem) {
        switch item.target {
        case .album(let id, _):
            let destination = item.destination ?? .album(id)
            go(to: .songs(destination), forward: true) { openDestination(destination) }
        case .qqAlbum:
            guard let destination = item.destination else { return }
            go(to: .songs(destination), forward: true) { openDestination(destination) }
        case .playlist(let id, _):
            let destination = item.destination ?? .playlist(id)
            go(to: .songs(destination), forward: true) { openDestination(destination) }
        case .qqPlaylist:
            guard let destination = item.destination else { return }
            go(to: .songs(destination), forward: true) { openDestination(destination) }
        case .track(let id):
            // The song already playing opens the player instead of starting over.
            if PlayerService.shared.currentTrack?.id == id {
                PlayerService.shared.showNowPlaying = true
            } else {
                play(item)
            }
        }
    }
}

private struct CoverFlowSystemOverlayModifier: ViewModifier {
    let hides: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
        if hides {
            content
                .statusBarHidden()
                .persistentSystemOverlays(.hidden)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

private extension CoverFlowItem {
    static func songs(_ songs: PhoneFlowSongs) -> [CoverFlowItem] {
        var seen: [Int: Int] = [:]
        return songs.tracks.map { track in
            let repeats = seen[track.id, default: 0]
            seen[track.id] = repeats + 1
            let cover = track.album.picUrl?.isEmpty == false ? track.album.picUrl : songs.cover
            return CoverFlowItem(id: repeats == 0 ? String(track.id) : "\(track.id)#\(repeats)",
                                 coverURL: cover?.resizedImageURL(768),
                                 title: track.name, subtitle: track.artistNames,
                                 target: .track(track.id))
        }
    }
}

#endif
