import Foundation

// The simple family app (docs/spec/simple-app.md): one current family, the composer's destination, the simple view.
// Free of UI so it can be unit tested.

/// The family the app shows (Home, Family, the composer's default): an account and one of its families.
public struct FamilyChoice: Codable, Hashable, Sendable {
    public var account: String
    public var feedId: String

    public init(account: String, feedId: String) {
        self.account = account
        self.feedId = feedId
    }
}

public enum HomeFilter {
    private static let key = "homeFilter"

    /// The family chip chosen on Home while you're still in it; nil is "All".
    public static func resolve(stored: FamilyChoice?, available: [FamilyChoice]) -> FamilyChoice? {
        guard let stored, available.count > 1, available.contains(stored) else { return nil }
        return stored
    }

    /// Remembered per device (§3.1).
    public static func load(_ defaults: UserDefaults = .standard) -> FamilyChoice? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(FamilyChoice.self, from: $0) }
    }

    public static func save(_ choice: FamilyChoice?, _ defaults: UserDefaults = .standard) {
        if let choice, let data = try? JSONEncoder().encode(choice) {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}

/// The home family (§3): the family the person posts to most (`FeedSummary.my_post_count`, the server's count of
/// their live posts); ties go to the one they created, then the oldest (a family's age stands in for when they
/// joined), then the name and the id, so the choice is stable. The same rule as the web and Android.
public enum HomeFamily {
    public struct Candidate: Equatable, Sendable {
        public var choice: FamilyChoice
        public var posts: Int
        public var isOwner: Bool
        /// When the family was made; nil is unknown, counted as newest.
        public var since: Date?
        public var name: String

        public init(choice: FamilyChoice, posts: Int, isOwner: Bool, since: Date?, name: String = "") {
            self.choice = choice
            self.posts = posts
            self.isOwner = isOwner
            self.since = since
            self.name = name
        }

        /// A family of `account` as `GET /v1/feeds` lists it; a server without `my_post_count` counts 0.
        public init(_ feed: FeedSummary, account: String) {
            self.init(choice: FamilyChoice(account: account, feedId: feed.id), posts: feed.myPostCount ?? 0,
                      isOwner: feed.role == .owner, since: feed.createdAt, name: feed.name)
        }
    }

    /// Whether `x` comes before `y`: more posts, then owned, then older, then name, then id.
    static func before(_ x: Candidate, _ y: Candidate) -> Bool {
        if x.posts != y.posts { return x.posts > y.posts }
        if x.isOwner != y.isOwner { return x.isOwner }
        let (dx, dy) = (x.since ?? .distantFuture, y.since ?? .distantFuture)
        if dx != dy { return dx < dy }
        let (nx, ny) = (x.name.lowercased(), y.name.lowercased())
        if nx != ny { return nx < ny }
        if x.choice.feedId != y.choice.feedId { return x.choice.feedId < y.choice.feedId }
        return x.choice.account < y.choice.account
    }

    public static func pick(_ candidates: [Candidate]) -> FamilyChoice? {
        candidates.min(by: before)?.choice
    }

    /// The families in list order: the home family first, the others as they came.
    public static func ordered<T>(_ list: [T], home: FamilyChoice?, choice: (T) -> FamilyChoice) -> [T] {
        guard let home, let i = list.firstIndex(where: { choice($0) == home }) else { return list }
        var out = list
        out.insert(out.remove(at: i), at: 0)
        return out
    }
}

/// Getting started (§8), the same rule as the web: someone with neither a family nor a frame (owner, admin or
/// member) gets only the getting-started choices, with links to sent history and settings; someone on a frame but in
/// no family gets the normal app, with "Start a family" and "Join my family" on Home. Undecided until both lists are
/// known.
public enum StartGate: Equatable, Sendable {
    /// Still waiting for the family or the frame list.
    case loading
    /// Neither a family nor a frame.
    case gettingStarted
    /// The normal app.
    case app

    public static func decide(families: Int, familiesKnown: Bool, frames: Int, framesKnown: Bool) -> StartGate {
        if families > 0 || frames > 0 { return .app }
        guard familiesKnown, framesKnown else { return .loading }
        return .gettingStarted
    }

    /// On a frame but in no family yet: Home shows what reaches the frames, with the getting-started choices.
    public static func homeOffersStart(families: Int, familiesKnown: Bool, frames: Int) -> Bool {
        familiesKnown && families == 0 && frames > 0
    }

    /// The simple view is for people in a family (it shows the family's photos).
    public static func simpleView(_ mode: ViewMode, families: Int) -> Bool { mode == .simple && families > 0 }
}

public enum HomeTimeline {
    /// What Home lists: with a family its posts (`families`); without one, what reaches the person's frames (a
    /// send to several places still once).
    public static func visible(_ posts: [TimelinePost], hasFamily: Bool) -> [TimelinePost] {
        if hasFamily { return families(posts) }
        var seen = Set<String>()
        return posts.filter { p in
            guard let send = p.sendId else { return true }
            return seen.insert(send).inserted
        }
    }

    /// Family posts only (a send to one frame isn't in a family), and a post sent to several families once: the
    /// first of a send's posts stands for it.
    public static func families(_ posts: [TimelinePost]) -> [TimelinePost] {
        var seen = Set<String>()
        return posts.filter { p in
            guard p.kind == .feed else { return false }
            guard let send = p.sendId else { return true }
            return seen.insert(send).inserted
        }
    }
}

/// Normal or simple view (§6), a per-device setting.
public enum ViewMode: String, Sendable, CaseIterable {
    case normal, simple

    private static let key = "viewMode"
    private static let askedKey = "viewModeAsked"

    public static func load(_ defaults: UserDefaults = .standard) -> ViewMode {
        defaults.string(forKey: key).flatMap(ViewMode.init(rawValue:)) ?? .normal
    }

    public static func save(_ mode: ViewMode, _ defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: key)
        defaults.set(true, forKey: askedKey)
    }

    /// The question after joining a family is asked once per device.
    public static func asked(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: askedKey)
    }
}

