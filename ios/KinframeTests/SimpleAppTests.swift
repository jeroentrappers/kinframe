@testable import KinframeKit
import XCTest

/// The simple family app's logic (docs/spec/simple-app.md): the current family, the view mode, wording.
final class SimpleAppTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "SimpleAppTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        L10n.setLanguage(.en)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    // MARK: Home family and filter (§3)

    private func c(_ id: String, _ account: String = "a") -> FamilyChoice { FamilyChoice(account: account, feedId: id) }

    func testTheHomeFamilyIsTheOneYouPostToMost() {
        let new = Date()
        XCTAssertEqual(HomeFamily.pick([
            .init(choice: c("trappers"), posts: 3, isOwner: true, since: .distantPast),
            .init(choice: c("opa"), posts: 9, isOwner: false, since: new),
        ]), c("opa"), "posting most beats having made it")
        XCTAssertEqual(HomeFamily.pick([.init(choice: c("only"), posts: 0, isOwner: false, since: nil)]), c("only"))
    }

    func testTiesGoToTheFamilyYouMadeThenTheOldestThenNameAndId() {
        let old = Date(timeIntervalSince1970: 0), new = Date()
        XCTAssertEqual(HomeFamily.pick([
            .init(choice: c("sister"), posts: 0, isOwner: false, since: old),
            .init(choice: c("mine"), posts: 0, isOwner: true, since: new),
        ]), c("mine"))
        XCTAssertEqual(HomeFamily.pick([
            .init(choice: c("new"), posts: 1, isOwner: false, since: new),
            .init(choice: c("old"), posts: 1, isOwner: false, since: old),
        ]), c("old"))
        XCTAssertEqual(HomeFamily.pick([
            .init(choice: c("unknown"), posts: 1, isOwner: false, since: nil),
            .init(choice: c("known"), posts: 1, isOwner: false, since: new),
        ]), c("known"), "an unknown age counts as newest")
        let names = [HomeFamily.Candidate(choice: c("b"), posts: 2, isOwner: false, since: old, name: "peeters"),
                     HomeFamily.Candidate(choice: c("a"), posts: 2, isOwner: false, since: old, name: "Janssens")]
        XCTAssertEqual(HomeFamily.pick(names), c("a"), "then the name, ignoring case")
        XCTAssertEqual(HomeFamily.pick(names.reversed()), c("a"), "the order of the list doesn't matter")
        let same = [HomeFamily.Candidate(choice: c("z"), posts: 2, isOwner: false, since: old, name: "Peeters"),
                    HomeFamily.Candidate(choice: c("y"), posts: 2, isOwner: false, since: old, name: "Peeters")]
        XCTAssertEqual(HomeFamily.pick(same), c("y"), "then the id")
        XCTAssertEqual(HomeFamily.pick(same.reversed()), c("y"))
        XCTAssertNil(HomeFamily.pick([]))
    }

    func testTheHomeFamilyUsesTheServersPostCount() throws {
        let json = #"[{"id":"fd1","name":"Trappers","role":"owner","member_count":5,"subscription_count":2,"my_post_count":3,"created_at":"2026-01-01T00:00:00Z"},{"id":"fd2","name":"Opa","role":"poster","member_count":3,"subscription_count":1,"my_post_count":17,"created_at":"2026-02-01T00:00:00Z"},{"id":"fd3","name":"Old server","role":"owner","member_count":1,"subscription_count":0}]"#
        let feeds = try SocialFixtures.decode([FeedSummary].self, json)
        let candidates = feeds.map { HomeFamily.Candidate($0, account: "a") }
        XCTAssertEqual(candidates.map(\.posts), [3, 17, 0], "a server without my_post_count counts 0")
        XCTAssertEqual(candidates[0].isOwner, true)
        XCTAssertEqual(candidates[0].name, "Trappers")
        XCTAssertEqual(HomeFamily.pick(candidates), c("fd2"))
        XCTAssertEqual(HomeFamily.pick(Array(candidates.prefix(1)) + [candidates[2]]), c("fd1"), "made by you and the oldest")
    }

    func testTheHomeFamilyIsListedFirst() {
        let list = [c("a"), c("b"), c("c")]
        XCTAssertEqual(HomeFamily.ordered(list, home: c("c")) { $0 }, [c("c"), c("a"), c("b")])
        XCTAssertEqual(HomeFamily.ordered(list, home: nil) { $0 }, list)
    }

    func testTheHomeFilterIsAFamilyYouAreStillIn() {
        let all = [c("a"), c("b")]
        XCTAssertEqual(HomeFilter.resolve(stored: c("b"), available: all), c("b"))
        XCTAssertNil(HomeFilter.resolve(stored: c("gone"), available: all), "a family you left: All")
        XCTAssertNil(HomeFilter.resolve(stored: c("a"), available: [c("a")]), "one family: no chips")
        XCTAssertNil(HomeFilter.resolve(stored: c("a", "other"), available: all), "same id on another server")
        HomeFilter.save(c("b"), defaults)
        XCTAssertEqual(HomeFilter.load(defaults), c("b"))
        HomeFilter.save(nil, defaults)
        XCTAssertNil(HomeFilter.load(defaults))
    }

    // MARK: Composer (§3.2)

    private func f(_ id: String, _ account: String = "a") -> FrameChoice { FrameChoice(account: account, frameId: id) }

    func testSeveralFamiliesCanBeTicked() {
        var d = ComposeDestination(families: [.init(c("trappers"))])
        d = d.toggling(c("opa"))
        XCTAssertEqual(d, ComposeDestination(families: [.init(c("trappers")), .init(c("opa"))]))
        d = d.with(circle: "cousins", for: c("opa"))
        XCTAssertEqual(d, ComposeDestination(families: [.init(c("trappers")), .init(c("opa"), circleId: "cousins")]))
        d = d.toggling(c("trappers"))
        XCTAssertEqual(d, ComposeDestination(families: [.init(c("opa"), circleId: "cousins")]))
        XCTAssertFalse(d.isEmpty)
        XCTAssertTrue(d.toggling(c("opa")).isEmpty, "with nothing ticked, Done waits")
    }

    func testFramesCanBeTickedWithFamiliesOrAlone() {
        var d = ComposeDestination(frames: [f("oma")])
        XCTAssertEqual(d.directFrames(shows: [:]), [f("oma")], "from the frame's screen: that frame only")
        d = d.toggling(frame: f("opa"))
        XCTAssertEqual(d.frames, [f("oma"), f("opa")])
        d = d.toggling(frame: f("oma")).toggling(frame: f("opa"))
        XCTAssertTrue(d.isEmpty)
        d = d.toggling(c("trappers")).toggling(frame: f("oma"))
        XCTAssertEqual(d.families.map(\.choice), [c("trappers")])
        XCTAssertEqual(d.directFrames(shows: [f("oma"): ["opa"]]), [f("oma")], "a frame that doesn't show a ticked family is sent to")
    }

    func testAFrameShowingAFamilyTickedAsEveryoneGetsItViaTheFamily() {
        let shows: [FrameChoice: Set<String>] = [f("oma"): ["trappers"], f("opa"): ["peeters"]]
        var d = ComposeDestination(families: [.init(c("trappers"))])
        XCTAssertEqual(d.via(f("oma"), shows: shows[f("oma")]!), c("trappers"))
        XCTAssertTrue(d.isTicked(f("oma"), shows: shows[f("oma")]!), "shown ticked (and greyed)")
        XCTAssertNil(d.via(f("opa"), shows: shows[f("opa")]!))
        XCTAssertFalse(d.isTicked(f("opa"), shows: shows[f("opa")]!))
        XCTAssertNil(d.via(f("oma", "b"), shows: ["trappers"]), "a family of another server")

        d = d.toggling(frame: f("oma")).toggling(frame: f("opa"))
        XCTAssertEqual(d.directFrames(shows: shows), [f("opa")], "not sent as a direct recipient")

        d = d.with(circle: "cousins", for: c("trappers"))
        XCTAssertNil(d.via(f("oma"), shows: shows[f("oma")]!), "with a circle it is an ordinary checkbox")
        XCTAssertEqual(d.directFrames(shows: shows), [f("oma"), f("opa")])
    }

    // MARK: Simple view (§6)

    func testViewModeIsNormalUntilChosenAndAskedOnce() {
        XCTAssertEqual(ViewMode.load(defaults), .normal)
        XCTAssertFalse(ViewMode.asked(defaults))
        ViewMode.save(.simple, defaults)
        XCTAssertEqual(ViewMode.load(defaults), .simple)
        XCTAssertTrue(ViewMode.asked(defaults))
        ViewMode.save(.normal, defaults)
        XCTAssertEqual(ViewMode.load(defaults), .normal)
        XCTAssertTrue(ViewMode.asked(defaults))
    }

    func testNextAndPreviousStayInsideTheList() {
        XCTAssertEqual(SimpleViewLogic.step(0, by: 1, count: 3), 1)
        XCTAssertEqual(SimpleViewLogic.step(2, by: 1, count: 3), 2)
        XCTAssertEqual(SimpleViewLogic.step(0, by: -1, count: 3), 0)
        XCTAssertEqual(SimpleViewLogic.step(5, by: 0, count: 0), 0)
    }

    // MARK: Adding a frame (§5, §7)

    func testAFrameIsAddedWithTheLastFiftyPosts() {
        XCTAssertEqual(SimpleDefaults.addFrameHistory, .lastN(50))
        XCTAssertEqual(SimpleDefaults.addFrameHistory.count, 50)
    }

    func testTheOutcomeOfAddingAFrame() {
        XCTAssertEqual(AddFrameOutcome(.active), .showing)
        XCTAssertEqual(AddFrameOutcome(.pending), .waiting)
        XCTAssertEqual(AddFrameOutcome(.rejected), .failed)
        XCTAssertEqual(AddFrameOutcome(.pending).message(frame: "Oma", family: "Peeters family"),
                       "Oma: waiting for an admin of Peeters family.")
        XCTAssertEqual(AddFrameOutcome(.active).message(frame: "Oma", family: "Peeters family"), "Oma now shows Peeters family.")
    }

    // MARK: Lists

    func testOnlyMineKeepsYourOwnPosts() {
        let posts = [("p1", "me"), ("p2", "oma"), ("p3", "me")]
        XCTAssertEqual(FamilyPhotos.filter(posts, onlyMine: true, me: "me") { $0.1 }.map(\.0), ["p1", "p3"])
        XCTAssertEqual(FamilyPhotos.filter(posts, onlyMine: false, me: "me") { $0.1 }.count, 3)
        XCTAssertTrue(FamilyPhotos.filter(posts, onlyMine: true, me: nil) { $0.1 }.isEmpty)
    }

    // MARK: Wording (§4)

    func testTheDestinationRow() {
        XCTAssertEqual(FamilyText.destination(family: "Peeters family", frames: 3), "Peeters family · everyone and its 3 frames")
        XCTAssertEqual(FamilyText.destination(family: "Peeters family", frames: 1), "Peeters family · everyone and its frame")
        XCTAssertEqual(FamilyText.destination(family: "Peeters family", frames: 0), "Peeters family · everyone")
        XCTAssertEqual(FamilyText.destination(family: "Peeters family", frames: 3, circle: "The cousins"), "Peeters family · The cousins")
        XCTAssertEqual(FamilyText.destination(families: 3, frames: 9), "3 families · 9 frames")
    }

    func testTheDestinationRowWithFrames() {
        XCTAssertEqual(FamilyText.framesOnly(["Oma's frame"]), "Only to Oma's frame")
        XCTAssertEqual(FamilyText.framesOnly(["Oma", "Opa"]), "Only to 2 frames")
        XCTAssertEqual(FamilyText.framesOnlyHint(count: 1), "Sent to this frame only, not to the family.")
        XCTAssertEqual(FamilyText.framesOnlyHint(count: 2), "Sent to these frames only, not shared in a family.")
        XCTAssertEqual(FamilyText.withFrames("Trappers · everyone", frames: []), "Trappers · everyone")
        XCTAssertEqual(FamilyText.withFrames("Trappers · everyone", frames: ["Oma's frame"]), "Trappers · everyone and Oma's frame")
        XCTAssertEqual(FamilyText.withFrames("Trappers · everyone", frames: ["Oma", "Opa"]), "Trappers · everyone and 2 other frames")
        L10n.setLanguage(.nl)
        XCTAssertEqual(FamilyText.framesOnly(["Oma", "Opa"]), "Alleen naar 2 kaders")
        XCTAssertEqual(FamilyText.withFrames("Trappers · iedereen", frames: ["Oma", "Opa"]), "Trappers · iedereen en 2 andere kaders")
        XCTAssertEqual(L("simple.compose.viaFamily", ["family": "Trappers"]), "via Trappers")
        L10n.setLanguage(.en)
    }

    func testWhichFamilyAFrameShows() {
        XCTAssertEqual(FamilyText.shows(["Peeters family"]), "Shows Peeters family")
        XCTAssertEqual(FamilyText.shows(["Trappers", "A", "B", "C", "D"]), "Shows Trappers and 4 other families")
        XCTAssertEqual(FamilyText.shows(["Trappers", "A"]), "Shows Trappers and 1 other family")
        XCTAssertEqual(FamilyText.shows([]), "Doesn't show a family yet")
    }

    func testTheProfileCountsAndNames() {
        XCTAssertEqual(FamilyText.counts(posts: 12, people: 1, frames: 2), "12 posts · 1 person · 2 frames")
        XCTAssertEqual(FamilyText.counts(posts: nil, people: 4, frames: 1), "4 people · 1 frame")
        XCTAssertEqual(FamilyText.memberNames(["Oma", "Lotte"]), "Oma and Lotte")
        XCTAssertEqual(FamilyText.memberNames(["A", "B", "C", "D", "E", "F"]), "A, B, C, D and 2 more")
    }

    func testTheFamilyNameIsSuggestedFromTheSurname() {
        XCTAssertEqual(FamilyText.suggestedName(for: "Jan Peeters"), "Peeters family")
        XCTAssertNil(FamilyText.suggestedName(for: "Jan"))
        XCTAssertNil(FamilyText.suggestedName(for: nil))
        L10n.setLanguage(.nl)
        XCTAssertEqual(FamilyText.suggestedName(for: "Jan Peeters"), "Familie Peeters")
        L10n.setLanguage(.en)
    }

    /// The interface never says follow, follower, subscription or feed (§2) in the strings the new screens use.
    func testTheNewWordingHasNoFollowing() {
        for lang: AppLanguage in [.en, .nl] {
            L10n.setLanguage(lang)
            for text in [L("simple.frame.showsNone"), L("ios.feeds.frameNone", ["frame": "Oma"]), L("ios.feeds.title"),
                         L("simple.addFrame.hint"), L("ios.feeds.subscribe.title"), L("social.role.memberHint")] {
                XCTAssertNil(text.range(of: lang == .en ? "follow" : "volg", options: .caseInsensitive), text)
                XCTAssertNil(text.range(of: "feed", options: .caseInsensitive), text)
            }
        }
        L10n.setLanguage(.en)
    }

    // MARK: Activity (§3.1)

    private func post(_ id: String, feed: String = "feed1", poster: String = "u1", unread: Int = 0, mentions: Int = 0,
                      send: String? = nil, kind: String = "feed", at: String = "2026-11-19T09:00:00Z") throws -> TimelinePost {
        let s = send.map { #""send_id":"\#($0)","# } ?? ""
        let json = #"{"id":"\#(id)","kind":"\#(kind)","feed_id":"\#(feed)","feed_name":"Peeters",\#(s)"poster":{"user_id":"\#(poster)","display_name":"Ben"},"created_at":"\#(at)","items":[],"thread":{"post_id":"\#(id)","state":"open","comment_count":3,"latest_comments":[],"reactions":{"total":0,"counts":[],"people":[],"frames":[]},"can_comment":true,"unread_count":\#(unread),"unread_mentions":\#(mentions)}}"#
        return try SocialFixtures.decode(TimelinePost.self, json)
    }

    private func request(_ id: String, frame: String, state: String = "open", at: String = "2026-11-19T10:00:00Z",
                         feeds: [String]? = nil) throws -> PhotoRequest {
        let f = feeds.map { #","feed_ids":[\#($0.map { "\"\($0)\"" }.joined(separator: ","))]"# } ?? ""
        let json = #"{"id":"\#(id)","frame_id":"\#(frame)","frame_name":"Oma","state":"\#(state)","created_at":"\#(at)","expires_at":"2026-11-30T10:00:00Z"\#(f)}"#
        return try SocialFixtures.decode(PhotoRequest.self, json)
    }

    func testActivityListsPostsWithNewCommentsOrAMention() throws {
        let list = try [
            post("read"),
            post("new", unread: 2),
            post("mention", mentions: 1),
            post("frame", unread: 1, kind: "frame"),
            post("a", unread: 1, send: "s1"),
            post("b", feed: "feed2", unread: 1, send: "s1"),
            post("other", feed: "feed2", unread: 4),
        ]
        XCTAssertEqual(ActivityList.posts(list).map(\.id), ["new", "mention", "a", "other"], "family posts once per send")
        XCTAssertEqual(ActivityList.posts(list, in: ["feed2"]).map(\.id), ["other"], "Home's filter")
    }

    func testActivityWordsForAPost() throws {
        XCTAssertEqual(ActivityList.text(try post("p", unread: 2), me: "me"), "2 new comments on Ben’s post")
        XCTAssertEqual(ActivityList.text(try post("p", unread: 1), me: "me"), "1 new comment on Ben’s post")
        XCTAssertEqual(ActivityList.text(try post("p", poster: "me", unread: 3), me: "me"), "3 new comments on your post")
        XCTAssertEqual(ActivityList.text(try post("p", unread: 2, mentions: 1), me: "me"), "You were mentioned on Ben’s post")
        L10n.setLanguage(.nl)
        XCTAssertEqual(ActivityList.text(try post("p", unread: 2), me: "me"), "2 nieuwe reacties op het bericht van Ben")
        XCTAssertEqual(ActivityList.text(try post("p", poster: "me", unread: 1), me: "me"), "1 nieuwe reactie op je bericht")
        L10n.setLanguage(.en)
    }

    func testActivityShowsWhatWaitsForAnAdmin() {
        let list = ActivityList.pending([
            .init(choice: c("peeters"), name: "Peeters", role: .owner, joinRequests: 2, frameRequests: 1),
            .init(choice: c("opa"), name: "Opa", role: .poster, joinRequests: 3, frameRequests: 3),
            .init(choice: c("kids"), name: "Kids", role: .admin, joinRequests: 0, frameRequests: 1),
        ])
        XCTAssertEqual(list, [
            .joinRequests(c("peeters"), family: "Peeters", count: 2),
            .frameRequests(c("peeters"), family: "Peeters", count: 1),
            .frameRequests(c("kids"), family: "Kids", count: 1),
        ], "admins only, nothing for 0")
        XCTAssertEqual(list.map(\.text), ["2 people want to join", "1 frame waits for your approval", "1 frame waits for your approval"])
        XCTAssertEqual(Set(list.map(\.id)).count, 3)
        L10n.setLanguage(.nl)
        XCTAssertEqual(list.map(\.text), ["2 personen willen erbij komen", "1 kader wacht op je goedkeuring", "1 kader wacht op je goedkeuring"])
        L10n.setLanguage(.en)
    }

    func testActivityReadsTheCountsOfAFamily() throws {
        let feed = try SchemaFixtures.decode(Feed.self, SchemaFixtures.feed)
        let f = ActivityList.Family(feed, account: "a")
        XCTAssertEqual(f.choice, c("feed1"))
        XCTAssertEqual(f.joinRequests, 2)
        XCTAssertTrue(ActivityList.Family.isAdmin(f.role))
        XCTAssertFalse(ActivityList.Family.isAdmin(.poster))
    }

    func testActivityShowsOpenPhotoRequestsOncePerFrame() throws {
        let list = try [
            request("old", frame: "f1", at: "2026-11-18T10:00:00Z"),
            request("new", frame: "f1", at: "2026-11-19T10:00:00Z"),
            request("done", frame: "f2", state: "answered"),
            request("opa", frame: "f3", at: "2026-11-17T10:00:00Z", feeds: ["feed2"]),
        ]
        XCTAssertEqual(ActivityList.requests(list).map(\.id), ["new", "opa"])
        XCTAssertEqual(ActivityList.requests(list, in: ["feed1"]).map(\.id), ["new"], "another family's frame stays out")
        XCTAssertEqual(ActivityList.requests(list, in: ["feed2"]).map(\.id), ["new", "opa"])
    }

    func testTheBell() {
        XCTAssertEqual(ActivityList.badge(threads: 3, requests: 1), 4)
        XCTAssertEqual(ActivityList.badge(threads: -1, requests: 0), 0)
        XCTAssertEqual(ActivityList.label(badge: 0), "Activity")
        XCTAssertEqual(ActivityList.label(badge: 4), "Activity, 4 new")
    }

    func testTheActivityWordingHasNoFollowing() {
        for lang: AppLanguage in [.en, .nl] {
            L10n.setLanguage(lang)
            for text in [L("simple.activity.none"), Lp("simple.activity.frameRequests", count: 2), Lp("simple.activity.joinRequests", count: 1)] {
                XCTAssertNil(text.range(of: lang == .en ? "follow" : "volg", options: .caseInsensitive), text)
                XCTAssertNil(text.range(of: "feed", options: .caseInsensitive), text)
            }
        }
        L10n.setLanguage(.en)
    }

    // MARK: Frame cards (§3.3)

    private func showing(_ source: String = "screen", thumb: String? = "thumb", display: String? = "display") throws -> FrameNowShowing {
        let t = thumb.map { #""thumb_url":"\#($0)","# } ?? ""
        let d = display.map { #""display_url":"\#($0)","# } ?? ""
        return try SocialFixtures.decode(FrameNowShowing.self, #"{"placement_id":"pl","item_id":"i",\#(t)\#(d)"source":"\#(source)","since":"2026-11-21T08:00:00Z"}"#)
    }

    func testTheCardShowsTheNowShowingPhoto() throws {
        XCTAssertNil(FrameCards.photo(nil), "no now_showing: the drawing")
        XCTAssertEqual(FrameCards.photo(try showing()), "thumb", "the card has the thumbnail")
        XCTAssertEqual(FrameCards.photo(try showing(), large: true), "display", "the frame screen the display rendition")
        XCTAssertEqual(FrameCards.photo(try showing(display: nil), large: true), "thumb")
        XCTAssertEqual(FrameCards.photo(try showing(thumb: nil)), "display")
        XCTAssertNil(FrameCards.photo(try showing(thumb: nil, display: nil)))
    }

    func testShowingNowOnlyForASlideOnScreen() throws {
        XCTAssertTrue(FrameCards.showingNow(online: true, try showing()))
        XCTAssertFalse(FrameCards.showingNow(online: true, try showing("last_placed")), "online, but the last placed photo")
        XCTAssertFalse(FrameCards.showingNow(online: false, try showing()), "went offline since")
        XCTAssertFalse(FrameCards.showingNow(online: true, nil))
        XCTAssertFalse(FrameCards.showingNow(online: true, try showing("later")), "an unknown source")
        XCTAssertEqual(FrameCards.status(online: true, lastSeen: nil, try showing()), "Online · showing now")
        XCTAssertEqual(FrameCards.status(online: true, lastSeen: nil, try showing("last_placed")), "Online")
        XCTAssertEqual(FrameCards.status(online: true, lastSeen: nil, nil), "Online")
        XCTAssertEqual(FrameCards.status(online: false, lastSeen: nil, try showing("last_placed")), "Offline")
        XCTAssertTrue(FrameCards.status(online: false, lastSeen: Date(timeIntervalSinceNow: -7200), try showing()).hasPrefix("Offline since "))
    }

    func testTheHeartsLine() throws {
        let r = { (count: Int, items: Int) in
            try SocialFixtures.decode(FrameReactionsToday.self, #"{"count":\#(count),"item_count":\#(items)}"#)
        }
        XCTAssertEqual(FrameCards.lovedTodayText(frame: "Oma’s frame", try r(5, 3)), "Oma’s frame loved 3 photos today")
        XCTAssertEqual(FrameCards.lovedTodayText(frame: "Oma’s frame", try r(1, 1)), "Oma’s frame loved 1 photo today")
        XCTAssertNil(FrameCards.lovedTodayText(frame: "Oma", try r(0, 0)), "nothing today")
        XCTAssertNil(FrameCards.lovedTodayText(frame: "Oma", nil), "can't see the library")
        L10n.setLanguage(.nl)
        XCTAssertEqual(FrameCards.lovedTodayText(frame: "Oma’s frame", try r(4, 3)), "Oma’s frame gaf vandaag 3 foto’s een hartje")
        XCTAssertEqual(FrameCards.lovedTodayText(frame: "Oma", try r(2, 1)), "Oma gaf vandaag 1 foto een hartje")
        L10n.setLanguage(.en)
    }

    func testFrameCardFieldsDecode() throws {
        let json = #"{"id":"f1","name":"Oma","role":"owner","permissions":{"send":true},"online":true,"now_showing":{"placement_id":"pl","item_id":"i","source":"screen","thumb_url":"https://cdn.example/t.jpg","display_url":null,"since":"2026-11-21T08:00:00Z"},"reactions_today":{"count":4,"item_count":3}}"#
        let f = try SocialFixtures.decode(FrameSummary.self, json)
        XCTAssertEqual(f.nowShowing?.source, "screen")
        XCTAssertEqual(f.nowShowing?.thumbUrl, "https://cdn.example/t.jpg")
        XCTAssertNil(f.nowShowing?.displayUrl)
        XCTAssertEqual(f.reactionsToday?.itemCount, 3)
        let none = try SocialFixtures.decode(FrameSummary.self, #"{"id":"f1","name":"Oma","role":"member","permissions":{},"online":false,"now_showing":null}"#)
        XCTAssertNil(none.nowShowing)
        XCTAssertNil(none.reactionsToday)
    }

    // MARK: Getting started (§8)

    func testGettingStartedOnlyWithNeitherAFamilyNorAFrame() {
        XCTAssertEqual(StartGate.decide(families: 0, familiesKnown: true, frames: 0, framesKnown: true), .gettingStarted)
        XCTAssertEqual(StartGate.decide(families: 0, familiesKnown: true, frames: 1, framesKnown: true), .app, "on a frame: the app")
        XCTAssertEqual(StartGate.decide(families: 2, familiesKnown: true, frames: 0, framesKnown: true), .app)
        XCTAssertEqual(StartGate.decide(families: 1, familiesKnown: false, frames: 0, framesKnown: false), .app, "a family is enough")
        XCTAssertEqual(StartGate.decide(families: 0, familiesKnown: false, frames: 1, framesKnown: true), .app, "a frame is enough")
    }

    func testNothingIsGatedWhileTheListsLoad() {
        XCTAssertEqual(StartGate.decide(families: 0, familiesKnown: false, frames: 0, framesKnown: true), .loading)
        XCTAssertEqual(StartGate.decide(families: 0, familiesKnown: true, frames: 0, framesKnown: false), .loading)
        XCTAssertEqual(StartGate.decide(families: 0, familiesKnown: false, frames: 0, framesKnown: false), .loading)
    }

    func testHomeOffersAFamilyToSomeoneOnAFrame() {
        XCTAssertTrue(StartGate.homeOffersStart(families: 0, familiesKnown: true, frames: 2))
        XCTAssertFalse(StartGate.homeOffersStart(families: 1, familiesKnown: true, frames: 2))
        XCTAssertFalse(StartGate.homeOffersStart(families: 0, familiesKnown: false, frames: 2), "not before the families are known")
        XCTAssertFalse(StartGate.homeOffersStart(families: 0, familiesKnown: true, frames: 0))
        XCTAssertTrue(StartGate.simpleView(.simple, families: 1))
        XCTAssertFalse(StartGate.simpleView(.simple, families: 0), "the simple view needs a family")
        XCTAssertFalse(StartGate.simpleView(.normal, families: 1))
    }

    func testHomeWithoutAFamilyShowsWhatReachesTheFrames() throws {
        let list = try [
            post("fam", unread: 0),
            post("frame", kind: "frame"),
            post("a", send: "s1", kind: "frame"),
            post("b", send: "s1", kind: "frame"),
        ]
        XCTAssertEqual(HomeTimeline.visible(list, hasFamily: true).map(\.id), ["fam"])
        XCTAssertEqual(HomeTimeline.visible(list, hasFamily: false).map(\.id), ["fam", "frame", "a"])
    }

    func testTheStartCardWording() {
        for lang: AppLanguage in [.en, .nl] {
            L10n.setLanguage(lang)
            for text in [L("simple.start.noFamilyTitle"), L("simple.start.noFamilyBody")] {
                XCTAssertFalse(text.isEmpty)
                XCTAssertNil(text.range(of: lang == .en ? "follow" : "volg", options: .caseInsensitive), text)
            }
        }
        XCTAssertTrue(L("simple.start.noFamilyBody").contains("kaders"))
        L10n.setLanguage(.en)
    }
}
