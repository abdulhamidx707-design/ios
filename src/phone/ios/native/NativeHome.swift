// The native Home: the C app's Home rows (src/phone/s_home.c, through nh_bridge.h) drawn by SwiftUI.
// The C app's loop calls in here on the main thread (src/phone/ios/native_ios.c): nh_ui_state to show or hide it,
// nh_ui_tick once a pass to read the rows again when they changed. Taps call back into the C app (nh_open, nh_go...),
// whose own pages then take over the screen.
import SwiftUI
import UIKit

// MARK: - the C app's entry points

@_cdecl("nh_ui_state")
public func nh_ui_state(_ state: Int32) -> Int32 {
    MainActor.assumeIsolated { NativeHome.shared.setState(Int(state)) ? 1 : 0 }
}

@_cdecl("nh_ui_tick")
public func nh_ui_tick() {
    MainActor.assumeIsolated { NativeHome.shared.store.poll() }
}

// MARK: - the host

@MainActor
final class NativeHome {
    static let shared = NativeHome()
    let store = HomeStore()
    private var host: UIHostingController<HomeRoot>?

    /// 0 hidden, 1 shown and taking touches, 2 fading out over the C app's page
    func setState(_ state: Int) -> Bool {
        switch state {
        case 1:
            guard let h = attachedHost() else { return false }
            store.poll(force: true)
            h.view.isHidden = false
            h.view.isUserInteractionEnabled = true
            h.view.superview?.bringSubviewToFront(h.view)
            UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) { h.view.alpha = 1 }
            return true
        case 2:
            guard let h = host else { return true }
            h.view.isUserInteractionEnabled = false
            UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState], animations: { h.view.alpha = 0 }) { _ in
                if h.view.alpha < 0.01 { h.view.isHidden = true }
            }
            return true
        default:
            host?.view.alpha = 0
            host?.view.isHidden = true
            return true
        }
    }

    /// the hosting controller, a child of the app's own (SDL's) view controller; made once and kept, so the page keeps
    /// its scroll and its pictures while a C page is up
    private func attachedHost() -> UIHostingController<HomeRoot>? {
        guard let vc = ios_vc(), let root = vc.view else { return nil }
        let h: UIHostingController<HomeRoot>
        if let existing = host { h = existing } else {
            h = UIHostingController(rootView: HomeRoot(store: store))
            h.view.backgroundColor = UIColor(Palette.page)
            h.view.alpha = 0
            host = h
        }
        if h.parent !== vc { // (SDL can make its controller again: moved to the one in charge now)
            if h.parent != nil { h.willMove(toParent: nil); h.view.removeFromSuperview(); h.removeFromParent() }
            vc.addChild(h)
            h.view.frame = root.bounds
            h.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            root.addSubview(h.view)
            h.didMove(toParent: vc)
        }
        return h
    }
}

// MARK: - the rows, copied out of the C app

struct HomeItem: Identifiable, Equatable {
    let id: String          // unique in its row
    let index: Int          // its place in the C app's row when copied
    let itemId: String
    let type: String
    let name: String
    let poster: URL?
    let background: URL?
    let meta: String
    let episode: String
    let progress: Float
    let shape: Int
    let isNew: Bool
}

struct HomeRow: Identifiable, Equatable {
    let id: String
    let slot: Int
    let title: String
    let type: String
    let wide: Bool
    let items: [HomeItem]
    var landscape: Bool { wide || items.first?.shape == 1 }
}

struct Spot: Identifiable, Equatable {
    let id: String
    let index: Int
    let itemId: String
    let type: String
    let name: String
    let background: URL?
    let logo: URL?
    let genres: String
    let story: String
}

func cString(_ p: UnsafePointer<CChar>?) -> String { p.map { String(cString: $0) } ?? "" }

func cURL(_ s: String) -> URL? {
    if s.isEmpty { return nil }
    if let u = URL(string: s) { return u }
    return s.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:))
}

/// the app's own words, translated as its C pages have them
func tr(_ en: String) -> String { cString(nh_tr(en)) }

@MainActor
final class HomeStore: ObservableObject {
    @Published private(set) var rows: [HomeRow] = []
    @Published private(set) var spots: [Spot] = []
    @Published private(set) var waiting = 0
    @Published private(set) var rtl = false
    @Published var scrollTopTick = 0

