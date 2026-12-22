import SwiftUI
import PDFKit

// MARK: - Model

/// One day of the institution's food menu ("Madplan").
struct DayMenu: Codable, Hashable, Identifiable {
    /// 1 = Monday … 5 = Friday.
    let weekday: Int
    /// The dish, e.g. "Risengrød med kanelsukker og smørklat".
    let lunch: String
    /// The rest of the lunch text ("Hertil brændt grønkålspesto …").
    var lunchExtra: String? = nil
    var afternoon: String? = nil
    var id: Int { weekday }
}

/// A week's menu, read from a PDF attached to a post.
struct WeekMenu: Codable, Hashable, Identifiable {
    let year: Int
    let week: Int
    let days: [DayMenu]
    let postId: Int
    let postTitle: String
    let fileName: String
    let fileURL: URL?
    var id: String { "\(year)-\(week)" }

    /// The calendar date of a weekday (1 = Monday) in this week.
    func date(of weekday: Int) -> Date? {
        var c = DateComponents()
        c.weekOfYear = week
        c.yearForWeekOfYear = year
        c.weekday = weekday % 7 + 1   // Calendar: Sunday = 1
        return MenuParser.iso.date(from: c)
    }

    var attachment: Attachment { Attachment(name: fileName, url: fileURL) }
}

// MARK: - Reading the PDF

enum MenuParser {
    static let iso: Calendar = {
        // The phone's own time zone, so a day's midnight is that day wherever the dates are shown.
        Calendar(identifier: .iso8601)
    }()

    private static let weekdays = ["mandag", "tirsdag", "onsdag", "torsdag", "fredag"]

    /// Reads "Menu uge 51" and the days Monday–Friday with "Frokost:" and "Eftermiddag:".
    /// Nil when the text doesn't look like a food menu.
    static func parse(_ text: String) -> (week: Int?, days: [DayMenu])? {
        // PDFKit gives the dash in "Dish - more" as a soft hyphen (invisible); make every dash a plain one.
        let text = text.replacingOccurrences(of: "[\u{00AD}\u{2010}-\u{2015}\u{2212}]", with: "-", options: .regularExpression)
        let lines = text.replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.count > 2 }   // stray ligature bits ("fi")
        let lower = text.lowercased()
        var week: Int?
        if let m = lower.firstMatch(of: #/(?:menu|madplan|mad)[^\n\d]{0,12}uge\s*(\d{1,2})/#) { week = Int(m.1) }
        else if let m = lower.firstMatch(of: #/\buge\s*(\d{1,2})\b/#) { week = Int(m.1) }

        var days: [Int: [String]] = [:]
        var current: Int?
        for line in lines {
            let letters = line.lowercased().filter { $0.isLetter }
            if line.count <= 24, let i = weekdays.firstIndex(where: { letters.hasPrefix($0) && letters.count <= $0.count + 2 }) {
                current = i + 1
                days[i + 1] = []
                continue
            }
            if let c = current { days[c, default: []].append(line) }
        }
        let parsed: [DayMenu] = days.keys.sorted().compactMap { wd in
            let body = days[wd]!.joined(separator: " ").replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            guard !body.isEmpty else { return nil }
            var lunchPart = body
            var afternoon: String?
            if let r = body.range(of: #"(?i)eftermiddag\s*:"#, options: .regularExpression) {
                lunchPart = String(body[..<r.lowerBound])
                afternoon = clean(String(body[r.upperBound...]))
            }
            if let r = lunchPart.range(of: #"(?i)frokost\s*:"#, options: .regularExpression) {
                lunchPart = String(lunchPart[r.upperBound...])
            }
            let (main, extra) = split(clean(lunchPart))
            guard !main.isEmpty else { return nil }
            return DayMenu(weekday: wd, lunch: main, lunchExtra: extra, afternoon: afternoon?.nilIfEmpty)
        }
        let looksLikeMenu = lower.contains("frokost") || lower.contains("menu") || lower.contains("madplan")
        guard parsed.count >= 3, looksLikeMenu else { return nil }
        return (week, parsed)
    }

    /// "Dish. More words" or "Dish - more words" → ("Dish", "More words").
    static func split(_ s: String) -> (String, String?) {
        // PDFKit drops a lone " - " between words, so a long remark in brackets also starts the extra text.
        let patterns = [#"\.\s+"#, #"\s+-\s*"#, #"\s+\((?=[^)]{25,})"#]
        var cut: Range<String.Index>?
        for p in patterns {
            if let r = s.range(of: p, options: .regularExpression), r.lowerBound < (cut?.lowerBound ?? s.endIndex) { cut = r }
        }
        guard let cut else { return (clean(s), nil) }
        let main = clean(String(s[..<cut.lowerBound]))
        var rest = String(s[cut.lowerBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " .-("))
        if rest.hasSuffix(")") && !rest.contains("(") { rest.removeLast() }
        rest = clean(rest)
        guard !rest.isEmpty else { return (main, nil) }
        return (main, rest.prefix(1).uppercased() + rest.dropFirst())
    }

    static func clean(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\b(\p{L}+) \1\b"#, with: "$1", options: .regularExpression)   // "med med"
        while t.hasSuffix(".") || t.hasSuffix(",") { t.removeLast(); t = t.trimmingCharacters(in: .whitespaces) }
        return t
    }

    /// The year of week `week` closest to `near` (a menu sent in late December can be for week 1).
    static func year(for week: Int, near: Date) -> Int {
        let y = iso.component(.yearForWeekOfYear, from: near)
        return [y - 1, y, y + 1].min { a, b in
            distance(week, a, near) < distance(week, b, near)
        } ?? y
    }

    private static func distance(_ week: Int, _ year: Int, _ near: Date) -> TimeInterval {
        var c = DateComponents()
        c.weekOfYear = week; c.yearForWeekOfYear = year; c.weekday = 2
        guard let d = iso.date(from: c) else { return .infinity }
        return abs(d.timeIntervalSince(near))
    }
}

// MARK: - Store

/// Finds food menus in recent posts' PDFs and keeps them on the phone.
@MainActor @Observable
final class MenuStore {
    static let shared = MenuStore()

    private(set) var menus: [WeekMenu] = []
    private var checked: Set<String> = []
    private var busy = false

    private struct Saved: Codable { var menus: [WeekMenu]; var checked: [String] }
    private var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Demo.isOn ? "menus-demo.json" : "menus.json")
    }

