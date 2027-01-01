// Smallest thing that fails if the kvf.fo parsers break: fixtures in, asserts out.
// Run with `swift run kvf-check`. No network, no framework.

import Foundation
import KVFKit

var failures = 0

func check(_ label: String, _ passed: Bool) {
    print("\(passed ? "ok  " : "FAIL") \(label)")
    if !passed { failures += 1 }
}

// MARK: search

check("search ignores case and Faroese letters", matchesSearch("Góðan morgun Føroyar", "FOROYAR godan"))
check("search needs every word", !matchesSearch("Góðan morgun Føroyar", "godan dag"))
check("a blank search matches nothing", !matchesSearch("Bláa", "  "))

// MARK: watch history

func vitItem(_ path: String, _ sid: String) -> WatchItem {
    WatchItem(
        show: VitShow(path: path, title: path),
        episode: VitEpisode(sid: sid, title: sid, date: nil, image: nil))
}

var history = WatchHistory()
history.record(vitItem("a", "1"), position: 5, duration: 600)
check("a few seconds is not watching", history.items.isEmpty)
history.record(vitItem("a", "1"), position: 60, duration: 600)
history.record(vitItem("b", "1"), position: 60, duration: 600)
history.record(vitItem("a", "2"), position: 90, duration: 600)
check("continue watching has one entry per show, newest first",
      history.continueWatching.map(\.id) == ["vit:a?2", "vit:b?1"])
check("an earlier episode keeps its place", history.items.contains { $0.id == "vit:a?1" && $0.position == 60 })
history.record(vitItem("a", "2"), position: .nan, duration: 600)
check("an unknown time changes nothing", history.items.first?.position == 90)
history.record(vitItem("a", "2"), position: 580, duration: 600)
check("a finished episode leaves the row", history.finished == ["vit:a?2"] && !history.items.contains { $0.id == "vit:a?2" })
let decoded = try JSONDecoder().decode(WatchHistory.self, from: JSONEncoder().encode(history))
check("history survives being stored", decoded.items == history.items && decoded.finished == history.finished)

// MARK: child lock

var lock = ChildLock()
lock.turnOn()
check("child mode needs a code first", !lock.isOn)
lock.code = "1234"
lock.limit = 30
lock.turnOn()
lock.played(29 * 60)
check("there is time left before the limit", lock.isOn && !lock.timeIsUp && lock.left == 60)
let storedLock = try JSONDecoder().decode(ChildLock.self, from: JSONEncoder().encode(lock))
check("the time used survives a restart", storedLock == lock)
lock.played(90)
check("the time is up at the limit", lock.timeIsUp && lock.left == 0)
lock.allow(minutes: 15)
check("more time can be allowed, and the usual limit stays", !lock.timeIsUp && lock.left == 900 && lock.limit == 30)
lock.allow(minutes: 15)
check("allowing more adds to what is left", lock.left == 1800)
lock.allow(minutes: nil)
lock.played(9999)
check("without a limit the time is never up", !lock.timeIsUp)
lock.turnOff()
check("turning it off keeps the code", !lock.isOn && !lock.timeIsUp && lock.code == "1234")

// MARK: media addresses

func addresses(_ path: String) -> [String] {
    mediaAddresses(for: URL(string: "https://vod.kringvarp.fo:8081/podcast/" + path)!).map(\.absoluteString)
}
let smil = "https://vod.kringvarp.fo/redirect/video/_definst_/smil:smil/video/"
check("television plays the stream first", addresses("video/2025/3_TRONDUR_KARI_TV.480.mp4").first == smil + "3_TRONDUR_KARI_TV.smil?type=m3u8")
check("and the file if that fails", addresses("video/2025/3_TRONDUR_KARI_TV.480.mp4").last?.hasSuffix("KARI_TV.480.mp4") == true)
check("a file with no size in its name", addresses("video/2013/ASE00486.mp4").first == smil + "ASE00486.smil?type=m3u8")
check("spaces around the name are left out", addresses("video/2026/%20BTA%20%20.480.mp4").first == smil + "BTA.smil?type=m3u8")
check("spaces inside it are kept", addresses("video/2026/A%20B.480.mp4").first == smil + "A%20B.smil?type=m3u8")
check("radio plays the file first", addresses("audio/2026/1830644.high.m4a").first?.hasSuffix(".high.m4a") == true)
check("radio has a stream to fall back on", addresses("audio/2026/1830644.high.m4a").last?.contains("audio/1830644.smil") == true)
check("other addresses are left alone", mediaAddresses(for: URL(string: "https://example.com/a.mp4")!).count == 1)

// MARK: programme of the day

