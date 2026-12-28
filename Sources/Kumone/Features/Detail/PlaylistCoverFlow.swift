import SwiftUI
import QuartzCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

#if os(iOS) || os(macOS)

/// What a Cover Flow card opens or plays.
enum CoverFlowTarget: Hashable {
    case album(Int, name: String)
    case qqAlbum(mid: String, name: String)
    case playlist(Int, name: String)
    case qqPlaylist(id: String, name: String)
    case track(Int)

    func isCurrent(source: PlaySource, trackID: Int?) -> Bool {
        guard let trackID else { return false }
        switch (self, source) {
        case (.track(let id), _): return id == trackID
        case (.album(let id, _), .album(let current)): return id == current
        case (.playlist(let id, _), .playlist(let current)): return id == current
        default: return false
        }
    }
}

/// One cover in the row.
///
/// `CoverFlowStripItem` is kept as a compatibility alias for the existing
/// playlist/album detail pages. New pages can pass a full `target` so the
/// centred cover's play button can play an album or playlist without opening it.
struct CoverFlowItem: Identifiable, Equatable {
    let id: String
    let coverURL: URL?
    let title: String
    let subtitle: String
    var platform: MusicPlatform? = nil
    var target: CoverFlowTarget
    /// Navigation destination for cards that open another page (albums/playlists).
    var destination: Destination? = nil

    init(id: String, coverURL: URL?, title: String, subtitle: String,
         platform: MusicPlatform? = nil, target: CoverFlowTarget? = nil,
         destination: Destination? = nil) {
        self.id = id
        self.coverURL = coverURL
        self.title = title
        self.subtitle = subtitle
        self.platform = platform
        self.target = target ?? .track(Int(id) ?? 0)
        self.destination = destination
    }
}

typealias CoverFlowStripItem = CoverFlowItem

/// Where each cover stands, in multiples of the cover's side.
///
/// After the classic Cover Flow: the centered cover faces the viewer, the rest
/// turn towards it and overlap. Interpolating one slot in between keeps every
/// position continuous while the row is dragged.
struct CoverFlowGeometry: Equatable {
    static let reflectionRatio: CGFloat = 0.42
    private static let sideAngle: Double = 66
    private static let sideScale: CGFloat = 0.9
    private static let firstGap: CGFloat = 0.62
    private static let step: CGFloat = 0.25
    private static let perspective: CGFloat = 0.24

    let side: CGFloat
    let center: CGPoint
    /// Covers that can be seen on each side of the centered one.
    let reach: Int

    /// The gap between a cover's reflection and its caption.
    static let captionGap: CGFloat = 14

    private init(side: CGFloat, center: CGPoint, reach: Int) {
        self.side = side
        self.center = center
        self.reach = reach
    }

    init(size: CGSize, fitsSafariBars: Bool = false) {
        if fitsSafariBars {
            // The caption sits over the reflection. Reserve the taller of the two,
            // including the 1pt seam, and center the entire visible stack.
            let margin = min(18, size.height * 0.06)
            let available = max(1, size.height - 2 * margin)
            let captionHeight = Self.captionGap + 21 + 3 + 16
            let reflectedSide = (available - 1) / (1 + Self.reflectionRatio)
            side = max(1, min(size.width * 0.46, reflectedSide, available - captionHeight))
            let belowCover = max(captionHeight, 1 + side * Self.reflectionRatio)
            center = CGPoint(x: size.width / 2, y: (size.height - belowCover) / 2)
        } else {
            // Cap the centered cover on large Mac/iPad canvases so neighbouring
            // covers, reflection and captions keep balanced proportions.
            side = min(400, max(60, min(size.height * 0.66, size.width * 0.46)))
            // The covers and their captions are balanced as one block.
            center = CGPoint(x: size.width / 2, y: max(side / 2 + 8, size.height * 0.46))
        }
        let slots = (size.width / 2 / side - Self.firstGap) / Self.step
        reach = max(2, Int(slots.rounded(.up)) + 2)
    }