public enum SimpleDefaults {
    /// What comes along when a frame starts showing a family (§5): the last 50 posts' photos, no dialog.
    public static let addFrameHistory = HistoryChoice.lastN(50)
}

/// One frame of one account, as the composer's Frames section ticks it (frame ids are unique per server).
public struct FrameChoice: Codable, Hashable, Sendable {
    public var account: String
    public var frameId: String

    public init(account: String, frameId: String) {
        self.account = account
        self.frameId = frameId
    }
}

/// The composer's one destination row (§3.2): ticked families (each whole or one of its circles) and ticked frames,
/// in any combination. Frames only is a direct send (from a frame's screen: that frame alone).
public struct ComposeDestination: Equatable, Sendable {
    public var families: [FamilyTarget]
    /// Frames ticked in the Frames section. One that shows a family ticked as *Everyone* gets the post through that
    /// family and is not sent to directly (`directFrames`).
    public var frames: [FrameChoice]

    public init(families: [FamilyTarget] = [], frames: [FrameChoice] = []) {
        self.families = families
        self.frames = frames
    }

    public struct FamilyTarget: Equatable, Hashable, Sendable {
        public var choice: FamilyChoice
        public var circleId: String?

        public init(_ choice: FamilyChoice, circleId: String? = nil) {
            self.choice = choice
            self.circleId = circleId
        }
    }

    /// Nothing ticked: "Done" waits for a family or a frame.
    public var isEmpty: Bool { families.isEmpty && frames.isEmpty }

    /// Tick or untick a family in "Change".
    public func toggling(_ c: FamilyChoice) -> ComposeDestination {
        var d = self
        if families.contains(where: { $0.choice == c }) {
            d.families.removeAll { $0.choice == c }
        } else {
            d.families.append(FamilyTarget(c))
        }
        return d
    }

    /// Tick or untick a frame in "Change".
    public func toggling(frame c: FrameChoice) -> ComposeDestination {
        var d = self
        if frames.contains(c) { d.frames.removeAll { $0 == c } } else { d.frames.append(c) }
        return d
    }

    /// The whole family, or one of its circles, for a ticked family.
    public func with(circle: String?, for c: FamilyChoice) -> ComposeDestination {
        var d = self
        d.families = families.map { $0.choice == c ? FamilyTarget(c, circleId: circle) : $0 }
        return d
    }