let dailyShows = ["Mumi", "Bláa", "Suma", "Jólakongur"].map { VitShow(path: $0, title: $0) }
var pick = DailyPick()
var picked: [String] = []
for day in 1...3 {
    let day = "2026-06-0\(day)"
    let show = pick.candidates(among: dailyShows, day: day)[0]
    pick.choose(show, day: day)
    picked.append(show.id)
    check("the day keeps its programme", pick.candidates(among: dailyShows, day: day).first == show)
}
check("each has its turn before any comes again", Set(picked).count == 3)
check("no Christmas in June", !picked.contains("Jólakongur") && pick.candidates(among: dailyShows, day: "2026-06-04").isEmpty)
check("Christmas in December", pick.candidates(among: dailyShows, day: "2026-12-29").map(\.id) == ["Jólakongur"])
pick.startOver()
let again = pick.candidates(among: dailyShows, day: "2026-06-04").map(\.id)
check("starting over leaves out yesterday's", again.count == 2 && !again.contains(picked[2]))
pick.reject(dailyShows.first { $0.id == again[0] }!)
check("one that is not fit is passed over", pick.candidates(among: dailyShows, day: "2026-06-04").map(\.id) == [again[1]])

// MARK: failures

let wrapped = NSError(domain: "AVFoundationErrorDomain", code: -11800, userInfo: [
    NSUnderlyingErrorKey: NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
])
check("the network error is found inside AVFoundation's", Failure(wrapped) == .offline)
check("the HLS log gives the HTTP status", Failure(wrapped, logComment: "HTTP 404: File Not Found") == .missing)
check("kvf.fo's status is understood", Failure(HTTPError.status(url: URL(string: "https://kvf.fo")!, code: 503)) == .server)
check("no error at all is unknown", Failure(nil) == .unknown)

// MARK: stripTags

check("stripTags strips markup and entities", stripTags("<b>Dagur &amp;  Vika</b>\n") == "Dagur & Vika")
check("stripTags reads numbered characters", stripTags("&#039;50 ár&#39; &#8211; &#99999999;") == "'50 ár' –")

// MARK: guide

let guideHTML = """
<div class="views-row"><div class="s-normal s-current">20:00
  <div class="s-heiti">Dagur &amp; Vika</div>
  <div class="s-subtitle">- tíðindaskrá</div>
  <div class="s-text">Tíðindi úr Føroyum.</div>
  <div class="s-imgmedia"><img src="/sites/dagur.jpg"></div>
  <div class="image-container"></div>
</div></div>
<div class="views-row"><div class="s-normal">21:00
  <div class="s-heiti">Kvøldsetningur</div>
</div></div>
"""

let guide = parseGuideHTML(guideHTML)
check("guide parses every row", guide.count == 2)
check("guide reads time and title", guide.first?.time == "20:00" && guide.first?.title == "Dagur & Vika")
check("guide strips the subtitle dash", guide.first?.subtitle == "tíðindaskrá")
check("guide flags Faroe-only entries", guide.first?.restricted == true && guide.last?.restricted == false)
check("guide resolves relative images", guide.first?.image?.absoluteString == "https://kvf.fo/sites/dagur.jpg")
check("guide knows which rows expand", guide.first?.hasDetail == true && guide.last?.hasDetail == false)

// Real schedules carry rows with a programme banner and no description; expanding
// those showed nothing but a large picture.
let imageOnlyHTML = """
<div class="views-row"><div class="s-normal">19:00
  <div class="s-heiti">Dagur og vika</div>
  <div class="s-imgmedia"><img src="/sites/default/files/styles/nvf-very-small/public/dv.png?itok=x"></div>
</div></div>
"""
let imageOnly = parseGuideHTML(imageOnlyHTML)
check("guide still reads an image-only row", imageOnly.first?.image != nil)
check("guide will not expand a row with no description", imageOnly.first?.hasDetail == false)

// MARK: from the schedule to what can be seen again

func sent(_ date: String, _ rows: [(time: String, title: String, subtitle: String)]) -> GuideDay {
    let html = rows.map {
        """
        <div class="views-row"><div class="s-normal">\($0.time)
          <div class="s-heiti">\($0.title)</div><div class="s-subtitle">\($0.subtitle)</div>
        </div></div>
        """
    }.joined()
    return GuideDay(kind: .radio, date: date, entries: parseGuideHTML(html))
}

func recorded(_ parts: [(title: String, day: String)]) -> [RecordedShow] {
    let show = Show(feedID: "1", title: "Sending", kind: .radio)
    return [RecordedShow(page: .show(show), parts: parts.map { part in
        let parsed = part.day.split(separator: "-").compactMap { Int($0) }
        let date = faroeseCalendar.date(from: DateComponents(year: parsed[0], month: parsed[1], day: parsed[2], hour: 12))
        let episode = Episode(
            id: part.title + part.day, title: part.title, date: date, durationSec: 0, description: "",
            mediaURL: URL(string: "https://kvf.fo/a.m4a")!, kind: .radio)
        return .init(item: WatchItem(show: show, episode: episode, image: nil), date: date)
    })]
}