    func x(_ distance: CGFloat) -> CGFloat {
        let near = min(1, max(-1, distance))
        return (near * Self.firstGap + (distance - near) * Self.step) * side
    }

    /// The finger's travel that moves the row by one cover.
    var dragStep: CGFloat { side * 0.42 }

    func dimming(_ distance: CGFloat) -> Double {
        let distance = abs(distance)
        return Double(min(0.6, min(1, distance) * 0.16 + max(0, distance - 1) * 0.05))
    }

    /// How far a flip pushes the neighbours of the centered cover aside.
    func spread(_ distance: CGFloat, flip: CGFloat) -> CGFloat {
        min(1, max(-1, distance)) * abs(flip) * side * 0.7
    }

    /// The turn about the cover's own center; the reflection below it follows.
    /// `flip` turns the centered cover further: ±1 is edge-on, ±2 its back.
    func pose(_ distance: CGFloat, flip: CGFloat = 0) -> CATransform3D {
        let near = min(1, max(-1, distance))
        let centered = 1 - abs(near)
        // Like the iPod's, the turning cover comes a little closer.
        let lift = 1 + 0.12 * CGFloat(abs(sin(Double(flip) * Double.pi / 2))) * centered
        let scale = (1 - abs(near) * (1 - Self.sideScale)) * lift
        let angle = Double(flip * centered) * 90 - Double(near) * Self.sideAngle
        var turn = CATransform3DIdentity
        turn.m34 = -Self.perspective / side
        turn = CATransform3DRotate(turn, angle * .pi / 180, 0, 1, 0)
        return CATransform3DScale(turn, scale, scale, 1)
    }

    /// The same turn for a view drawn from its top left corner.
    func transform(_ distance: CGFloat) -> CATransform3D {
        let toOrigin = CATransform3DMakeTranslation(-side / 2, -side / 2, 0)
        let back = CATransform3DMakeTranslation(side / 2, side / 2, 0)
        return CATransform3DConcat(CATransform3DConcat(toOrigin, pose(distance)), back)
    }

    /// The covers worth drawing around `position`.
    func visible(around position: CGFloat, count: Int) -> Range<Int> {
        guard count > 0 else { return 0..<0 }
        let middle = min(count - 1, max(0, Int(position.rounded())))
        return max(0, middle - reach)..<min(count, middle + reach + 1)
    }

    /// 整块（封面、反光、标题）一起下移，用于给顶部标题让位。
    func shifted(y: CGFloat) -> CoverFlowGeometry {
        guard y != 0 else { return self }
        return CoverFlowGeometry(side: side, center: CGPoint(x: center.x, y: center.y + y), reach: reach)
    }
}

/// The polished floor the row stands on: black in dark mode, white in light.
enum CoverFlowReflection {
    static let stops: [(opacity: Double, location: Double)] = [(0.55, 0), (0.9, 0.55), (1, 1)]

    static func floor(_ scheme: ColorScheme) -> CGFloat { scheme == .dark ? 0 : 1 }

    /// A cover still loading, a step off the floor.
    static func placeholder(floor: CGFloat) -> CGFloat { floor < 0.5 ? 0.14 : 0.88 }
}

struct CoverFlowCaption: View {
    let title: String
    let subtitle: String
    @Environment(\.colorScheme) private var colorScheme

    static func ink(floor: CGFloat) -> (title: Double, subtitle: Double) {
        floor < 0.5 ? (1, 0.65) : (0, 0.4)
    }

    var body: some View {
        let floor = CoverFlowReflection.floor(colorScheme)
        let ink = Self.ink(floor: floor)
        VStack(spacing: 3) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color(white: ink.title))
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(Color(white: ink.subtitle))
        }
        .lineLimit(1)
        .shadow(color: Color(white: floor).opacity(0.8), radius: 4)
    }
}

