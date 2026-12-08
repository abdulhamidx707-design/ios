// The native Home's page: the spotlight across the top, the Series / Movies chips, then each row of the C app's Home in
// the person's order (Continue Watching, For you, Upcoming, the addons' catalogs), and a floating bar at the bottom.
// Only iOS 15 SwiftUI: lazy stacks so only what is on screen is made, pictures decoded off the main thread
// (ImagePipeline), rows that redraw only when their own titles change (Equatable).
import SwiftUI
import UIKit

enum Palette {
    static let page = Color(red: 0x0C / 255, green: 0x0B / 255, blue: 0x11 / 255)
    static let surface = Color(red: 0x1F / 255, green: 0x1C / 255, blue: 0x28 / 255)
    static let surface2 = Color(red: 0x2A / 255, green: 0x26 / 255, blue: 0x36 / 255)
    static let text = Color(red: 0xE9 / 255, green: 0xE9 / 255, blue: 0xEE / 255)
    static let text2 = Color.white.opacity(168 / 255)
    static let text3 = Color.white.opacity(118 / 255)
}

@MainActor
enum Metrics {
    static let pad: CGFloat = 16
    static let posterW: CGFloat = 116
    static var posterH: CGFloat { posterW * 1.5 }
    static let wideW: CGFloat = 228
    static var wideH: CGFloat { wideW * 9 / 16 }
    static let barRoom: CGFloat = 96
    static var scale: CGFloat { UIScreen.main.scale }
    static func px(_ pt: CGFloat) -> Int { Int((pt * scale).rounded(.up)) }
}

// MARK: - the page

@MainActor
struct HomeRoot: View {
    @ObservedObject var store: HomeStore
    @State private var filter = 0 // 0 everything, 1 series, 2 films

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Palette.page.ignoresSafeArea()
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 22) {
                            Spotlight(spots: store.spots, width: geo.size.width,
                                      height: spotHeight(geo), topInset: geo.safeAreaInsets.top)
                                .id("top")
                            FilterChips(filter: $filter)
                            ForEach(shownRows) { row in
                                RowView(row: row).equatable()
                            }
                            if store.waiting > 0 { SkeletonRows() }
                            Color.clear.frame(height: Metrics.barRoom + geo.safeAreaInsets.bottom)
                        }
                    }
                    .ignoresSafeArea(edges: .top)
                    .refreshable { await store.reload() }
                    .onChange(of: store.scrollTopTick) { _ in
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) { proxy.scrollTo("top", anchor: .top) }
                    }
                }
                TabBar(store: store)
                    .padding(.bottom, max(geo.safeAreaInsets.bottom, 12) - 4)
            }
            .ignoresSafeArea(edges: .bottom)
        }
        .environment(\.layoutDirection, store.rtl ? .rightToLeft : .leftToRight)
        .preferredColorScheme(.dark)
        .animation(.easeOut(duration: 0.25), value: filter)
    }

    private func spotHeight(_ geo: GeometryProxy) -> CGFloat {
        let w = geo.size.width, h = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
        return w > h ? h * 0.74 : min(w * 1.02 + geo.safeAreaInsets.top, h * 0.68) // (sideways: as the C page, under three quarters of the screen)
    }

    /// Series or Movies chosen: catalogs of that kind only, and the mixed rows' titles of that kind
    private var shownRows: [HomeRow] {
        guard filter != 0 else { return store.rows }
        let want = filter == 1 ? "series" : "movie"
        return store.rows.compactMap { row in
            if !row.type.isEmpty && row.slot >= 0 { return row.type == want ? row : nil }
            if row.slot == -4 && filter == 2 { return nil } // (Upcoming: episodes only)
            let items = row.items.filter { $0.type == want }
            return items.isEmpty ? nil : HomeRow(id: row.id, slot: row.slot, title: row.title, type: row.type, wide: row.wide, items: items)
        }
    }
}

// MARK: - the spotlight