    private init() { load() }

    func load() {
        if Demo.isOn { menus = Demo.menus; checked = []; return }
        guard let data = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Saved.self, from: data) else {
            menus = []; checked = []; return
        }
        menus = s.menus.sorted { ($0.year, $0.week) < ($1.year, $1.week) }
        checked = Set(s.checked)
    }

    /// Forgets the menus (and which PDFs were read) when logging out.
    func didLogOut() {
        if !Demo.isOn { try? FileManager.default.removeItem(at: file) }
        menus = []
        checked = []
    }

    private func save() {
        guard !Demo.isOn else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(Saved(menus: menus, checked: Array(checked))).write(to: file, options: .atomic)
    }

    /// Reads the PDFs of posts from the last 6 weeks that haven't been read before.
    func refresh(posts: [Post]) async {
        guard !Demo.isOn, !busy else { return }
        busy = true
        defer { busy = false }
        let recent = posts.filter { ($0.date ?? .distantPast) > Date.now.addingTimeInterval(-42 * 86_400) }
        for post in recent {
            for a in post.attachments where a.media == nil && a.isLink != true
                && (a.name as NSString).pathExtension.lowercased() == "pdf" {
                let key = "\(post.id):\(a.name)"
                guard !checked.contains(key), let url = a.url else { continue }
                guard let local = try? await AulaAPI.shared.download(url, suggestedName: a.name) else { continue }
                let text = PDFDocument(url: local)?.string ?? ""
                try? FileManager.default.removeItem(at: local)
                checked.insert(key)
                if let (week, days) = MenuParser.parse(text) {
                    let sent = post.date ?? .now
                    let w = week ?? MenuParser.iso.component(.weekOfYear, from: sent.addingTimeInterval(4 * 86_400))
                    let menu = WeekMenu(year: MenuParser.year(for: w, near: sent), week: w, days: days,
                                        postId: post.id, postTitle: post.title, fileName: a.name, fileURL: url)
                    menus.removeAll { $0.id == menu.id }
                    menus.append(menu)
                    menus.sort { ($0.year, $0.week) < ($1.year, $1.week) }
                }
                save()
            }
        }
    }

    /// This week's menu; else the next one; else the latest.
    var current: WeekMenu? {
        let y = MenuParser.iso.component(.yearForWeekOfYear, from: .now)
        let w = MenuParser.iso.component(.weekOfYear, from: .now)
        return menus.first { $0.year == y && $0.week == w }
            ?? menus.first { ($0.year, $0.week) > (y, w) }
            ?? menus.last
    }

    /// Today's lunch, when today is in a menu.
    var today: (WeekMenu, DayMenu)? {
        for m in menus {
            for d in m.days where m.date(of: d.weekday).map({ MenuParser.iso.isDateInToday($0) }) == true {
                return (m, d)
            }
        }
        return nil
    }

    func menu(forPost id: Int) -> WeekMenu? { menus.last { $0.postId == id } }
}