/// The iPod's row of covers. It draws on the floor color, black in dark mode
/// and white in light mode, whatever the app's content appearance.
struct CoverFlowView: View {
    let items: [CoverFlowItem]
    /// The cover to start from.
    let initialID: String?
    /// Kept free below the row for floating controls.
    var bottomInset: CGFloat = 0
    /// 整排封面往下挪的像素：顶部要留给歌单名和导航按钮。
    var topInset: CGFloat = 0
    var fitsSafariBars = false
    /// 「定位当前歌曲」：id 指向哪一首，整排就滚到那一首；nonce 每次点击自增，
    /// 这样连点同一首也能重新触发（只比 id 的话第二次点击不会变）。
    var focusID: String?
    var focusNonce: Int = 0
    /// The caption and the play control; hidden while one row turns into another.
    var showsControls = true
    /// The centered cover. Told rather than bound, so passing covers redraws only this view.
    var onFocus: (String) -> Void = { _ in }
    /// Called by the play button when the centered card is not already playing.
    var onPlay: ((CoverFlowItem) -> Void)? = nil
    var onOpen: (CoverFlowItem) -> Void = { _ in }

    @State private var selection: String?
    @State private var selectedIndex = 0
    @GestureState private var isTouching = false
    @State private var isVisible = false
    @State private var position: CGFloat = 0
    @State private var motion = CoverFlowMotion()
    @State private var dragOrigin: CGFloat?
    @State private var isPlaced = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    /// Black in dark mode, white in light.
    private var floor: CGFloat { CoverFlowReflection.floor(colorScheme) }