@MainActor
struct Spotlight: View {
    let spots: [Spot]
    let width: CGFloat
    let height: CGFloat
    let topInset: CGFloat
    @State private var page = 0
    @State private var changedAt = Date()
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack(alignment: .bottom) {
            if spots.isEmpty {
                Palette.surface.overlay(LinearGradient(colors: [.clear, Palette.page], startPoint: .center, endPoint: .bottom))
            } else {
                TabView(selection: $page) {
                    ForEach(spots) { s in
                        SpotPage(spot: s, width: width, height: height, topInset: topInset).tag(s.index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                Dots(count: spots.count, current: page).padding(.bottom, 12)
            }
        }
        .frame(width: width, height: height)
        .clipped()
        .onChange(of: page) { _ in changedAt = Date() }
        .onChange(of: spots.count) { n in if page >= n { page = 0 } }
        .onReceive(clock) { now in // (alone for 5 s: the next one, as the C page)
            guard spots.count > 1, now.timeIntervalSince(changedAt) >= 5 else { return }
            withAnimation(.easeInOut(duration: 0.6)) { page = (page + 1) % spots.count }
        }
    }
}

@MainActor
struct SpotPage: View {
    let spot: Spot
    let width: CGFloat
    let height: CGFloat
    let topInset: CGFloat

    var body: some View {
        let inLib = HomeActions.spotInLibrary(spot)
        ZStack(alignment: .bottom) {
            RemoteImage(url: spot.background, maxPixel: Metrics.px(max(width, height)))
                .frame(width: width, height: height)
                .clipped()
            LinearGradient(stops: [.init(color: .black.opacity(0.45), location: 0), .init(color: .clear, location: 0.22),
                                   .init(color: .clear, location: 0.35), .init(color: Palette.page.opacity(0.85), location: 0.72),
                                   .init(color: Palette.page, location: 1)],
                           startPoint: .top, endPoint: .bottom)
            VStack(spacing: 10) {
                if let logo = spot.logo {
                    RemoteImage(url: logo, maxPixel: Metrics.px(width * 0.64), fill: false)
                        .frame(width: width * 0.64, height: 76)
                } else {
                    Text(spot.name).font(.system(size: 30, weight: .heavy)).foregroundColor(Palette.text)
                        .multilineTextAlignment(.center).lineLimit(2)
                }
                if !spot.genres.isEmpty {
                    Text(spot.genres).font(.system(size: 13, weight: .semibold)).foregroundColor(.white.opacity(0.8)).lineLimit(1)
                }
                if !spot.story.isEmpty {
                    Text(spot.story).font(.system(size: 14)).foregroundColor(.white.opacity(0.78))
                        .multilineTextAlignment(.center).lineLimit(3).padding(.horizontal, 6)
                }
                HStack(spacing: 10) {
                    Button { HomeActions.playSpot(spot) } label: {
                        Label(tr("Play"), systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PillStyle(filled: true))
                    Button { HomeActions.toggleSpotLibrary(spot) } label: {
                        Label(tr("My List"), systemImage: inLib ? "checkmark" : "plus").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PillStyle(filled: false))
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, Metrics.pad + 4)
            .padding(.bottom, 38)
        }
        .frame(width: width, height: height)
        .contentShape(Rectangle())
        .onTapGesture { HomeActions.openSpot(spot) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(spot.name)
    }
}

@MainActor
struct Dots: View {
    let count: Int
    let current: Int
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule().fill(Color.white.opacity(i == current ? 0.95 : 0.32))
                    .frame(width: i == current ? 20 : 7, height: 7)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: current)
    }
}

// MARK: - chips

@MainActor
struct FilterChips: View {
    @Binding var filter: Int
    var body: some View {
        HStack(spacing: 8) {
            chip(tr("All"), 0)
            chip(tr("Series"), 1)
            chip(tr("Movies"), 2)
        }
        .padding(.horizontal, Metrics.pad)
    }
    private func chip(_ label: String, _ value: Int) -> some View {
        let on = filter == value
        return Button { UISelectionFeedbackGenerator().selectionChanged(); filter = value } label: {
            Text(label).font(.system(size: 14, weight: .semibold))
                .foregroundColor(on ? .black : Palette.text)
                .padding(.horizontal, 14).frame(height: 32)
                .background(Capsule().fill(on ? Color.white : Palette.surface2))
        }
        .buttonStyle(PressStyle())
    }
}

// MARK: - a row

@MainActor
struct RowView: View, Equatable {
    let row: HomeRow
    nonisolated static func == (a: RowView, b: RowView) -> Bool { a.row == b.row }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(row.title).font(.system(size: 19, weight: .bold)).foregroundColor(Palette.text)
                .lineLimit(1).padding(.horizontal, Metrics.pad)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(row.items) { item in
                        Button { HomeActions.open(row, item) } label: {
                            if row.wide { WideCard(item: item) }
                            else if row.landscape { LandscapeCard(item: item) }
                            else { PosterCard(item: item) }
                        }
                        .buttonStyle(PressStyle())
                        .contextMenu { CardMenu(row: row, item: item) }
                    }
                }
                .padding(.horizontal, Metrics.pad)
            }
        }
    }
}