// MARK: - Food photos (Wikimedia Commons)

struct FoodPhoto: Codable, Hashable {
    let url: URL
    let credit: String
}

/// An example photo of a dish from Wikimedia Commons (free to reuse with credit).
/// The dish is translated to English on the phone first: Commons has few Danish captions.
@MainActor
enum FoodPhotos {
    private static var cache: [String: FoodPhoto?] = {
        guard let d = UserDefaults.standard.data(forKey: "foodPhotos"),
              let m = try? JSONDecoder().decode([String: FoodPhoto].self, from: d) else { return [:] }
        return m.mapValues { Optional($0) }
    }()
    private static var running: [String: Task<FoodPhoto?, Never>] = [:]

    /// Dishes whose photo the user said is wrong ("Forkert billede").
    private static var hidden = Set(UserDefaults.standard.stringArray(forKey: "foodPhotosHidden") ?? [])

    static func hide(_ dish: String) {
        hidden.insert(dish.lowercased())
        UserDefaults.standard.set(Array(hidden), forKey: "foodPhotosHidden")
    }

    static func photo(for dish: String) async -> FoodPhoto? {
        let key = dish.lowercased()
        if hidden.contains(key) { return nil }
        if let hit = cache[key] { return hit }
        if let t = running[key] { return await t.value }
        let task = Task { await find(dish) }
        running[key] = task
        let p = await task.value
        running[key] = nil
        cache[key] = p
        if p != nil {
            let found = cache.compactMapValues { $0 }
            UserDefaults.standard.set(try? JSONEncoder().encode(found), forKey: "foodPhotos")
        }
        return p
    }

    private static func find(_ dish: String) async -> FoodPhoto? {
        let english = (try? await PersianTranslator.translate(dish, toEnglish: true)) ?? ""
        // The words a photo must name; the Danish ones when the translation isn't there, so the
        // same-food rule always holds (no photo rather than a wrong one).
        let dishWords = words(english.isEmpty ? dish : english).filter { $0.count >= 3 && !stop.contains($0) && !skip.contains($0) }
        for q in queries(english: english, danish: dish) {
            if let p = await search(q, dishWords: dishWords) { return p }
        }
        return nil
    }

    static let stop: Set<String> = ["and", "a", "an", "the", "of", "in", "on", "side", "with",
                                    "og", "i", "med", "til", "på", "af", "siden", "hertil"]
    static let skip: Set<String> = ["sauce", "short", "small", "baked", "fried", "mixed", "fresh", "served", "homemade", "oven", "roasted", "boiled"]

    static func words(_ s: String) -> [String] {
        s.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { $0.count > 1 }
    }