    var body: some View {
        GeometryReader { proxy in
            let available = CGSize(width: proxy.size.width, height: max(1, proxy.size.height - bottomInset - topInset))
            let geometry = CoverFlowGeometry(size: available, fitsSafariBars: fitsSafariBars)
                .shifted(y: topInset)
            ZStack(alignment: .top) {
                CoverFlowStage(position: position, showsControls: showsControls, items: items, geometry: geometry, motion: motion, floor: floor,
                               onPlay: { index in if items.indices.contains(index) { (onPlay ?? onOpen)(items[index]) } },
                               onTap: tap)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                caption
                    .frame(maxWidth: max(0, proxy.size.width - 160))
                    .padding(.top, geometry.center.y + geometry.side / 2 + CoverFlowGeometry.captionGap)
                    .opacity(showsControls ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            .gesture(drag(geometry))
            #if os(macOS)
            .background(CoverFlowScrollWheel(onScroll: { scroll(by: $0 / geometry.dragStep) }, onEnd: { settle(velocity: 0) },
                                              isEnabled: isVisible))
            #endif
        }
        .background(Color(white: floor))
        .clipped()
        .onAppear {
            isVisible = true
            place()
        }
        .onDisappear { isVisible = false }
        .onChange(of: isTouching) { touching in
            // A cancelled touch never reports its end.
            guard !touching, dragOrigin != nil else { return }
            DispatchQueue.main.async {
                guard dragOrigin != nil else { return }
                dragOrigin = nil
                settle(velocity: 0)
            }
        }
        .onChange(of: items) { _ in place() }
        .onChange(of: focusNonce) { _ in
            guard let id = focusID, let index = items.firstIndex(where: { $0.id == id }) else { return }
            move(to: CGFloat(index))
        }
        .accessibilityElement(children: .contain)
        .accessibilityAdjustableAction { direction in
            move(to: motion.target.rounded() + (direction == .increment ? 1 : -1))
        }
        #if os(macOS)
        .focusable()
        .focusEffectDisabled()
        .onMoveCommand { direction in
            switch direction {
            case .left: move(to: motion.target.rounded() - 1)
            case .right: move(to: motion.target.rounded() + 1)
            default: break
            }
        }
        .onKeyPress(.return) {
            if let item = selected { onOpen(item) }
            return .handled
        }
        .onKeyPress(.space) {
            if let item = selected {
                if item.target.isCurrent(source: PlayerService.shared.source, trackID: PlayerService.shared.currentTrack?.id) {
                    PlayerService.shared.togglePlayPause()
                } else {
                    (onPlay ?? onOpen)(item)
                }
                return .handled
            }
            return .ignored
        }
        #endif
    }

    private var selected: CoverFlowItem? { items.indices.contains(selectedIndex) ? items[selectedIndex] : items.first }

    /// Follows the row frame by frame, coasting included, naming each cover as it passes
    /// the center rather than the one the coast will end on.
    private var caption: some View {
        CoverFlowLiveCaption(position: position, items: items)
            .accessibilityElement(children: .combine)
    }

    private var lastIndex: CGFloat { CGFloat(max(0, items.count - 1)) }

    private func place() {
        let start = isPlaced ? selection : initialID
        let index = items.firstIndex { $0.id == start } ?? (isPlaced ? Int(min(lastIndex, max(0, motion.target.rounded()))) : 0)
        isPlaced = true
        guard dragOrigin == nil else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { position = CGFloat(index) }
        motion.rest(at: CGFloat(index))
        publish(CGFloat(index))
    }

    private func tap(_ index: Int) {
        guard items.indices.contains(index) else { return }
        if abs(motion.presented - CGFloat(index)) < 0.5 { onOpen(items[index]) } else { move(to: CGFloat(index)) }
    }

    private func drag(_ geometry: CoverFlowGeometry) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .updating($isTouching) { _, touching, _ in touching = true }
            .onChanged { value in
                let origin = dragOrigin ?? motion.presented
                if dragOrigin == nil { motion.prepareFeedback() }
                dragOrigin = origin
                follow(origin - value.translation.width / geometry.dragStep)
            }
            .onEnded { value in
                dragOrigin = nil
                // SwiftUI predicts a quarter second ahead of the release.
                settle(velocity: -(value.predictedEndTranslation.width - value.translation.width) / geometry.dragStep / 0.25)
            }
    }

    /// Past either end the row follows reluctantly.
    private func follow(_ next: CGFloat) {
        let bounded = min(lastIndex, max(0, next))
        let target = bounded + (next - bounded) * 0.25
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { position = target }
        motion.jump(to: target)
        motion.tick(count: items.count)
        publish(target)
    }

    private func scroll(by delta: CGFloat) { follow(motion.presented - delta) }

    /// Coasts to the cover the release speed reaches.
    private func settle(velocity: CGFloat) {
        let from = motion.presented
        move(to: (from + velocity * 0.22).rounded(), velocity: velocity)
    }

    private func move(to target: CGFloat, velocity: CGFloat = 0) {
        let target = min(lastIndex, max(0, target))
        let from = motion.presented
        motion.target = target
        publish(target)
        if reduceMotion {
            follow(target)
            return
        }
        let distance = target - from
        guard distance != 0 else { position = target; return }
        // Critically damped, so the row never swings past its cover.
        let frequency: Double = abs(distance) > 4 ? 7 : 10
        let initial = max(-frequency, min(frequency, Double(velocity / distance)))
        withAnimation(.interpolatingSpring(mass: 1, stiffness: frequency * frequency, damping: 2 * frequency, initialVelocity: initial)) {
            position = target
        }
    }

    private func publish(_ position: CGFloat) {
        guard !items.isEmpty else { return }
        let index = min(items.count - 1, max(0, Int(position.rounded())))
        let id = items[index].id
        if selectedIndex != index { selectedIndex = index }
        guard selection != id else { return }
        selection = id
        onFocus(id)
    }
}

/// Existing callers use this name for the landscape playlist Cover Flow.
typealias PlaylistCoverFlow = CoverFlowView

/// The caption of whichever cover is centered this frame. Animatable like the row, so a
/// coast that moves the row moves the caption through the same covers at the same time.
private struct CoverFlowLiveCaption: View, Animatable {
    var position: CGFloat
    let items: [CoverFlowItem]