    /// The ticked family, with *Everyone* as the audience, through which `frame` gets the post anyway: the first of
    /// them it shows. `shows` holds the ids of the families the frame shows (active subscriptions, on its server).
    public func via(_ frame: FrameChoice, shows: Set<String>) -> FamilyChoice? {
        families.first { $0.circleId == nil && $0.choice.account == frame.account && shows.contains($0.choice.feedId) }?.choice
    }

    /// Shown ticked in "Change": ticked, or reached through a ticked family (then greyed, "via {family}").
    public func isTicked(_ frame: FrameChoice, shows: Set<String>) -> Bool {
        frames.contains(frame) || via(frame, shows: shows) != nil
    }

    /// The frames sent to directly (`frame_ids`): ticked and not reached through a ticked family. `shows` holds the
    /// families each frame shows; a frame missing from it counts as showing none.
    public func directFrames(shows: [FrameChoice: Set<String>]) -> [FrameChoice] {
        frames.filter { via($0, shows: shows[$0] ?? []) == nil }
    }
}

public enum FamilyText {
    /// "3 families · 9 frames" for several families.
    public static func destination(families: Int, frames: Int) -> String {
        Lp("simple.compose.families", count: families) + " · " + Lp("simple.family.frames", count: frames)
    }

    /// "Peeters family · everyone and its 3 frames", or "Peeters family · The cousins".
    public static func destination(family: String, frames: Int, circle: String? = nil) -> String {
        if let circle { return L("simple.compose.toCircle", ["family": family, "circle": circle]) }
        return frames == 0
            ? L("simple.compose.toFamilyNoFrames", ["family": family])
            : Lp("simple.compose.toFamily", count: frames, ["family": family])
    }

    /// A send to frames only: "Only to Oma's frame", or "Only to 2 frames".
    public static func framesOnly(_ names: [String]) -> String {
        if names.count == 1 { return L("simple.compose.frameOnly", ["frame": names[0]]) }
        return Lp("simple.compose.framesOnly", count: names.count)
    }

    /// The hint under a frames-only row: not shared in a family.
    public static func framesOnlyHint(count: Int) -> String {
        count == 1 ? L("simple.compose.frameOnlyHint") : L("simple.compose.framesOnlyHint")
    }

    /// The families' text followed by the frames sent to besides them: "… and Oma's frame", "… and 2 other frames".
    public static func withFrames(_ families: String, frames: [String]) -> String {
        guard let first = frames.first else { return families }
        let extra = frames.count == 1 ? L("simple.compose.andFrame", ["frame": first]) : Lp("simple.compose.andFrames", count: frames.count)
        return families + " " + extra
    }

    /// "Posts · people · frames" counts of the profile header.
    public static func counts(posts: Int?, people: Int, frames: Int) -> String {
        [posts.map { Lp("simple.family.posts", count: $0) }, Lp("simple.family.people", count: people),
         Lp("simple.family.frames", count: frames)].compactMap { $0 }.joined(separator: " · ")
    }

    /// "Oma, Lotte, Jan and 3 others": the member names line, the caller last as "you".
    public static func memberNames(_ names: [String], max: Int = 4) -> String {
        guard names.count > max else { return ListText.join(names) }
        return L("simple.family.namesMore", ["names": names.prefix(max).joined(separator: ", "), "n": names.count - max])
    }

    /// "Shows Trappers", "Shows Trappers and 4 other families", or "Doesn't show a family yet".
    public static func shows(_ families: [String]) -> String {
        guard let first = families.first else { return L("simple.frame.showsNone") }
        if families.count == 1 { return L("simple.frame.shows", ["family": first]) }
        return Lp("simple.frame.showsMore", count: families.count - 1, ["family": first])
    }