/// Title and day of the episode an entry leads to; "page" when it is only the programme.
func found(_ day: GuideDay, _ index: Int, _ shows: [RecordedShow]) -> String? {
    switch day.recording(of: day.entries[index], among: shows) {
    case .episode(let item):
        if case .show(_, let id, _) = item.source { return id } else { return nil }
    case .show, .vit: return "page"
    case nil: return nil
    }
}

let breddin = recorded([("Breddin: b", "2026-12-11"), ("Breddin: a", "2026-12-10"), ("Breddin: gamalt", "2026-11-01")])
let breddinDay = sent("2026-12-11", [
    ("05:00", "Breddin", ""), ("10:00", "Breddin", ""), ("20:00", "Breddin (e)", ""), ("00:05", "Breddin", ""),
])
check("the same day's episode is found", found(breddinDay, 1, breddin) == "Breddin: b2026-12-11")
check("a rerun in the small hours is from the day before", found(breddinDay, 0, breddin) == "Breddin: a2026-12-10")
check("a rerun in the evening is from the same day", found(breddinDay, 2, breddin) == "Breddin: b2026-12-11")
check("so is one after midnight", found(breddinDay, 3, breddin) == "Breddin: b2026-12-11")
check("with no episode from around then the page is given",
      found(sent("2026-12-20", [("10:00", "Breddin", "")]), 0, breddin) == "page")
check("a programme that is not on demand has no link", found(breddinDay, 1, []) == nil)

let jol = recorded([
    ("Jól 2026 - 2:2", "2026-12-27"), ("Jól 2026 - 1:2", "2026-12-25"), ("Jól 2023 - 1:2", "2023-12-25"),
])
check("the part number decides, not the day",
      found(sent("2026-12-27", [("13:15", "Jól", "konsert (1:2)")]), 0, jol) == "Jól 2026 - 1:22026-12-25")
check("another year's part is not taken",
      found(sent("2024-12-27", [("13:15", "Jól", "konsert (2:2)")]), 0, jol) == "page")
check("an unknown part gives the page",
      found(sent("2026-12-27", [("13:15", "Jól", "(3:5)")]), 0, jol) == "page")
check("a numbered title is found however old",
      found(sent("2026-12-24", [("13:35", "Jólakongur 23", "")]), 0,
            recorded([("Jólakongur 24", "2020-12-24"), ("Jólakongur 23", "2020-12-23")])) == "Jólakongur 232020-12-23")
check("two from the same day are not guessed between",
      found(sent("2026-12-27", [("13:15", "Mono", "")]), 0,
            recorded([("Mono a", "2026-12-27"), ("Mono b", "2026-12-27")])) == "page")
check("titles match without part and rerun mark",
      programmeKey("Mannakor og korona (3:4) (e)") == programmeKey("Mannakor og Korona")
          && programmeKey("Gott nýggjár Mr. Bean") != programmeKey("Gott nýggjár!"))
check("a day to come has nothing to see again",
      sent("2999-01-01", [("10:00", "Breddin", "")]).past().isEmpty && breddinDay.past().count == 4)

// MARK: image URLs

check(
    "image URL drops the Drupal style segment and its itok token",
    kvfImageURL("https://kvf.fo/sites/default/files/styles/podcast/public/dv.png?itok=cRre1uY5")?
        .absoluteString == "https://kvf.fo/sites/default/files/dv.png")
check(
    "image URL keeps subdirectories under files/",
    kvfImageURL("/sites/default/files/styles/guide/public/2026-08/vedrid.jpg")?
        .absoluteString == "https://kvf.fo/sites/default/files/2026-08/vedrid.jpg")
check(
    "image URL leaves a non-derivative alone",
    kvfImageURL("https://kvf.fo/sites/default/files/dv.png")?
        .absoluteString == "https://kvf.fo/sites/default/files/dv.png")
check("image URL rejects an empty source", kvfImageURL("") == nil)

// The on-air programme is derived from the clock, because kvf.fo's own marker is
// baked into the page when it renders and we cache pages for 15 minutes.
func at(_ hour: Int, _ minute: Int) -> Date {
    faroeseCalendar.date(bySettingHour: hour, minute: minute, second: 0, of: Date())!
}

func day(_ kind: Kind, _ times: [String], on when: Date) -> GuideDay {
    let rows = times.map { time in
        """
        <div class="views-row"><div class="s-normal">\(time)
          <div class="s-heiti">\(time) sending</div>
        </div></div>
        """
    }.joined()
    return GuideDay(kind: kind, date: todayDateString(when), entries: parseGuideHTML(rows))
}

let tvTimes = ["08:00", "08:28", "08:57", "09:25", "09:55", "22:50"]
let tvDay = day(.tv, tvTimes, on: at(9, 28))
check(
    "on air picks the programme that has started, not the one before it",
    tvDay.onAir(now: at(9, 28)) == tvDay.entries[3].id)