    /// From the most telling to the widest: "spaghetti pumpkin", "spaghetti", …; "chicken curry" for
    /// "chicken and celery in coconut curry with rice"; the bracketed plain name first when there is one.
    static func queries(english: String, danish: String) -> [String] {
        var out: [String] = []
        if let open = english.firstIndex(of: "("), let close = english[open...].firstIndex(of: ")") {
            let inner = words(String(english[english.index(after: open)..<close])).filter { !stop.contains($0) }
            if !inner.isEmpty { out.append(inner.joined(separator: " ")) }
        }
        let e = words(english.replacingOccurrences(of: #"\([^)]*\)"#, with: " ", options: .regularExpression))
        let w = e.firstIndex(of: "with")
        let before = w.map { Array(e[..<$0]) } ?? e
        let after = w.map { Array(e[($0 + 1)...]) }?.filter { !stop.contains($0) && !skip.contains($0) } ?? []
        let core = before.filter { !stop.contains($0) && !skip.contains($0) }
        if let head = core.first {
            let tail = core.last!
            let withSide = after.first.map { "\(head) \($0)" }
            let headTail = head != tail ? "\(head) \(tail)" : nil
            let coreQ = core.prefix(4).joined(separator: " ")
            out += core.count >= 3 ? [coreQ, headTail, withSide, head].compactMap { $0 }
                                   : [withSide, coreQ, headTail, head].compactMap { $0 }
        }
        let d = words(danish)
        if let m = d.firstIndex(of: "med"), m > 0 { out.append(d[..<m].joined(separator: " ")) }
        else if !d.isEmpty { out.append(d.filter { !stop.contains($0) }.prefix(3).joined(separator: " ")) }
        var seen = Set<String>()
        return out.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private static func stem(_ w: String) -> String { w.count >= 6 ? String(w.dropLast(2)) : w }

    /// The file name has the query's first food word, the dish itself: "spaghetti" in
    /// "Spaghetti_with_tuna.jpg" ("chili con beans" must not take "Coffee_beans.jpg").
    static func relevant(_ title: String, to q: String) -> Bool {
        guard let head = words(q).first(where: { $0.count >= 4 && !skip.contains($0) && !stop.contains($0) }) else { return false }
        return title.lowercased().contains(stem(head))   // "spaghettier" ~ "spaghetti"
    }

    private struct Response: Decodable {
        struct Query: Decodable { let pages: [String: Page]? }
        struct Page: Decodable { let index: Int?; let title: String?; let imageinfo: [Info]? }
        struct Info: Decodable { let thumburl: String?; let extmetadata: Meta? }
        struct Meta: Decodable { let Artist: Value?; let LicenseShortName: Value? }
        struct Value: Decodable { let value: String? }
        let query: Query?
    }

    /// Photos (JPEG) in Commons' food categories first, then any photo; the file name must have the
    /// dish in it, and the one naming most of the dish's words wins.
    private static func search(_ q: String, dishWords: [String]) async -> FoodPhoto? {
        for scope in [" deepcategory:Food filemime:image/jpeg", " filemime:image/jpeg"] {
            var c = URLComponents(string: "https://commons.wikimedia.org/w/api.php")!
            c.queryItems = [
                .init(name: "action", value: "query"), .init(name: "format", value: "json"),
                .init(name: "generator", value: "search"), .init(name: "gsrnamespace", value: "6"),
                .init(name: "gsrlimit", value: "8"), .init(name: "gsrsearch", value: q + scope),
                .init(name: "prop", value: "imageinfo"), .init(name: "iiprop", value: "url|extmetadata"),
                .init(name: "iiurlwidth", value: "800"),
            ]
            guard let url = c.url else { return nil }
            var req = URLRequest(url: url)
            req.setValue("AulaPlus/1.0 (https://github.com/majidkabir/aula-plus)", forHTTPHeaderField: "User-Agent")
            guard let result = try? await URLSession.shared.data(for: req),
                  let r = try? JSONDecoder().decode(Response.self, from: result.0) else { continue }
            func score(_ p: Response.Page) -> Int {
                let t = (p.title ?? "").lowercased()
                return dishWords.filter { t.contains(stem($0)) }.count
            }
            // Only a photo of the same food: the file name must have the dish and, for a dish of
            // several words, at least two of them ("Spaghetti with tuna and pumpkin" for spaghetti
            // with pumpkin sauce). No photo is better than a wrong one.
            let needed = min(2, max(1, dishWords.count))
            let pages = (r.query?.pages?.values.map { $0 } ?? [])
                .filter { relevant($0.title ?? "", to: q) && score($0) >= needed }
                .sorted { (score($0), -($0.index ?? 0)) > (score($1), -($1.index ?? 0)) }
            guard let page = pages.first, let info = page.imageinfo?.first,
                  let thumb = info.thumburl.flatMap(URL.init(string:)) else { continue }
            let artist = HTML.plainText(info.extmetadata?.Artist?.value ?? "")
                .components(separatedBy: " from ").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let license = info.extmetadata?.LicenseShortName?.value ?? ""
            let credit = [artist.isEmpty ? nil : String(artist.prefix(40)), license.isEmpty ? nil : license, "Wikimedia Commons"]
                .compactMap { $0 }.joined(separator: " · ")
            return FoodPhoto(url: thumb, credit: credit)
        }
        return nil
    }
}

/// The dish photo, or a calm placeholder while it loads (or when none was found).
struct FoodPhotoView: View {
    let dish: String
    var showCredit = true
    @State private var photo: FoodPhoto?
    @State private var done = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Rectangle().fill(Color.brand.opacity(0.12))
                .overlay {
                    if photo == nil {
                        Image(systemName: "fork.knife").font(.title2).foregroundStyle(Color.brand.opacity(done ? 0.6 : 0.3))
                    }
                }
                .overlay {
                    if let photo {
                        AsyncImage(url: photo.url, transaction: .init(animation: .easeOut(duration: 0.25))) { phase in
                            if let image = phase.image { image.resizable().scaledToFill() }
                        }
                    }
                }
                .clipped()
            if showCredit, let photo {
                Text(verbatim: String(localized: "Foto: \(photo.credit)"))
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.7), radius: 2)
                    .lineLimit(1)
                    .padding(6)
            }
        }
        .accessibilityHidden(true)
        .contextMenu {
            if showCredit, photo != nil {
                Button(role: .destructive) {
                    FoodPhotos.hide(dish)
                    withAnimation { photo = nil }
                } label: { Label("Forkert billede – skjul det", systemImage: "eye.slash") }
            }
        }
        .task(id: dish) {
            photo = await FoodPhotos.photo(for: dish)
            done = true
        }
    }
}