@MainActor
struct CardMenu: View {
    let row: HomeRow
    let item: HomeItem
    var body: some View {
        Button { HomeActions.open(row, item) } label: { Label(tr("Open"), systemImage: "arrow.up.right") }
        if HomeActions.inLibrary(item) {
            Button(role: .destructive) { HomeActions.toggleLibrary(row, item) } label: { Label(tr("Remove from Library"), systemImage: "minus.circle") }
        } else {
            Button { HomeActions.toggleLibrary(row, item) } label: { Label(tr("Add to Library"), systemImage: "plus.circle") }
        }
    }
}

@MainActor
struct PosterCard: View {
    let item: HomeItem
    var body: some View {
        RemoteImage(url: item.poster, maxPixel: Metrics.px(Metrics.posterH))
            .frame(width: Metrics.posterW, height: Metrics.posterH)
            .background(Palette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .bottomLeading) { if item.poster == nil { name.padding(8) } }
            .accessibilityLabel(item.name)
    }
    private var name: some View {
        Text(item.name).font(.system(size: 13, weight: .semibold)).foregroundColor(Palette.text2).lineLimit(3)
    }
}

@MainActor
struct LandscapeCard: View {
    let item: HomeItem
    var body: some View {
        RemoteImage(url: item.poster ?? item.background, maxPixel: Metrics.px(Metrics.wideW))
            .frame(width: Metrics.wideW, height: Metrics.wideH)
            .background(Palette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityLabel(item.name)
    }
}

/// Continue Watching and Upcoming: the film's picture, its name and episode, how far it was watched
@MainActor
struct WideCard: View {
    let item: HomeItem
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteImage(url: item.background ?? item.poster, maxPixel: Metrics.px(Metrics.wideW))
                .frame(width: Metrics.wideW, height: Metrics.wideH)
            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.system(size: 14, weight: .bold)).foregroundColor(.white).lineLimit(1)
                let sub = item.episode.isEmpty ? item.meta : item.episode
                if !sub.isEmpty { Text(sub).font(.system(size: 12, weight: .medium)).foregroundColor(.white.opacity(0.75)).lineLimit(1) }
                if item.progress > 0.01 {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.25))
                            Capsule().fill(Color.white).frame(width: g.size.width * CGFloat(min(max(item.progress, 0), 1)))
                        }
                    }
                    .frame(height: 3).padding(.top, 5)
                }
            }
            .padding(10)
            if item.isNew {
                Text(tr("New")).font(.system(size: 11, weight: .heavy)).foregroundColor(.black)
                    .padding(.horizontal, 7).padding(.vertical, 3).background(Capsule().fill(Color.white))
                    .padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
        }
        .frame(width: Metrics.wideW, height: Metrics.wideH)
        .background(Palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

@MainActor
struct SkeletonRows: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ForEach(0..<2, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 10) {
                    RoundedRectangle(cornerRadius: 6).fill(Palette.surface).frame(width: 150, height: 18)
                    HStack(spacing: 10) {
                        ForEach(0..<4, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surface)
                                .frame(width: Metrics.posterW, height: Metrics.posterH)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, Metrics.pad)
        .redacted(reason: .placeholder)
    }
}

// MARK: - the bar

@MainActor
struct TabBar: View {
    @ObservedObject var store: HomeStore
    var body: some View {
        HStack(spacing: 4) {
            item("house.fill", tr("Home"), on: true) { store.scrollTopTick += 1 }
            item("books.vertical.fill", tr("Library")) { HomeActions.go(Int(NH_GO_LIBRARY)) }
            item("arrow.down.circle.fill", tr("Downloads")) { HomeActions.go(Int(NH_GO_DOWNLOADS)) }
            item("magnifyingglass", tr("Search")) { HomeActions.go(Int(NH_GO_SEARCH)) }
            item("gearshape.fill", tr("Settings")) { HomeActions.go(Int(NH_GO_SETTINGS)) }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(Capsule().fill(.ultraThinMaterial))
        .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
        .padding(.horizontal, Metrics.pad)
    }
    private func item(_ icon: String, _ label: String, on: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                Text(label).font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundColor(on ? .white : Palette.text2)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Capsule().fill(Color.white.opacity(on ? 0.14 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }
}

// MARK: - button styles

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

struct PillStyle: ButtonStyle {
    let filled: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .bold))
            .foregroundColor(filled ? .black : .white)
            .frame(height: 46)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(filled ? AnyShapeStyle(Color.white) : AnyShapeStyle(.ultraThinMaterial))
            )
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