check("on air moves on with the clock", tvDay.onAir(now: at(9, 56)) == tvDay.entries[4].id)
check("on air stays put mid-programme", tvDay.onAir(now: at(9, 54)) == tvDay.entries[3].id)
check("nothing is on air before the day starts", tvDay.onAir(now: at(6, 0)) == nil)
check("the last programme holds until midnight", tvDay.onAir(now: at(23, 59)) == tvDay.entries[5].id)

// Radio days run past midnight: 23:00 is followed by 00:00, which is tomorrow.
let radioTimes = ["02:00", "05:00", "08:00", "08:55", "09:47", "23:00", "00:00"]
let radioDay = day(.radio, radioTimes, on: at(9, 28))
check(
    "a schedule that wraps past midnight does not select tomorrow's entry",
    radioDay.onAir(now: at(9, 28)) == radioDay.entries[3].id)
check(
    "the post-midnight entry is not picked late in the evening either",
    radioDay.onAir(now: at(23, 30)) == radioDay.entries[5].id)

check(
    "next is the programme after the one on air",
    tvDay.nowAndNext(at: at(9, 28)).next?.id == tvDay.entries[4].id)
check(
    "before the day starts there is only a next programme",
    tvDay.nowAndNext(at: at(6, 0)).now == nil && tvDay.nowAndNext(at: at(6, 0)).next?.id == tvDay.entries[0].id)
check("progress runs from one start to the next", tvDay.progress(at: at(9, 28)).map { $0 >= 0 && $0 < 1 } == true)
check("the last programme has no known end", tvDay.progress(at: at(23, 0)) == nil)
check("upcoming starts with the next programme", tvDay.upcoming(at: at(9, 28)).map(\.id) == tvDay.entries[4...].map(\.id))
check("dates are in Faroese", formatDate(ISO8601DateFormatter().date(from: "2017-05-09T12:00:00Z")!) == "9. mai 2017")
check("nothing follows the last programme", tvDay.nowAndNext(at: at(23, 0)).next == nil)
check(
    "next reaches past midnight on radio",
    radioDay.nowAndNext(at: at(23, 30)).next?.id == radioDay.entries[6].id)
check(
    "the guide's day follows Faroese time",
    todayDateString(ISO8601DateFormatter().date(from: "2026-07-01T22:30:00Z")!) == "2026-07-01"
        && todayDateString(ISO8601DateFormatter().date(from: "2026-07-01T23:30:00Z")!) == "2026-07-02")
check(
    "only KVF Sjónvarp and Útvarp Føroya have a schedule",
    liveLineup.filter { $0.guideKind != nil }.map(\.id) == ["sjonvarp", "utvarp"])

// Another day's schedule has nothing on air.
let otherDay = GuideDay(kind: .tv, date: "2020-01-01", entries: tvDay.entries)
check("no programme is on air on a day that is not today", otherDay.onAir(now: at(9, 28)) == nil)

// MARK: catalogue

let hubHTML = """
<a href="/tiltak/whatever">Rás 2</a><a href="/podcast/789/feed.xml">RSS</a>
<a href="/sjon/sending/dagur-og-vika">Dagur og Vika</a><a href="/podcast/123/feed.xml">RSS</a>
<a href="/ljod/sending/morgunsending">Morgunsending</a><a href="/podcast/456/feed.xml">RSS</a>
<a href="/podcast/123/feed.xml">duplicate</a>
"""
let radioIndexHTML = #"<a href="/ljod/sending/ras-2">Rás 2</a>"#

let catalogue = buildCatalogue(hubHTML: hubHTML, kindByTitle: kinds(inIndex: radioIndexHTML, kind: .radio))
check("catalogue dedupes by feed id", catalogue.count == 3)
check("catalogue sorts by title", catalogue.map(\.title) == ["Dagur og Vika", "Morgunsending", "Rás 2"])
check("catalogue reads kind from the sending link", catalogue.first { $0.feedID == "123" }?.kind == .tv)
check("catalogue reads kind from the sending link (radio)", catalogue.first { $0.feedID == "456" }?.kind == .radio)
check("catalogue falls back to the index page for kind", catalogue.first { $0.feedID == "789" }?.kind == .radio)

// A /sjon|/ljod/sending link within 6 anchors wins over a closer plain-text
// title — it is the only thing that also states the kind.
let nearestHTML = #"<a href="/sjon/sending/x">Sending X</a><a href="/tiltak/y">Onnur tekst</a><a href="/podcast/5/feed.xml">RSS</a>"#
check(
    "catalogue prefers the nearest sending link over a closer plain title",
    buildCatalogue(hubHTML: nearestHTML, kindByTitle: [:]).map(\.title) == ["Sending X"])