// MARK: - Screens

/// "Madplan": the week's lunches and afternoon snacks, read from the menu PDF.
struct MenuPlanView: View {
    @Environment(DataStore.self) private var data
    @State private var store = MenuStore.shared
    @State private var shown: String?

    private var menu: WeekMenu? {
        store.menus.first { $0.id == shown } ?? store.current
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let menu {
                        header(menu)
                        dayStrip(menu, proxy: proxy)
                        ForEach(menu.days) { d in
                            MenuDayCard(menu: menu, day: d).id(d.weekday)
                        }
                        AttachmentList(attachments: [menu.attachment])
                        Text("Menuen læses fra PDF'en i opslaget. Billederne er eksempler fra Wikimedia Commons – ikke institutionens mad.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        ContentUnavailableView {
                            Label("Ingen madplan endnu", systemImage: "fork.knife")
                        } description: {
                            Text("Når institutionen lægger ugens menu som PDF i et opslag, vises den her.")
                        }
                        .padding(.top, 60)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .onAppear { scrollToToday(proxy) }
        }
        .themedBackground()
        .navigationTitle("Madplan")
        .toolbar {
            if store.menus.count > 1, let menu {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { step(-1, from: menu) } label: { Image(systemName: "chevron.backward") }
                        .disabled(store.menus.first?.id == menu.id)
                        .accessibilityLabel(Text("Forrige uge"))
                    Button { step(1, from: menu) } label: { Image(systemName: "chevron.forward") }
                        .disabled(store.menus.last?.id == menu.id)
                        .accessibilityLabel(Text("Næste uge"))
                }
            }
        }
        .refreshable {
            await data.posts.load(maxAge: 0)
            await store.refresh(posts: data.posts.value ?? [])
        }
        .task {
            await data.posts.load(maxAge: 300)
            await store.refresh(posts: data.posts.value ?? [])
        }
    }

    private func header(_ m: WeekMenu) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Uge \(m.week)").font(.title2.weight(.heavy))
            Text(verbatim: m.postTitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private func dayStrip(_ m: WeekMenu, proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 6) {
            ForEach(m.days) { d in
                let isToday = m.date(of: d.weekday).map { MenuParser.iso.isDateInToday($0) } ?? false
                Button {
                    withAnimation { proxy.scrollTo(d.weekday, anchor: .top) }
                } label: {
                    Text((m.date(of: d.weekday) ?? .now).formatted(.dateTime.weekday(.abbreviated)).capitalized)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(isToday ? Color.brand : Color.card, in: Capsule())
                        .foregroundStyle(isToday ? Color.onBrand : Color.secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func scrollToToday(_ proxy: ScrollViewProxy) {
        guard let m = menu, let d = m.days.first(where: {
            m.date(of: $0.weekday).map { MenuParser.iso.isDateInToday($0) } ?? false
        }) else { return }
        Task { try? await Task.sleep(for: .milliseconds(250)); proxy.scrollTo(d.weekday, anchor: .top) }
    }

    private func step(_ delta: Int, from m: WeekMenu) {
        guard let i = store.menus.firstIndex(where: { $0.id == m.id }) else { return }
        let j = min(max(i + delta, 0), store.menus.count - 1)
        withAnimation { shown = store.menus[j].id }
    }
}

struct MenuDayCard: View {
    let menu: WeekMenu
    let day: DayMenu

    private var date: Date? { menu.date(of: day.weekday) }
    private var isToday: Bool { date.map { MenuParser.iso.isDateInToday($0) } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FoodPhotoView(dish: day.lunch)
                .frame(height: isToday ? 180 : 130)
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 4) {
                        Text((date ?? .now).formatted(.dateTime.weekday(.wide).day().month(.abbreviated)).capitalized)
                        if isToday { Text("· I dag").foregroundStyle(Color.brand) }
                    }
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
                    .padding(10)
                }
            VStack(alignment: .leading, spacing: 4) {
                Label("Frokost", systemImage: "fork.knife")
                    .font(.caption.weight(.bold)).foregroundStyle(Color.brand)
                Text(day.lunch).font(.headline)
                if let extra = day.lunchExtra { Text(extra).font(.subheadline).foregroundStyle(.secondary) }
                if let pm = day.afternoon {
                    Divider().padding(.vertical, 4)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "carrot.fill").foregroundStyle(.orange).accessibilityHidden(true)
                        Text("Eftermiddag: \(pm)").font(.subheadline)
                    }
                }
                TranslateButton(html: [day.lunch, day.lunchExtra, day.afternoon.map { "Eftermiddag: \($0)" }]
                    .compactMap { $0 }.joined(separator: "\n"))
                    .padding(.top, 2)
            }
            .padding(14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay {
            if isToday {
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Color.brand, lineWidth: 2)
            }
        }
        .shadow(color: .cardShadow, radius: 14, x: 0, y: 6)
        .accessibilityElement(children: .combine)
    }
}