    var animatableData: CGFloat {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        if !items.isEmpty {
            let item = items[min(items.count - 1, max(0, Int(position.rounded())))]
            CoverFlowCaption(title: item.title, subtitle: item.subtitle)
        }
    }
}

/// What the row shows this frame; a new touch takes over from here.
private final class CoverFlowMotion {
    var presented: CGFloat = 0
    var target: CGFloat = 0
    private var ticker = CoverFlowTicker()
    #if os(iOS)
    /// Made on first use; SwiftUI builds and drops many of these.
    private lazy var feedback = UISelectionFeedbackGenerator()
    private var lastTick: CFTimeInterval = 0
    #endif

    func jump(to position: CGFloat) {
        presented = position
        target = position
    }

    /// Nothing is felt when the row is merely laid out.
    func rest(at position: CGFloat) {
        jump(to: position)
        ticker.index = Int(position.rounded())
    }

    /// The row as drawn this frame, under the finger or coasting.
    func show(_ position: CGFloat, count: Int) {
        presented = position
        tick(count: count)
    }

    func tick(count: Int) {
        guard ticker.passes(presented, count: count) else { return }
        #if os(iOS)
        // A fast coast keeps single clicks apart instead of one long buzz.
        let now = CACurrentMediaTime()
        guard now - lastTick > 0.035 else { return }
        lastTick = now
        DispatchQueue.main.async { [self] in
            feedback.selectionChanged()
            feedback.prepare()
        }
        #endif
    }

    @MainActor func prepareFeedback() {
        #if os(iOS)
        feedback.prepare()
        #endif
    }
}

/// Tells when a cover passes the center. A finger resting between two covers does not repeat it.
struct CoverFlowTicker {
    var index = 0

    mutating func passes(_ position: CGFloat, count: Int) -> Bool {
        guard count > 0, abs(position - CGFloat(index)) > 0.55 else { return false }
        let next = min(count - 1, max(0, Int(position.rounded())))
        guard next != index else { return false }
        index = next
        return true
    }
}

private struct CoverFlowStage: View, Animatable {
    var position: CGFloat
    let showsControls: Bool
    let items: [CoverFlowItem]
    let geometry: CoverFlowGeometry
    let motion: CoverFlowMotion
    let floor: CGFloat
    let onPlay: (Int) -> Void
    let onTap: (Int) -> Void

    var animatableData: CGFloat {
        get { position }
        set {
            position = newValue
            motion.show(newValue, count: items.count)
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(entries, id: \.item.id) { entry in
                let distance = CGFloat(entry.index) - position
                CoverFlowCover(item: entry.item, side: geometry.side, floor: floor)
                    .equatable()
                    .overlay(Color(white: floor).opacity(geometry.dimming(distance)).allowsHitTesting(false))
                    // Touches go through the turn as well, so overlapping covers take their own.
                    .contentShape(Rectangle())
                    .onTapGesture { onTap(entry.index) }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: "\(entry.item.title), \(entry.item.subtitle)"))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { onTap(entry.index) }
                    .overlay(alignment: .topTrailing) {
                        if abs(distance) < 0.5 {
                            CoverFlowPlayButton(item: entry.item, side: geometry.side) { onPlay(entry.index) }
                                .opacity(showsControls ? Double(1 - abs(distance) * 2) : 0)
                        }
                    }
                    .projectionEffect(ProjectionTransform(geometry.transform(distance)))
                    .offset(x: geometry.center.x - geometry.side / 2 + geometry.x(distance),
                            y: geometry.center.y - geometry.side / 2)
                    .zIndex(-Double(abs(distance)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var entries: [(index: Int, item: CoverFlowItem)] {
        geometry.visible(around: position, count: items.count).map { ($0, items[$0]) }
    }
}

/// A cover standing on a dark, polished floor. Only its transform changes while
/// the row moves. Loads its artwork once and reuses it for both face and reflection.
private struct CoverFlowCover: View, Equatable {
    let item: CoverFlowItem
    let side: CGFloat
    let floor: CGFloat

    @State private var loadedImage: PlatformImage?
    @State private var loadedURL: URL?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.item == rhs.item && lhs.side == rhs.side && lhs.floor == rhs.floor
    }

    private var displayedImage: PlatformImage? {
        guard let url = item.coverURL else { return nil }
        if loadedURL == url, let loadedImage { return loadedImage }
        return ImageCache.shared.cachedImage(for: url)
    }

    var body: some View {
        let image = displayedImage
        VStack(spacing: 1) {
            face(image: image)
                .overlay(alignment: .topLeading) {
                    if let platform = item.platform {
                        Text(platform.shortBadge)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.55), in: Capsule())
                            .padding(6)
                    }
                }
            Color(white: floor)
                .frame(width: side, height: side * CoverFlowGeometry.reflectionRatio)
                .overlay(alignment: .top) { face(image: image).scaleEffect(x: 1, y: -1) }
                .overlay {
                    LinearGradient(stops: CoverFlowReflection.stops.map {
                                       .init(color: Color(white: floor).opacity($0.opacity), location: $0.location)
                                   },
                                   startPoint: .top, endPoint: .bottom)
                }
                .clipped()
                .allowsHitTesting(false)
        }
        .frame(width: side)
        .background(Color(white: floor))
        .task(id: "\(item.id)|\(item.coverURL?.absoluteString ?? "")") {
            guard let targetURL = item.coverURL else {
                loadedImage = nil
                loadedURL = nil
                return
            }
            if let hit = ImageCache.shared.cachedImage(for: targetURL) {
                loadedImage = hit
                loadedURL = targetURL
                return
            }
            let fetched = await ImageCache.shared.image(for: targetURL) { preview in
                guard !Task.isCancelled else { return }
                loadedImage = preview
                loadedURL = targetURL
            }
            guard !Task.isCancelled, let fetched else { return }
            loadedImage = fetched
            loadedURL = targetURL
        }
    }

