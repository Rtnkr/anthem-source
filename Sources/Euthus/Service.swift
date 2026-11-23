import Foundation

/// One step of a service, as in Proclaim's service order. Songs and decks point into the library, so editing a song
/// edits it in every plan that uses it.
struct ServiceItem: Identifiable, Codable, Equatable {
    /// `timerStart` / `timerStop`: cues with nothing to show. Reaching one starts or stops the stage-screen countdown.
    enum Kind: String, Codable { case section, song, deck, scripture, sermon, countdown, media, timerStart, timerStop }
    var id = UUID()
    var kind: Kind
    var title: String
    var refID: UUID? = nil
    var verses: VerseRef? = nil
    /// Decks: seconds per slide. While live the deck advances on its own and loops (an announcement loop).
    /// Sections: seconds per picture or slide for the whole section ("Pre-service loop"): its pictures, videos and decks play
    /// one after another and start again from the top.
    /// Start-timer cues: the length of the countdown.
    var seconds: Int? = nil
    /// Countdowns only: the start time it counts down to.
    var until: Date? = nil
    /// Media only: the picture or video file (dragged in from the Media panel).
    var media: String? = nil
    /// Songs and decks: a picture or video behind this item's slides in this service only (beats the Media panel pick).
    var background: String? = nil
    /// The name shown in this plan only (nil: the library title).
    var label: String? = nil

    var isCue: Bool { kind == .timerStart || kind == .timerStop }
}