/// Today screen: today's lunch, when a menu has it.
struct TodayMenuCard: View {
    @State private var store = MenuStore.shared

    var body: some View {
        if let day = store.today?.1 {
            NavigationLink(value: Route.menu) {
                HStack(spacing: 12) {
                    FoodPhotoView(dish: day.lunch, showCredit: false)
                        .frame(width: 76, height: 76)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Frokost i dag", systemImage: "fork.knife")
                            .font(.caption.weight(.bold)).foregroundStyle(Color.brand)
                        Text(day.lunch).font(.headline).lineLimit(2).foregroundStyle(.primary)
                        if let pm = day.afternoon {
                            Text("Eftermiddag: \(pm)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .cardStyle(padding: 12)
            }
            .buttonStyle(.plain)
        }
    }
}

/// In a menu post: "Se ugens madplan".
struct MenuPostBanner: View {
    let post: Post
    @State private var store = MenuStore.shared

    var body: some View {
        if let menu = store.menu(forPost: post.id) {
            NavigationLink(value: Route.menu) {
                HStack(spacing: 10) {
                    HStack(spacing: -10) {
                        ForEach(menu.days.prefix(4)) { d in
                            FoodPhotoView(dish: d.lunch, showCredit: false)
                                .frame(width: 34, height: 34)
                                .clipShape(Circle())
                                .overlay(Circle().strokeBorder(Color.card, lineWidth: 2))
                        }
                    }
                    Text("Se ugens madplan").font(.subheadline.weight(.bold)).foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(Color.brand)
                }
                .padding(12)
                .background(Color.brand.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }
}