    @ViewBuilder
    private func face(image: PlatformImage?) -> some View {
        Group {
            if let image {
                Image(platformImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color(white: CoverFlowReflection.placeholder(floor: floor))
                    Image(systemName: "music.note")
                        .font(.system(size: side * 0.2, weight: .medium))
                        .foregroundStyle(Color(white: Double(1 - floor)).opacity(0.25))
                }
            }
        }
        .frame(width: side, height: side)
        .clipped()
    }
}

#if os(macOS)
/// Scroll wheel and trackpad swipes over the row.
private struct CoverFlowScrollWheel: NSViewRepresentable {
    let onScroll: (CGFloat) -> Void
    let onEnd: () -> Void
    let isEnabled: Bool

    func makeNSView(context: Context) -> Probe { Probe() }

    func updateNSView(_ view: Probe, context: Context) {
        view.onScroll = onScroll
        view.onEnd = onEnd
        view.isEnabled = isEnabled
    }

    final class Probe: NSView {
        var onScroll: (CGFloat) -> Void = { _ in }
        var onEnd: () -> Void = {}
        var isEnabled = false
        private var monitor: Any?
        private var ending: DispatchWorkItem?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, self.isEnabled, !self.isHiddenOrHasHiddenAncestor, event.window === self.window,
                      self.bounds.contains(self.convert(event.locationInWindow, from: nil)) else { return event }
                self.handle(event)
                return nil
            }
        }

        private func handle(_ event: NSEvent) {
            let raw = abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
            let delta = event.hasPreciseScrollingDeltas ? raw : raw * 12
            if delta != 0 { onScroll(delta) }
            ending?.cancel()
            // Trackpad gestures report explicit finger/momentum lifecycle phases:
            // settle once momentum finishes (or immediately if released without momentum)
            // instead of fighting an ongoing momentum coast.
            if event.hasPreciseScrollingDeltas, (event.phase != [] || event.momentumPhase != []) {
                if event.momentumPhase == .ended || event.momentumPhase == .cancelled {
                    onEnd()
                } else if event.phase == .ended || event.phase == .cancelled {
                    let work = DispatchWorkItem { [weak self] in self?.onEnd() }
                    ending = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
                }
                return
            }
            let work = DispatchWorkItem { [weak self] in self?.onEnd() }
            ending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
#endif

#endif