    /// "<surname> family" from a display name with a surname ("Jan Peeters" → "Peeters family"); nil without one.
    public static func suggestedName(for displayName: String?) -> String? {
        let parts = (displayName ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
        guard parts.count >= 2, let surname = parts.last, surname.count > 1 else { return nil }
        return L("simple.start.familyName", ["surname": surname])
    }
}

public enum FamilyPhotos {
    /// The family's posts for the Photos grid, newest first; "Only mine" keeps the caller's own posts.
    public static func filter<T>(_ posts: [T], onlyMine: Bool, me: String?, poster: (T) -> String) -> [T] {
        guard onlyMine else { return posts }
        guard let me else { return [] }
        return posts.filter { poster($0) == me }
    }
}

/// "Add a frame" to a family (§5, §7): the outcome of one subscription request.
public enum AddFrameOutcome: Equatable, Sendable {
    /// Shown at once.
    case showing
    /// Waiting for an admin of the family (a frame managed by someone who isn't an admin there, on older rules).
    case waiting
    case failed

    public init(_ status: SubscriptionStatus) {
        switch status {
        case .active, .paused: self = .showing
        case .pending: self = .waiting
        case .rejected, .removed: self = .failed
        }
    }

    public func message(frame: String, family: String) -> String {
        switch self {
        case .showing: L("simple.addFrame.showing", ["frame": frame, "family": family])
        case .waiting: L("simple.addFrame.waiting", ["frame": frame, "family": family])
        case .failed: L("simple.addFrame.failed", ["frame": frame, "family": family])
        }
    }
}

public enum SimpleViewLogic {
    /// The post after (+1) or before (-1) `index`, kept inside the list.
    public static func step(_ index: Int, by delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(0, index + delta), count - 1)
    }
}

/// Home's activity bell (§3.1), the same list as the web and Android apps: frames asking for new photos, what waits
/// for an admin of a family (people who want to join, frames that wait for approval), then posts with new comments
/// or a mention of you.
public enum ActivityList {
    /// A family as the list sees it: its role and the counts its detail carries (admins only; 0 for others).
    public struct Family: Equatable, Sendable {
        public var choice: FamilyChoice
        public var name: String
        public var role: FeedRole
        public var joinRequests: Int
        public var frameRequests: Int

        public init(choice: FamilyChoice, name: String, role: FeedRole, joinRequests: Int = 0, frameRequests: Int = 0) {
            self.choice = choice
            self.name = name
            self.role = role
            self.joinRequests = joinRequests
            self.frameRequests = frameRequests
        }

        public init(_ feed: Feed, account: String) {
            self.init(choice: FamilyChoice(account: account, feedId: feed.id), name: feed.name, role: feed.role,
                      joinRequests: feed.value2.pendingJoinRequestCount ?? 0, frameRequests: feed.value2.pendingSubscriptionCount ?? 0)
        }

        /// Only admins see and decide requests; their family details are worth loading.
        public static func isAdmin(_ role: FeedRole) -> Bool { FeedAbilities(role: role).isAdmin }
    }

    /// Something that waits for you in a family; it opens the family's People or Frames, where you approve or decline.
    public enum Pending: Hashable, Sendable, Identifiable {
        case joinRequests(FamilyChoice, family: String, count: Int)
        case frameRequests(FamilyChoice, family: String, count: Int)

        public var id: String {
            switch self {
            case .joinRequests(let c, _, _): "j|" + c.account + "|" + c.feedId
            case .frameRequests(let c, _, _): "s|" + c.account + "|" + c.feedId
            }
        }

        public var choice: FamilyChoice {
            switch self {
            case .joinRequests(let c, _, _), .frameRequests(let c, _, _): c
            }
        }

        public var family: String {
            switch self {
            case .joinRequests(_, let f, _), .frameRequests(_, let f, _): f
            }
        }

        /// "2 people want to join", "1 frame waits for your approval".
        public var text: String {
            switch self {
            case .joinRequests(_, _, let n): Lp("simple.activity.joinRequests", count: n)
            case .frameRequests(_, _, let n): Lp("simple.activity.frameRequests", count: n)
            }
        }
    }

    /// Per family in list order: join requests, then frames waiting; admins only, nothing for a count of 0.
    public static func pending(_ families: [Family]) -> [Pending] {
        families.filter { Family.isAdmin($0.role) }.flatMap { f -> [Pending] in
            (f.joinRequests > 0 ? [.joinRequests(f.choice, family: f.name, count: f.joinRequests)] : [])
                + (f.frameRequests > 0 ? [.frameRequests(f.choice, family: f.name, count: f.frameRequests)] : [])
        }
    }