    private var signature: UInt32 = 0
    private var polledAt: CFTimeInterval = 0
    private var never = true

    /// a few times a second: the C app's rows hashed, read again only when they changed
    func poll(force: Bool = false) {
        let now = CACurrentMediaTime()
        if !force && now - polledAt < 0.25 { return }
        polledAt = now
        let sig = nh_prepare()
        if !never && sig == signature { return }
        never = false
        signature = sig
        read()
    }

    private func read() {
        var out: [HomeRow] = []
        let n = Int(nh_rows())
        out.reserveCapacity(n)
        for r in 0..<n {
            let ri = Int32(r)
            let count = Int(nh_row_count(ri))
            var items: [HomeItem] = []
            items.reserveCapacity(count)
            for i in 0..<count {
                let ii = Int32(i)
                func s(_ f: Int) -> String { cString(nh_item_str(ri, ii, Int32(f))) }
                let itemId = s(Int(NH_ID))
                items.append(HomeItem(
                    id: "\(i):\(itemId)", index: i, itemId: itemId, type: s(Int(NH_TYPE)), name: s(Int(NH_NAME)),
                    poster: cURL(s(Int(NH_POSTER))), background: cURL(s(Int(NH_BACKGROUND))),
                    meta: s(Int(NH_META)), episode: s(Int(NH_EPNAME)),
                    progress: nh_item_progress(ri, ii), shape: Int(nh_item_shape(ri, ii)), isNew: nh_item_new(ri, ii) != 0))
            }
            let slot = Int(nh_row_slot(ri))
            let title = cString(nh_row_title(ri))
            out.append(HomeRow(id: "\(slot):\(title)", slot: slot, title: title, type: cString(nh_row_type(ri)),
                               wide: nh_row_wide(ri) != 0, items: items))
        }
        var sp: [Spot] = []
        for i in 0..<Int(nh_feats()) {
            let ii = Int32(i)
            func s(_ f: Int) -> String { cString(nh_feat_str(ii, Int32(f))) }
            let itemId = s(Int(NH_ID))
            sp.append(Spot(id: "\(i):\(itemId)", index: i, itemId: itemId, type: s(Int(NH_TYPE)), name: s(Int(NH_NAME)),
                           background: cURL(s(Int(NH_BACKGROUND))), logo: cURL(s(Int(NH_LOGO))),
                           genres: s(Int(NH_META)), story: s(Int(NH_DESC))))
        }
        // (published only what changed: SwiftUI redraws no more than that)
        if out != rows { rows = out }
        if sp != spots { spots = sp }
        let w = Int(nh_waiting()); if w != waiting { waiting = w }
        let isRtl = nh_rtl() != 0; if isRtl != rtl { rtl = isRtl }
    }

    func reload() async {
        nh_reload()
        try? await Task.sleep(nanoseconds: 700_000_000)
        poll(force: true)
    }
}

// MARK: - what a tap does (the C app's)

@MainActor
enum HomeActions {
    private static let tap = UIImpactFeedbackGenerator(style: .light)

    static func open(_ row: HomeRow, _ item: HomeItem) {
        tap.impactOccurred()
        nh_open(Int32(row.slot), Int32(item.index), item.itemId)
    }
    static func inLibrary(_ item: HomeItem) -> Bool { nh_lib_has(item.itemId) != 0 }
    static func toggleLibrary(_ row: HomeRow, _ item: HomeItem) {
        nh_lib_toggle(Int32(row.slot), Int32(item.index), item.itemId)
        NativeHome.shared.store.poll(force: true)
    }
    static func openSpot(_ s: Spot) { tap.impactOccurred(); nh_feat_open(Int32(s.index), s.itemId) }
    static func playSpot(_ s: Spot) { tap.impactOccurred(); nh_feat_play(Int32(s.index), s.itemId) }
    static func spotInLibrary(_ s: Spot) -> Bool { nh_lib_has(s.itemId) != 0 }
    static func toggleSpotLibrary(_ s: Spot) {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        nh_feat_lib(Int32(s.index), s.itemId)
        NativeHome.shared.store.poll(force: true)
    }
    static func go(_ where_: Int) { tap.impactOccurred(); nh_go(Int32(where_)) }
}