let unnamed = buildCatalogue(hubHTML: #"<a href="/podcast/999/feed.xml">RSS</a>"#, kindByTitle: [:])
check("catalogue drops shows it cannot name or type", unnamed.isEmpty)

// MARK: VIT

var upNext = WatchHistory()
let parts = [vitItem("s", "3"), vitItem("s", "2"), vitItem("s", "1")]
let longAgo = Date(timeIntervalSinceNow: -90 * 24 * 3600)
func next(_ newest: Date) -> String? { upNext.upNext(showID: "s", among: parts, newest: newest)?.id }
check("a series that has ended starts from its first part", next(longAgo) == "vit:s?1")
check("a running programme starts with the newest", next(Date()) == "vit:s?3")
let talk = Show(feedID: "t", title: "t", kind: .tv)
let talks = ["2", "1"].map {
    WatchItem(show: talk, episode: Episode(
        id: $0, title: $0, date: longAgo, durationSec: 60, description: "",
        mediaURL: URL(string: "https://kvf.fo")!, kind: .tv), image: nil)
}
check("the next episode is the one sent after", episode(after: talks[1], among: talks)?.id == talks[0].id)
check("nothing follows the latest", episode(after: talks[0], among: talks) == nil)
do {
    let now = ISO8601DateFormatter().date(from: "2026-12-29T00:30:00Z")!
    func new(_ show: String, _ daysAgo: Double) -> NewEpisode {
        let show = Show(feedID: show, title: show, kind: .tv)
        return NewEpisode(
            item: WatchItem(show: show, episode: Episode(
                id: "e", title: "e", date: nil, durationSec: 60, description: "",
                mediaURL: URL(string: "https://kvf.fo")!, kind: .tv), image: nil),
            date: now.addingTimeInterval(-daysAgo * 86400))
    }
    var seen = WatchHistory()
    seen.record(new("seen", 1).item, position: 60, duration: 60)
    seen.record(new("half", 1).item, position: 40, duration: 100)
    let row = arrangeNew(
        favorites: [new("a", 5), new("b", 3), new("old", 20)],
        others: [new("c", 0), new("b", 3), new("seen", 1), new("half", 1)], history: seen, now: now)
    check("new episodes: favourites first, newest first, nothing old, seen or twice",
          row.map(\.item.showTitle) == ["b", "a", "c"])
    check("new episodes can reach further back",
          arrangeNew(favorites: [], others: [new("old", 20), new("older", 70)], history: seen, now: now, days: 60)
              .map(\.item.showTitle) == ["old"])
    check("recent dates", formatRecentDate(now, now: now) == "í dag"
        && formatRecentDate(now.addingTimeInterval(-3600), now: now) == "í gjár"
        && formatRecentDate(now.addingTimeInterval(-3 * 86400), now: now) == "26. desember")
    let html = #"<h3>Nýggjasta</h3><a href="/sjon/sending/b"><img></a><a href="/sjon/sending/b">B  &amp; b</a><h3>Annað</h3><a href="/sjon/sending/a">A</a>"#
    let catalogue = ["A", "B & B"].map { Show(feedID: $0, title: $0, kind: .tv) }
    check("KVF's newest list stops at the next heading", parseNewestShows(html, in: catalogue).map(\.title) == ["B & B"])

    let ljod = #"<h3>Nýggjasta</h3><a href="/ljod/sending/b">B</a><h3> Søga &amp; vitan </h3><a href="/ljod/sending/a"><img></a><a href="/ljod/sending/a">A</a><a href="/ljod/sending/b">B</a><h3>Tómt</h3><a href="/ljod/sending/x">X</a><h3>Listi A-K</h3><a href="/ljod/sending/a">A</a>"#
    let radio = ["A", "B"].map { Show(feedID: $0, title: $0, kind: .radio) }
    let topics = parseSections(ljod, kind: .radio, in: radio).topics
    check("radio topics leave out the newest, the empty and the full lists", topics.map(\.title) == ["Søga & vitan"])
    check("a topic lists each programme once", topics.first?.shows.map(\.title) == ["A", "B"])
    check("the newest on the radio page", parseNewestShows(ljod, kind: .radio, in: radio).map(\.title) == ["B"])

    func item(_ kind: Kind, _ file: String) -> WatchItem {
        WatchItem(show: Show(feedID: "1", title: "s", kind: kind), episode: Episode(
            id: "1", title: "e", date: nil, durationSec: 0, description: "",
            mediaURL: URL(string: "https://kvf.fo/\(file)")!, kind: kind), image: nil)
    }
    check("sound and picture are told apart by the file",
          item(.radio, "a.high.m4a").isAudio && !item(.radio, "a.480.mp4").isAudio && item(.radio, "a.480.mp4").isRadio)
}
check("outside VIT the newest comes first even when it is old",
      upNext.upNext(showID: talk.id, among: talks, newest: longAgo)?.title == "2")
upNext.record(parts[2], position: 599, duration: 600)
check("then comes the second part", next(longAgo) == "vit:s?2")
upNext.record(parts[0], position: 60, duration: 600)
check("half-seen goes before both", next(longAgo) == "vit:s?3")

let vitHTML = """
<div class="swiper-row">
  <div class="views-field views-field-field-mynd"><a href="/vit/sending/sv/snipp-snapp"><img src="/sites/default/files/styles/news_xtra_large_sjon_front/public/snipp.png?itok=x" /></a></div>
  <div class="views-field views-field-title-1"><span class="field-content"><a href="/vit/sending/sv/snipp-snapp">Snipp Snapp</a></span></div>
</div>
<div class="swiper-row">
  <div class="views-field views-field-title-1"><span class="field-content"><a href="/vit/sending/sv/anna">Anna og Bertha</a></span></div>
</div>
<div class="swiper-row">
  <div class="views-field views-field-field-mynd"><a href="/vit/sending/sv/anna"><img src="/sites/default/files/styles/news_xtra_large_sjon_front/public/anna.png?itok=y" /></a></div>
  <div class="views-field views-field-title-1"><span class="field-content"><a href="/vit/sending/sv/anna">Anna og Bertha</a></span></div>
</div>
"""
let vit = parseVitShows(vitHTML)
check("vit dedupes by path", vit.count == 2)
check("vit sorts by title", vit.map(\.title) == ["Anna og Bertha", "Snipp Snapp"])
check("vit thumbnails use the sized derivative, not the heavy original",
      vit.last?.image?.absoluteString
          == "https://kvf.fo/sites/default/files/styles/news_xtra_xtra_large/public/snipp.png")
check("vit backfills art from a later carousel row",
      vit.first?.image?.absoluteString
          == "https://kvf.fo/sites/default/files/styles/news_xtra_xtra_large/public/anna.png")
check("thumbnail rewrite keeps subdirectories",
      kvfThumbnailURL("/sites/default/files/styles/tiny/public/2026-08/a.png?itok=z")?.absoluteString
          == "https://kvf.fo/sites/default/files/styles/news_xtra_xtra_large/public/2026-08/a.png")
check("the page's own order is kept", parseVitPageOrder(vitHTML).map(\.title) == ["Snipp Snapp", "Anna og Bertha"])
let vitPage = """
<div class="pane-node-field-mynd sendinga_mynd_bottom"  ><img src="https://kvf.fo/sites/default/files/styles/news_xtra_xtra_large/public/mumi.png?itok=x" /></div>
<div class="pane-node-body sendinga_um_bottom"  ><p>Fylg fitta Mumitr&oslash;llinum. </p></div>
"""
check("more episodes are found through the pager",
      parseVitMorePath(#"<li class="pager-next"><a href="/vit/sending/sv/x?sid=1&amp;page=1">Fleiri</a></li>"#)
          == "/vit/sending/sv/x?sid=1&page=" && parseVitMorePath("<ul></ul>") == nil)
check("vit summary", parseVitSummary(vitPage).hasPrefix("Fylg fitta Mumitr"))
check("vit banner is the original", parseVitBanner(vitPage)?.absoluteString == "https://kvf.fo/sites/default/files/mumi.png")
check("card images use the sized derivative",
      kvfCardImageURL(URL(string: "https://kvf.fo/sites/default/files/a.png")!).absoluteString
          == "https://kvf.fo/sites/default/files/styles/news_xtra_xtra_large/public/a.png")
check("vit falls back to anchors without carousel markup",
      parseVitShows(#"<a href="/vit/sending/sv/x">Ein</a>"#).count == 1)

// Favourites are matched by path, so art appearing later must not unstar anything.
check("vit identity ignores artwork",
      VitShow(path: "/vit/sending/sv/a", title: "A")
          == VitShow(path: "/vit/sending/sv/a", title: "A", image: URL(string: "https://kvf.fo/a.png")))

// MARK: VIT programme pages

let vitPageHTML = """
<title>Alt um djór | Kringvarp Føroya</title>
<script>
var media = 'BTA00375_UT304_Alt_um_djor_Kuluboeka_15_16012018';
var created = '2024';
var mode = 'video';
</script>
<div class="quicktabs-views-group">
  <div class="views-field views-field-field-mynd"><a href="/vit/sending/sv/alt-um-djor?sid=100105"><img src="/sites/default/files/styles/news_xtra_xtra_large/public/kuluboka.jpg?itok=UeDk24LH" /></a></div>
  <span class="views-field views-field-title"><span class="field-content"><a href="/vit/sending/sv/alt-um-djor?sid=100105">Kúlubøkan Klára</a></span></span>
  <div class="views-field views-field-field-publish"><span content="2022-01-18T12:00:00+00:00">18-01-2022</span></div>
</div><div class="quicktabs-views-group">
  <span class="views-field views-field-title"><span class="field-content"><a href="/vit/sending/sv/alt-um-djor?sid=131079">Fílurin Finnur</a></span></span>
  <div class="views-field views-field-field-publish"><span content="2021-11-09T12:00:00+00:00">09-11-2021</span></div>
</div>
"""

check(
    "vit stream is assembled from the page's player variables",
    parseVitStream(vitPageHTML)?.url.absoluteString
        == "https://vod.kringvarp.fo/redirect/video/_definst_/smil:smil/video/BTA00375_UT304_Alt_um_djor_Kuluboeka_15_16012018.smil?type=m3u8")
check("vit stream knows video from audio", parseVitStream(vitPageHTML)?.video == true)
check("vit stream is absent when the page sets no media", parseVitStream("<html></html>") == nil)
check("vit page title drops the site suffix", parseVitPageTitle(vitPageHTML) == "Alt um djór")

let vitEpisodes = parseVitEpisodes(vitPageHTML)
check("vit episodes parse", vitEpisodes.count == 2)
check("vit episodes read sid and title",
      vitEpisodes.first?.sid == "100105" && vitEpisodes.first?.title == "Kúlubøkan Klára")
check("vit episodes read the publish date", vitEpisodes.first?.date != nil)
check("vit episodes use the original image",
      vitEpisodes.first?.image?.absoluteString == "https://kvf.fo/sites/default/files/kuluboka.jpg")
check("vit episodes tolerate a missing image", vitEpisodes.last?.image == nil)

// Favourites persist as JSON, so both show types have to survive a round trip.
let storedShow = Show(feedID: "123", title: "Dagur og vika", kind: .tv)
let storedVit = VitShow(path: "/vit/sending/sv/alt-um-djor", title: "Alt um djór")
check(
    "a favourite show survives encode/decode",
    (try? JSONDecoder().decode([Show].self, from: JSONEncoder().encode([storedShow]))) == [storedShow])
check(
    "a favourite VIT show survives encode/decode",
    (try? JSONDecoder().decode([VitShow].self, from: JSONEncoder().encode([storedVit]))) == [storedVit])

// MARK: podcast feed

let feedXML = """
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
  <channel>
    <title>Dagur &amp; Vika</title>
    <itunes:image href="https://kvf.fo/img.jpg"/>
    <item>
      <title>Dagur &amp; Vika 17.08.2026</title>
      <guid>https://kvf.fo/node/1?sid=98765</guid>
      <pubDate>Sun, 17 Aug 2026 19:00:00 +0000</pubDate>
      <itunes:duration>00:28:30</itunes:duration>
      <description>&lt;p&gt;Tíðindi   úr Føroyum&lt;/p&gt;</description>
      <enclosure url="https://vod.kringvarp.fo/x/dagur.mp4" type="video/mp4" length="1"/>
    </item>
    <item>
      <title>Uttan fjølmiðil</title>
    </item>
  </channel>
</rss>
"""

do {
    let show = try parseFeed(feedID: "123", xml: Data(feedXML.utf8))
    check("feed reads the channel title", show.title == "Dagur & Vika")
    check("feed reads the artwork", show.image?.absoluteString == "https://kvf.fo/img.jpg")
    check("feed skips items without an enclosure", show.episodes.count == 1)
    check("feed detects video as tv", show.kind == .tv && show.episodes.first?.kind == .tv)

    let episode = show.episodes[0]
    check("feed takes the episode id from sid", episode.id == "98765")
    check("feed parses HH:MM:SS durations", episode.durationSec == 1710)
    check("feed parses pubDate", episode.date != nil)
    check("feed strips markup from descriptions", episode.description == "Tíðindi úr Føroyum")
} catch {
    check("feed parses at all — \(error)", false)
}

do {
    _ = try parseFeed(feedID: "1", xml: Data("<html><body>nope</body></html>".utf8))
    check("feed rejects non-RSS", false)
} catch {
    check("feed rejects non-RSS", true)
}

do {
    _ = try parseFeed(feedID: "1", xml: Data("<rss><channel><<<".utf8))
    check("feed rejects malformed XML", false)
} catch {
    check("feed rejects malformed XML", true)
}

// SAX delivers CDATA through a separate callback from ordinary text.
let cdataFeed = """
<rss><channel><title>Rás</title>
<item>
  <title>Ein sending</title>
  <description><![CDATA[<p>Nakað  við CDATA</p>]]></description>
  <enclosure url="https://vod.kringvarp.fo/a.m4a" type="audio/mp4"/>
</item>
</channel></rss>
"""
if let cdataShow = try? parseFeed(feedID: "9", xml: Data(cdataFeed.utf8)) {
    check("feed reads a CDATA description",
          cdataShow.episodes.first?.description == "Nakað við CDATA")
    check("feed treats audio enclosures as radio", cdataShow.kind == .radio)
} else {
    check("feed parses a CDATA feed at all", false)
}

// MARK: dates

check("addDays crosses month boundaries", addDays(1, to: "2026-08-31") == "2026-09-01")
check("addDays goes backwards", addDays(-1, to: "2026-01-01") == "2025-12-31")
check("formatGuideDate is Faroese", formatGuideDate("2026-08-18") == "týsdagur 18. august")
check("formatDuration shows hours only when needed", formatDuration(1710) == "28:30" && formatDuration(3661) == "1:01:01")
check("formatDuration hides unknown durations", formatDuration(0).isEmpty)

// `swift run kvf-check --live` also hits the real kvf.fo, to catch a layout
// change the fixtures can't see.
if CommandLine.arguments.contains("--live") {
    print("\nlive kvf.fo:")
    do {
        let shows = try await KVFService.shared.catalogue()
        check("catalogue has shows of both kinds",
              shows.contains { $0.kind == .tv } && shows.contains { $0.kind == .radio })
        print("     \(shows.count) shows")

        if let first = shows.first(where: { $0.kind == .tv }) {
            let detail = try await KVFService.shared.episodes(feedID: first.feedID)
            check("\(first.title) has episodes", !detail.episodes.isEmpty)
            print("     \(detail.episodes.count) episodes, first: \(detail.episodes.first?.title ?? "-")")

            // The artwork rewrite points off the feed's own URL, so prove it resolves.
            if let image = detail.image {
                let (bytes, response) = try await URLSession.shared.data(from: image)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                check("artwork original resolves (\(image.lastPathComponent))", code == 200 && bytes.count > 0)
                print("     \(bytes.count) bytes from \(image.absoluteString)")
            }
        }

        let day = try await KVFService.shared.guideDay(kind: .tv, date: todayDateString())
        check("today's TV guide parses", !day.entries.isEmpty)
        print("     \(day.entries.count) guide entries")

        let vit = try await KVFService.shared.vitShows()
        check("VIT list parses", !vit.isEmpty)
        print("     \(vit.count) VIT shows")

        let featured = try await KVFService.shared.vitFeatured()
        check("VIT front page has a programme with text and artwork",
              featured.contains { !$0.summary.isEmpty && $0.banner != nil })
        for detail in featured {
            print("     \(detail.show.title): \(detail.episodes.first?.date.map(formatDate) ?? "-"), \(detail.summary.prefix(60)), \(detail.banner?.lastPathComponent ?? "-")")
        }

        // A programme with more episodes than fit on one page.
        let long = VitShow(path: "/vit/sending/sv/jolakongur", title: "Jólakongur")
        let began = Date()
        let parts = try await KVFService.shared.vitShow(long).episodes
        check("every episode is listed, not just the first page", parts.count > 12 && Set(parts.map(\.id)).count == parts.count)
        print("     \(parts.count) episodes, \(parts.last?.title ?? "-") last, \(Int(Date().timeIntervalSince(began) * 1000)) ms")

        let newestVit = try await KVFService.shared.newestVitEpisodes()
        check("VIT programmes have dated episodes", newestVit.count > vit.count / 2)

        for kind in [Kind.tv, .radio] {
            let topics = try await KVFService.shared.topics(kind: kind)
            check("KVF's \(kind.rawValue) page has topics", topics.count > 5)
            print("     " + topics.map { "\($0.title) \($0.shows.count)" }.joined(separator: ", "))
        }
        let newestRadio = try await KVFService.shared.newestShows(kind: .radio)
        check("KVF's newest radio programmes parse", newestRadio.count > 3)

        let newest = try await KVFService.shared.newestShows()
        let started = Date()
        let new = await KVFService.shared.newestEpisodes(of: newest, vit: [])
        check("KVF's newest programmes have episodes", !new.isEmpty)
        for episode in arrangeNew(favorites: [], others: new, history: WatchHistory(), now: Date()) {
            print("     \(formatRecentDate(episode.date)): \(episode.item.showTitle) / \(episode.item.title)")
        }
        print("     \(newest.count) listed, \(new.count) read, \(Int(Date().timeIntervalSince(started) * 1000)) ms; left out: "
            + new.filter { !isRecent($0.date) }.map { "\($0.item.showTitle) \(formatDate($0.date))" }.joined(separator: ", "))

        // VIT has no feed: prove the assembled stream URL really resolves to a playlist.
        if let show = vit.first {
            let detail = try await KVFService.shared.vitShow(show)
            check("\(show.title) has VIT episodes", !detail.episodes.isEmpty)

            if let episode = detail.episodes.first {
                let stream = try await KVFService.shared.vitStream(path: show.path, sid: episode.sid)
                let (bytes, response) = try await URLSession.shared.data(from: stream.url)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                let playlist = String(decoding: bytes, as: UTF8.self)
                check(
                    "VIT stream resolves to an HLS playlist (\(episode.title))",
                    code == 200 && playlist.hasPrefix("#EXTM3U"))
                print("     \(detail.episodes.count) episodes, stream: \(stream.url.absoluteString)")
            }
        }
    } catch {
        check("live fetch — \(error.localizedDescription)", false)
    }
}

print(failures == 0 ? "\nall checks passed" : "\n\(failures) check(s) failed")
exit(failures == 0 ? 0 : 1)