/// Plans are kept per service date, keyed "yyyy-MM-dd".
enum ServicePlan {
    static func key(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Today if it is Sunday, otherwise the coming Sunday.
    static func upcomingSunday(from date: Date = Date()) -> Date {
        let cal = Calendar.current
        let day = cal.startOfDay(for: date)
        let ahead = (8 - cal.component(.weekday, from: day)) % 7   // weekday 1 = Sunday
        return cal.date(byAdding: .day, value: ahead, to: day) ?? day
    }

    /// The most recent earlier plan that has items, copied with fresh ids ("Copy last week").
    static func copyLatest(before key: String, in plans: [String: [ServiceItem]]) -> [ServiceItem] {
        guard let last = plans.filter({ $0.key < key && !$0.value.isEmpty }).keys.max() else { return [] }
        return plans[last]!.map { var i = $0; i.id = UUID(); return i }
    }

    /// The next (delta 1) or previous (delta -1) item after `index` that has something to show; sections are headers.
    static func neighbour(of index: Int, _ delta: Int, in items: [ServiceItem]) -> Int? {
        var j = index + delta
        while items.indices.contains(j) {
            if items[j].kind != .section { return j }
            j += delta
        }
        return nil
    }

    /// Moving from `index`: the cues passed on the way (forward only, they fire) and the item landed on.
    static func step(from index: Int, _ delta: Int, in items: [ServiceItem]) -> (cues: [Int], to: Int?) {
        var cues: [Int] = [], j = index
        while let n = neighbour(of: j, delta, in: items) {
            guard items[n].isCue else { return (cues, n) }
            if delta > 0 { cues.append(n) }
            j = n
        }
        return (cues, nil)
    }

    /// The section header an item sits under.
    static func sectionIndex(of index: Int, in items: [ServiceItem]) -> Int? {
        guard items.indices.contains(index) else { return nil }
        return stride(from: index, through: 0, by: -1).first { items[$0].kind == .section }
    }

    /// The pictures, videos and decks of a looping section (header has seconds), in order.
    static func loopMembers(ofSection h: Int, in items: [ServiceItem]) -> [Int] {
        guard items.indices.contains(h), items[h].kind == .section, (items[h].seconds ?? 0) > 0 else { return [] }
        let end = items[(h + 1)...].firstIndex { $0.kind == .section } ?? items.endIndex
        return Array((h + 1)..<end).filter { [.media, .deck].contains(items[$0].kind) }
    }

    /// In a looping section: the item after `index`, wrapping back to the section's first.
    static func loopNext(after index: Int, in items: [ServiceItem]) -> Int? {
        guard let h = sectionIndex(of: index, in: items) else { return nil }
        let m = loopMembers(ofSection: h, in: items)
        guard let k = m.firstIndex(of: index) else { return nil }
        return m[(k + 1) % m.count]
    }

    /// "4:59" to go, "1:04:59" past an hour, "0:00" once it is time.
    static func countdown(to until: Date?, now: Date = Date()) -> String {
        let t = max(0, Int(((until ?? now).timeIntervalSince(now)).rounded(.up)))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }

    /// `at` (hour and minute) on the plan's date.
    static func time(_ hour: Int, _ minute: Int, on date: Date) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: date) ?? date
    }

    /// `VC_PLANTEST=1`
    static func selfTest() -> Bool {
        var ok = true
        func check(_ c: Bool, _ name: String) { if !c { ok = false; print("plan FAIL:", name) } }
        let cal = Calendar.current
        let sat = cal.date(from: DateComponents(year: 2026, month: 11, day: 14, hour: 22))!
        let sun = cal.date(from: DateComponents(year: 2026, month: 11, day: 15, hour: 9))!
        check(key(upcomingSunday(from: sat)) == "2026-11-15", "saturday → next day")
        check(key(upcomingSunday(from: sun)) == "2026-11-15", "sunday → same day")
        let a = ServiceItem(kind: .song, title: "A"), s = ServiceItem(kind: .section, title: "Service"), b = ServiceItem(kind: .deck, title: "B")
        let items = [a, s, b]
        check(neighbour(of: 0, 1, in: items) == 2, "next skips a section")
        check(neighbour(of: 2, -1, in: items) == 0, "previous skips a section")
        check(neighbour(of: 2, 1, in: items) == nil, "nothing after the last item")
        let plans = ["2026-11-01": [a], "2026-11-08": items, "2026-11-22": [b]]
        let copy = copyLatest(before: "2026-11-15", in: plans)
        check(copy.map(\.title) == ["A", "Service", "B"], "copies the latest earlier plan")
        check(copy.first?.id != a.id, "copy gets fresh ids")
        check(copyLatest(before: "2026-11-01", in: plans).isEmpty, "no earlier plan")
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 15, hour: 9, minute: 55))!
        check(countdown(to: time(10, 0, on: now), now: now) == "5:00", "countdown five minutes")
        check(countdown(to: time(11, 0, on: now), now: now.addingTimeInterval(-0.5)) == "1:05:01", "countdown past an hour, rounds up")
        check(countdown(to: time(9, 0, on: now), now: now) == "0:00", "countdown never negative")
        var loop = ServiceItem(kind: .section, title: "Pre-service loop"); loop.seconds = 8
        let p1 = ServiceItem(kind: .media, title: "p1"), d1 = ServiceItem(kind: .deck, title: "d1"), sg = ServiceItem(kind: .song, title: "s")
        let looped = [loop, p1, sg, d1, ServiceItem(kind: .section, title: "Worship"), b]
        check(loopNext(after: 1, in: looped) == 3, "loop skips a song")
        check(loopNext(after: 3, in: looped) == 1, "loop wraps to the section's first")
        check(loopNext(after: 5, in: looped) == nil, "a section without seconds does not loop")
        check(loopNext(after: 1, in: [s, p1]) == nil, "seconds off: no loop")
        let go = ServiceItem(kind: .timerStart, title: "Start"), halt = ServiceItem(kind: .timerStop, title: "Stop")
        let cued = [a, go, s, halt, b, go]
        check(step(from: 0, 1, in: cued) == ([1, 3], 4), "forward passes and fires both cues")
        check(step(from: 4, -1, in: cued) == ([], 0), "back skips cues without firing")
        check(step(from: 4, 1, in: cued) == ([5], nil), "a cue at the end still fires")
        check(loopNext(after: 1, in: [loop, p1, go, d1]) == 3, "loop ignores cues")
        return ok
    }
}