    /// Posts with new comments or a mention of you, family posts only and a send to several families once; within
    /// `feedIds` when Home is filtered to a family.
    public static func posts(_ posts: [TimelinePost], in feedIds: Set<String>? = nil) -> [TimelinePost] {
        HomeTimeline.families(posts).filter { p in
            guard (p.thread.unreadCount ?? 0) > 0 || (p.thread.unreadMentions ?? 0) > 0 else { return false }
            guard let feedIds else { return true }
            return p.feedId.map(feedIds.contains) ?? false
        }
    }

    /// "You were mentioned on Ben's post", "2 new comments on Ben's post" or "… on your post".
    public static func text(_ p: TimelinePost, me: String?) -> String {
        let mine = me != nil && p.poster.userId == me
        let name = PersonName.display(p.poster)
        if (p.thread.unreadMentions ?? 0) > 0 {
            return mine ? L("simple.activity.mentionedMine") : L("simple.activity.mentioned", ["name": name])
        }
        let n = max(1, p.thread.unreadCount ?? 0)
        return mine ? Lp("simple.activity.newCommentsMine", count: n) : Lp("simple.activity.newComments", count: n, ["name": name])
    }

    /// Open photo requests, one per frame, newest first; within `feedIds` when Home is filtered (a request without
    /// families is the person's own frame and always shows).
    public static func requests(_ list: [PhotoRequest], in feedIds: Set<String>? = nil) -> [PhotoRequest] {
        var seen = Set<String>()
        return list.filter { $0.state == .open }.sorted { $0.createdAt > $1.createdAt }.filter { r in
            if let feedIds, let on = r.feedIds, !on.isEmpty, feedIds.isDisjoint(with: on) { return false }
            return seen.insert(r.frameId).inserted
        }
    }

    /// The number on the bell: unread comment threads (the server's badge) and open photo requests.
    public static func badge(threads: Int, requests: Int) -> Int { max(0, threads) + max(0, requests) }

    /// What the bell says to VoiceOver: "Activity" or "Activity, 3 new".
    public static func label(badge: Int) -> String {
        badge > 0 ? Lp("simple.activity.labelNew", count: badge) : L("simple.activity.title")
    }
}

/// What a frame's card shows (§3.3, API README §5.5 "Frame cards"), from `FrameSummary.now_showing` and
/// `reactions_today`. Both are absent for people who can't see the frame's library, on older servers and on frames
/// known only from a family (`Subscription.frame`): the card keeps its drawing and has no hearts line.
public enum FrameCards {
    /// The card's photo: the thumbnail, or with `large` (the frame screen) the display rendition, each falling back
    /// to the other; nil keeps the drawing.
    public static func photo(_ n: FrameNowShowing?, large: Bool = false) -> String? {
        guard let n else { return nil }
        return large ? n.displayUrl ?? n.thumbUrl : n.thumbUrl ?? n.displayUrl
    }

    /// "Online · showing now": the frame is online and reported this slide on screen (`source: screen`).
    public static func showingNow(online: Bool, _ n: FrameNowShowing?) -> Bool {
        online && n?.source == "screen"
    }

    /// The status chip: "Online · showing now", "Online", or "Offline since 3 hours ago" (over the last placed photo).
    public static func status(online: Bool, lastSeen: Date?, _ n: FrameNowShowing?) -> String {
        if showingNow(online: online, n) { return L("simple.frame.onlineNow") }
        if online { return L("frame.online") }
        guard let lastSeen else { return L("frame.offline") }
        return L("simple.frame.offlineSince", ["when": Format.relative(lastSeen, locale: L10n.locale)])
    }

    /// How many photos the frame gave a heart today; nil hides the line.
    public static func lovedToday(_ r: FrameReactionsToday?) -> Int? {
        guard let r, r.count > 0, r.itemCount > 0 else { return nil }
        return r.itemCount
    }

    /// "Oma's frame loved 3 photos today"; nil when it loved nothing today (or that isn't known).
    public static func lovedTodayText(frame: String, _ r: FrameReactionsToday?) -> String? {
        lovedToday(r).map { Lp("simple.frame.lovedToday", count: $0, ["frame": frame]) }
    }
}
