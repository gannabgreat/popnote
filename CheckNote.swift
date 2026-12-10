// CheckNote.swift — 맥북 떠 있는 메모장(체크리스트·작업 목록·주기 알림·AI 사용량).
// 2026-12-09 사용자 [맥북에 glidenote 같은 앱 만들자. 체크리스트 넣고 알람도 주기적으로 뜨게 하고 작업목록도 만들고 ai 사용량도 뜨게 하자].
// 기능은 비슷하게, 이름·그림은 우리 것. 사용법은 README.md.
//
// - 메뉴 막대 ☑︎ 아이콘(남은 할 일 수) 클릭 또는 ⌃⌥Space 로 창 열고 닫기. 창은 늘 위(📌 끄면 보통 창).
// - 작업(메모) 여러 개를 폴더로 묶는다. ⌘1~9 로 바꾸기, ⌘N 새 작업, 작업 삭제는 목록에서(확인 받음).
// - 줄 맨 앞에 "[] " 를 치거나 ⌘L 로 그 줄을 체크 항목으로. Return 새 줄, 빈 줄에서 ⌫ 는 줄 지우기.
// - 주기 알림: 남은 할 일이 있으면 N분마다 macOS 알림(밤 11시~아침 8시는 쉼). 알림을 누르면 창이 뜬다.
// - AI 사용량: Claude Code 로그인 토큰(Keychain 「Claude Code-credentials」)으로 5시간·주간 한도를 2분마다 읽어 창 아래에.
//   토큰은 메모리에서만 쓰고 어디에도 안 적는다. 못 읽으면 「못 읽음」으로 보인다(0% 로 숨기지 않는다).
// 저장: ~/Library/Application Support/CheckNote/notes.json (바꿀 때마다 1초 뒤 저장, 직전본 notes.json.bak).
import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI
import UserNotifications

// MARK: - 데이터

// 줄 모양(12/9 사용자 가가 메뉴: 제목·글머리·대시·번호·체크리스트·본문)
enum Kind: String, Codable { case body, heading, bullet, dash, number, check }

struct Item: Identifiable, Equatable {
    var id = UUID()
    var text = ""
    var kind: Kind = .body
    var done = false
    var check: Bool { get { kind == .check } set { kind = newValue ? .check : .body } }
}

extension Item: Codable {
    enum CodingKeys: String, CodingKey { case id, text, kind, check, done }
    init(text: String, check: Bool) { self.init(text: text, kind: check ? .check : .body) }
    // 예전 저장본(kind 없이 check 만)도 읽힌다
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? false
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? ((try c.decodeIfPresent(Bool.self, forKey: .check) ?? false) ? .check : .body)
    }
    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(text, forKey: .text); try c.encode(kind, forKey: .kind)
        try c.encode(check, forKey: .check); try c.encode(done, forKey: .done)
    }
}

struct Note: Identifiable, Equatable {
    var id = UUID()
    var title = "새 작업"
    var folder: UUID
    var items: [Item] = [Item()]
    var updated = Date()
    var favorite = false
    var open: [Item] { items.filter { $0.check && !$0.done && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty } }
}

extension Note: Codable {
    enum CodingKeys: String, CodingKey { case id, title, folder, items, updated, favorite }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        folder = try c.decode(UUID.self, forKey: .folder)
        items = try c.decodeIfPresent([Item].self, forKey: .items) ?? [Item()]
        updated = try c.decodeIfPresent(Date.self, forKey: .updated) ?? Date()
        favorite = try c.decodeIfPresent(Bool.self, forKey: .favorite) ?? false
    }
}

struct Folder: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
}

// 알람(2026-12-09 사용자 [내가 설정한 시간에 울리게]·[그냥 아에 알람기능을 추가해버리자])
struct Alarm: Codable, Identifiable, Equatable {
    var id = UUID()
    var hour = 9
    var minute = 0
    var label = ""
    var days: [Int] = []        // 요일 1=일 … 7=토. 비어 있으면 한 번만(울리면 꺼짐)
    var on = true
    static let dayNames = ["일", "월", "화", "수", "목", "금", "토"]
    var timeText: String { String(format: "%@ %d:%02d", hour < 12 ? "오전" : "오후", hour % 12 == 0 ? 12 : hour % 12, minute) }
    var daysText: String {
        if days.isEmpty { return "한 번" }
        let d = Set(days)
        if d.count == 7 { return "매일" }
        if d == [2, 3, 4, 5, 6] { return "평일" }
        if d == [1, 7] { return "주말" }
        return days.sorted().map { Alarm.dayNames[$0 - 1] }.joined(separator: " ")
    }
    func next(after t: Date) -> Date? {
        let cal = Calendar.current
        var comp = DateComponents(); comp.hour = hour; comp.minute = minute; comp.second = 0
        if days.isEmpty { return cal.nextDate(after: t, matching: comp, matchingPolicy: .nextTime) }
        return days.compactMap { d -> Date? in var c = comp; c.weekday = d; return cal.nextDate(after: t, matching: c, matchingPolicy: .nextTime) }.min()
    }
}

struct Settings: Codable, Equatable {
    var fontSize: Double = 15
    var pinned = true
    var alarmMinutes = 60          // 0 = 끔
    var quietNight = true          // 23~8시 알림 쉼
    var notch = true               // 노치에 마우스를 올리면 위에서 내려온다(끄면 떠 있는 창)
    var notchPinned = false        // 노치 모드 📌 = 마우스가 나가도 안 접힘
    var savedAlarm = 60            // 리마인더를 끄기 전 주기(켜면 되돌린다)
    var alarms: [Alarm] = []
    var current: UUID?

    init() {}
    // 예전 저장본에 없는 칸이 있어도 읽히게(없으면 기본값) — 못 읽으면 메모가 새 파일로 갈린다
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? 15
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? true
        alarmMinutes = try c.decodeIfPresent(Int.self, forKey: .alarmMinutes) ?? 60
        quietNight = try c.decodeIfPresent(Bool.self, forKey: .quietNight) ?? true
        notch = try c.decodeIfPresent(Bool.self, forKey: .notch) ?? true
        notchPinned = try c.decodeIfPresent(Bool.self, forKey: .notchPinned) ?? false
        savedAlarm = try c.decodeIfPresent(Int.self, forKey: .savedAlarm) ?? 60
        alarms = try c.decodeIfPresent([Alarm].self, forKey: .alarms) ?? []
        current = try c.decodeIfPresent(UUID.self, forKey: .current)
    }
}

struct Store: Codable, Equatable {
    var folders: [Folder]
    var notes: [Note]
    var settings = Settings()

    static func fresh() -> Store {
        let f = Folder(name: "기본 폴더")
        var n = Note(title: "체크리스트", folder: f.id)
        n.items = [Item(text: "", check: true)]
        var s = Store(folders: [f], notes: [n])
        s.settings.current = n.id
        return s
    }
}

// MARK: - 상태

@MainActor
final class Model: ObservableObject {
    static let shared = Model()
    @Published var store: Store { didSet { scheduleSave() } }
    @Published var folderTab: UUID?          // nil = 남은 할 일
    @Published var usage5: (pct: Double, reset: Date?)?
    @Published var usage7: (pct: Double, reset: Date?)?
    @Published var usageError: String?
    @Published var usageChecked: Date?
    @Published var ag: [AGPool] = []          // 안티그래비티 Gemini 한도 [5시간, 주간]
    @Published var agStale = false            // 앱이 꺼져 있어 마지막 값을 보여 주는 중
    @Published var agChecked: Date?
    @Published var notchMode = false
    @Published var expanded = true            // 노치에서 펼쳐짐(부드러운 스프링은 SwiftUI 가 그린다 — 창 크기 애니메이션은 끊겼다)          // 노치 모드면 위 모서리가 메뉴 막대로 휘어 들어가는 모양

    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/CheckNote")
    var file: URL { dir.appendingPathComponent("notes.json") }
    private var saveWork: DispatchWorkItem?
    // 마지막 리마인더 시각 — 앱을 다시 켤 때마다 0부터 세면 자주 재시작할 때 영영 안 울린다(12/9). 그래서 저장해 둔다.
    var lastAlarm: Date = (UserDefaults.standard.object(forKey: "lastAlarm") as? Date) ?? Date() {
        didSet { UserDefaults.standard.set(lastAlarm, forKey: "lastAlarm") }
    }
    nonisolated static func log(_ s: String) {
        let u = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/state/macbook-bot/checknote.log")
        let line = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withInternetDateTime]) + " " + s + "\n"
        if let h = try? FileHandle(forWritingTo: u) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
        else { try? line.data(using: .utf8)!.write(to: u) }
    }

    init() {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/CheckNote/notes.json")
        if let d = try? Data(contentsOf: url) {
            do { store = try JSONDecoder.iso.decode(Store.self, from: d) }
            catch {
                // 못 읽으면 덮어쓰지 않게 원본을 옆으로 빼 둔다
                let bad = url.deletingLastPathComponent().appendingPathComponent("notes.broken-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.copyItem(at: url, to: bad)
                store = .fresh()
            }
        } else { store = .fresh() }
        if store.folders.isEmpty { store.folders = [Folder(name: "기본 폴더")] }
        if store.notes.isEmpty { store.notes = Store.fresh().notes.map { var n = $0; n.folder = store.folders[0].id; return n } }
        if current == nil { store.settings.current = store.notes.first?.id }
        folderTab = current?.folder ?? store.folders.first?.id
    }

    func scheduleSave() {
        saveWork?.cancel()
        let snapshot = store
        let w = DispatchWorkItem { [dir, file] in
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            guard let d = try? JSONEncoder.iso.encode(snapshot) else { return }
            if FileManager.default.fileExists(atPath: file.path) {
                let bak = file.appendingPathExtension("bak")
                try? FileManager.default.removeItem(at: bak)
                try? FileManager.default.copyItem(at: file, to: bak)
            }
            try? d.write(to: file, options: .atomic)
        }
        saveWork = w
        DispatchQueue.global().asyncAfter(deadline: .now() + 1, execute: w)
    }

    var current: Note? { store.notes.first { $0.id == store.settings.current } }
    var currentIndex: Int? { store.notes.firstIndex { $0.id == store.settings.current } }
    var openCount: Int { store.notes.reduce(0) { $0 + $1.open.count } }
    func notes(in folder: UUID) -> [Note] { store.notes.filter { $0.folder == folder } }

    func select(_ id: UUID) { store.settings.current = id; folderTab = current?.folder; timerPage = false }
    // 첫 페이지 = 알람·타이머(12/9 사용자 [첫번째 페이지는 항상 타이머이게]) — 메모 페이지 맨 앞에서 한 번 더 넘기면 여기
    @Published var timerPage = false

    func newNote() {
        let folder = folderTab ?? current?.folder ?? store.folders[0].id
        let n = Note(folder: folder)
        store.notes.append(n)
        select(n.id)
    }

    func deleteCurrent() {
        guard let i = currentIndex else { return }
        let folder = store.notes[i].folder
        store.notes.remove(at: i)
        if store.notes.isEmpty { store.notes.append(Note(title: "체크리스트", folder: folder)) }
        let next = notes(in: folder).first ?? store.notes[0]
        select(next.id)
    }

    func newFolder(_ name: String) {
        let f = Folder(name: name.isEmpty ? "새 폴더" : name)
        store.folders.append(f)
        folderTab = f.id
    }

    func deleteFolder(_ id: UUID) {
        guard store.folders.count > 1, let i = store.folders.firstIndex(where: { $0.id == id }) else { return }
        let to = store.folders[i == 0 ? 1 : 0].id
        for k in store.notes.indices where store.notes[k].folder == id { store.notes[k].folder = to }
        store.folders.remove(at: i)
        folderTab = to
    }

    // 마지막으로 글을 쓰던 줄(메뉴를 누르면 포커스가 빠져서 따로 기억)
    @Published var lastFocus: UUID?

    // 선택한 줄들(글상자에서 여러 줄을 잡았으면 전부)
    var selIds: [UUID] = []

    func applyKind(_ k: Kind) {
        guard let n = currentIndex, !store.notes[n].items.isEmpty else { return }
        let items = store.notes[n].items
        var ids = selIds.filter { id in items.contains { $0.id == id } }
        if ids.isEmpty { ids = [items.first { $0.id == lastFocus }?.id ?? items[items.count - 1].id] }
        let first = items.first { $0.id == ids[0] }!
        let to: Kind = (first.kind == k && k != .body) ? .body : k
        for i in store.notes[n].items.indices where ids.contains(store.notes[n].items[i].id) {
            store.notes[n].items[i].kind = to
            if to != .check { store.notes[n].items[i].done = false }
        }
        refocus = ids[0]
    }
    @Published var refocus: UUID?      // 메뉴를 누른 뒤 글상자로 입력을 되돌린다

    // 두 손가락으로 옆으로 넘기기 — 같은 폴더 안 다음·이전 작업(12/9 사용자)
    @Published var swipeDir = 1
    func swipe(_ d: Int) {
        Model.log("swipe \(d) page=\(timerPage ? "timer" : current?.title ?? "-")")
        if timerPage {
            guard d > 0, let cur = current, let first = notes(in: cur.folder).first else { NSSound.beep(); return }
            swipeDir = d
            withAnimation(.easeOut(duration: 0.2)) { select(first.id) }
            return
        }
        guard let cur = current else { return }
        let list = notes(in: cur.folder)
        guard let i = list.firstIndex(where: { $0.id == cur.id }) else { return }
        let j = i + d
        if j < 0 { swipeDir = d; withAnimation(.easeOut(duration: 0.2)) { timerPage = true }; return }
        guard j < list.count else { NSSound.beep(); return }
        swipeDir = d
        withAnimation(.easeOut(duration: 0.2)) { select(list[j].id) }
    }

    func toggleFavorite() { if let i = currentIndex { store.notes[i].favorite.toggle() } }

    func toggleReminder() {
        if store.settings.alarmMinutes > 0 { store.settings.savedAlarm = store.settings.alarmMinutes; store.settings.alarmMinutes = 0 }
        else { store.settings.alarmMinutes = store.settings.savedAlarm > 0 ? store.settings.savedAlarm : 60; lastAlarm = Date() }
    }

    // 지금 폴더 안 n번째(⌘n)
    func selectShortcut(_ n: Int) {
        let list = notes(in: current?.folder ?? store.folders[0].id)
        if n - 1 < list.count { select(list[n - 1].id) }
    }

    // MARK: AI 사용량
    // 사용량 표시(usage-bar)와 같은 캐시 파일을 나눠 쓴다 — 두 앱이 따로 부르면 429(요청 제한)가 난다(12/9 실측).
    // 캐시가 110초 안이면 그걸 쓰고, 429·네트워크 실패면 15분 안의 캐시로 버틴다(그때는 ⚠︎ 표시).
    nonisolated static let cacheURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/state/macbook-bot/claude_usage.json")

    nonisolated static func parse(_ data: Data) -> ((Double, Date?), (Double, Date?))? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let f = j["five_hour"] as? [String: Any], let w = j["seven_day"] as? [String: Any],
              let fp = (f["utilization"] as? NSNumber)?.doubleValue, let wp = (w["utilization"] as? NSNumber)?.doubleValue else { return nil }
        return ((fp, date(f["resets_at"])), (wp, date(w["resets_at"])))
    }

    nonisolated static func cached(maxAge: TimeInterval) -> (Data, Date)? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: cacheURL.path),
              let m = a[.modificationDate] as? Date, Date().timeIntervalSince(m) < maxAge,
              let d = try? Data(contentsOf: cacheURL), parse(d) != nil else { return nil }
        return (d, m)
    }

    func apply(_ d: Data, at: Date, error: String?) {
        guard let (f, w) = Model.parse(d) else { return }
        usage5 = (f.0, f.1); usage7 = (w.0, w.1); usageChecked = at; usageError = error
    }

    func refreshUsage(force: Bool = false) {
        refreshAG()
        if !force, let (d, at) = Model.cached(maxAge: 110) { apply(d, at: at, error: nil); return }
        guard let tok = Model.claudeToken() else { usageError = "Keychain 에서 Claude 로그인 못 읽음"; return }
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!, timeoutInterval: 15)
        req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        req.setValue("checknote", forHTTPHeaderField: "User-Agent")
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        URLSession.shared.dataTask(with: req) { data, resp, err in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let good = err == nil && code == 200 && data.flatMap(Model.parse) != nil
            if good, let data {
                try? FileManager.default.createDirectory(at: Model.cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: Model.cacheURL, options: .atomic)
            }
            let why = err?.localizedDescription ?? (code == 429 ? "요청 제한(429)" : "HTTP \(code)")
            DispatchQueue.main.async {
                if good, let data { self.apply(data, at: Date(), error: nil) }
                else if let (d, at) = Model.cached(maxAge: 900) { self.apply(d, at: at, error: why) }
                else { self.usage5 = nil; self.usage7 = nil; self.usageError = why }
            }
        }.resume()
    }

    nonisolated static func claudeToken() -> String? {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
        let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        guard p.terminationStatus == 0,
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let o = j["claudeAiOauth"] as? [String: Any] else { return nil }
        return o["accessToken"] as? String
    }

    // MARK: 안티그래비티 사용량 (2026-12-09)
    // 공개 API 가 없다. 앱이 켜져 있을 때 같이 도는 language_server 에 RetrieveUserQuotaSummary 를 묻는다.
    // 답 = 묶음(Gemini Models / Claude and GPT models)마다 5h·weekly 버킷의 remainingFraction·resetTime. 여기선 Gemini 묶음만 쓴다(사용자 12/9).
    // 포트·CSRF 값은 앱이 ~/.gemini/antigravity/daemon/hub_<port>.json 에 남긴다(값은 어디에도 옮겨 적지 않는다).
    nonisolated static let agCacheURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/state/macbook-bot/antigravity_usage.json")

    nonisolated static func agFetch() -> Data? {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity/daemon")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil))?
            .filter { $0.lastPathComponent.hasPrefix("hub_") && $0.pathExtension == "json" } ?? []
        for f in files {
            guard let d = try? Data(contentsOf: f), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let pid = (j["pid"] as? NSNumber)?.int32Value, kill(pid, 0) == 0,
                  let port = (j["httpPort"] as? NSNumber)?.intValue, let tok = j["csrfToken"] as? String,
                  let url = URL(string: "http://127.0.0.1:\(port)/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary") else { continue }
            var req = URLRequest(url: url, timeoutInterval: 8)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
            req.setValue(tok, forHTTPHeaderField: "X-Codeium-Csrf-Token")
            req.httpBody = #"{"metadata":{"ideName":"antigravity","extensionName":"antigravity","locale":"ko"}}"#.data(using: .utf8)
            let sem = DispatchSemaphore(value: 0); var out: Data?
            URLSession.shared.dataTask(with: req) { data, resp, _ in
                if (resp as? HTTPURLResponse)?.statusCode == 200 { out = data }
                sem.signal()
            }.resume()
            _ = sem.wait(timeout: .now() + 9)
            if let out, let pools = agParse(out), !pools.isEmpty {
                let rows = pools.map { ["name": $0.name, "used": $0.used, "reset": $0.reset.map { ISO8601DateFormatter().string(from: $0) } ?? ""] as [String: Any] }
                return try? JSONSerialization.data(withJSONObject: ["pools": rows])
            }
        }
        return nil
    }

    // Gemini 묶음의 5h·weekly 버킷 → [5시간, 주간] (쓴 %)
    nonisolated static func agParse(_ data: Data) -> [AGPool]? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let r = j["response"] as? [String: Any], let gs = r["groups"] as? [[String: Any]] else { return nil }
        let bs = gs.flatMap { ($0["buckets"] as? [[String: Any]]) ?? [] }
            .filter { (($0["bucketId"] as? String) ?? "").hasPrefix("gemini") }
        func pool(_ w: String, _ name: String) -> AGPool? {
            guard let b = bs.first(where: { ($0["window"] as? String) == w }) else { return nil }
            let frac = (b["remainingFraction"] as? NSNumber)?.doubleValue ?? 0   // 다 쓰면 필드가 빠진다 → 0
            return AGPool(name: name, used: max(0, min(100, (1 - frac) * 100)), reset: date(b["resetTime"]))
        }
        let out = [pool("5h", "5시간"), pool("weekly", "주간")].compactMap { $0 }
        return out.isEmpty ? nil : out
    }

    nonisolated static func agCacheParse(_ d: Data) -> [AGPool]? {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let rows = j["pools"] as? [[String: Any]] else { return nil }
        let p: [AGPool] = rows.compactMap { r in
            guard let n = r["name"] as? String, let u = (r["used"] as? NSNumber)?.doubleValue else { return nil }
            return AGPool(name: n, used: u, reset: date(r["reset"]))
        }
        return p.contains { $0.name == "5시간" } ? p : nil   // 예전 형식(Gemini/Claude 묶음) 캐시는 버린다
    }

    func refreshAG() {
        DispatchQueue.global(qos: .utility).async {
            let fresh = Model.agFetch()
            if let fresh {
                try? FileManager.default.createDirectory(at: Model.agCacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fresh.write(to: Model.agCacheURL, options: .atomic)
            }
            let old = fresh == nil ? (try? Data(contentsOf: Model.agCacheURL)) : nil
            let at = fresh == nil ? ((try? FileManager.default.attributesOfItem(atPath: Model.agCacheURL.path))?[.modificationDate] as? Date) : Date()
            DispatchQueue.main.async {
                if let fresh, let p = Model.agCacheParse(fresh) { self.ag = p; self.agStale = false; self.agChecked = at }
                else if let old, let p = Model.agCacheParse(old) { self.ag = p; self.agStale = true; self.agChecked = at }
                else { self.ag = []; self.agStale = true }
            }
        }
    }

    nonisolated static func date(_ s: Any?) -> Date? {
        guard let s = s as? String else { return nil }
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }

    // MARK: 알람·타이머
    // 앱이 늘 켜져 있으니(launchd) 앱 안 타이머로 울린다. 알림 권한이 꺼져 있어도 노치 창 배너 + 소리로 울린다.
    @Published var ringing: String?                 // 울리는 중인 알람 이름
    @Published var timerEnd: Date? = UserDefaults.standard.object(forKey: "timerEnd") as? Date {
        didSet { UserDefaults.standard.set(timerEnd, forKey: "timerEnd") }
    }
    @Published var timerTotal: Double = UserDefaults.standard.double(forKey: "timerTotal") {
        didSet { UserDefaults.standard.set(timerTotal, forKey: "timerTotal") }
    }
    private var fireTimers: [Timer] = []
    private var soundTimer: Timer?
    private var lastAlarms: [Alarm] = []

    func alarmsChanged() {
        guard store.settings.alarms != lastAlarms else { return }
        lastAlarms = store.settings.alarms
        reschedule()
    }

    func reschedule() {
        fireTimers.forEach { $0.invalidate() }; fireTimers = []
        let now = Date()
        for a in store.settings.alarms where a.on {
            guard let at = a.next(after: now) else { continue }
            add(at) { [weak self] in self?.alarmFired(a.id, due: at) }
        }
        if let end = timerEnd {
            if end <= now { if now.timeIntervalSince(end) < 600 { timerFired() } else { timerEnd = nil } }
            else { add(end) { [weak self] in self?.timerFired() } }
        }
    }

    private func add(_ at: Date, _ f: @escaping @MainActor () -> Void) {
        let t = Timer(fire: at, interval: 0, repeats: false) { _ in MainActor.assumeIsolated { f() } }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        fireTimers.append(t)
    }

    func alarmFired(_ id: UUID, due: Date) {
        guard let i = store.settings.alarms.firstIndex(where: { $0.id == id }) else { reschedule(); return }
        let a = store.settings.alarms[i]
        if a.days.isEmpty { store.settings.alarms[i].on = false }
        // 잠자기 등으로 15분 넘게 늦었으면 울리지 않는다(지난 알람이 깨자마자 울리는 것 방지)
        if Date().timeIntervalSince(due) < 900 { ring(a.label.isEmpty ? "알람 · \(a.timeText)" : a.label, sub: a.timeText) }
        else { Model.log("알람 건너뜀(늦음): \(a.timeText)") }
        lastAlarms = store.settings.alarms
        reschedule()
    }

    func timerFired() {
        let min = Int((timerTotal / 60).rounded())
        timerEnd = nil
        ring("타이머 끝", sub: min > 0 ? "\(min)분" : nil)
        reschedule()
    }

    func startTimer(minutes: Double) {
        guard minutes > 0 else { return }
        timerTotal = minutes * 60
        timerEnd = Date().addingTimeInterval(minutes * 60)
        reschedule()
    }
    func cancelTimer() { timerEnd = nil; reschedule() }

    func ring(_ title: String, sub: String?) {
        Model.log("알람 울림: \(title)")
        ringing = title
        let c = UNMutableNotificationContent()
        c.title = "⏰ " + title; if let sub { c.body = sub }
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil)) { _ in }
        PanelController.shared.ringShow()
        soundTimer?.invalidate()
        var n = 0
        NSSound(named: "Glass")?.play()
        let t = Timer(timeInterval: 2.5, repeats: true) { t in
            MainActor.assumeIsolated {
                n += 1
                if n >= 24 || Model.shared.ringing == nil { t.invalidate(); return }   // 1분 울리고 소리만 멈춤(배너는 남음)
                NSSound(named: "Glass")?.play()
            }
        }
        RunLoop.main.add(t, forMode: .common); soundTimer = t
    }

    func stopRing() {
        ringing = nil; soundTimer?.invalidate(); soundTimer = nil
        PanelController.shared.ringEnded()
    }

    func snooze(_ minutes: Double = 5) {
        let t = ringing ?? "알람"
        stopRing()
        timerTotal = minutes * 60
        timerEnd = Date().addingTimeInterval(minutes * 60)
        Model.log("다시 알림 \(Int(minutes))분: \(t)")
        reschedule()
    }

    // MARK: 주기 알림
    func alarmTick() {
        let m = store.settings.alarmMinutes
        guard m > 0, Date().timeIntervalSince(lastAlarm) >= Double(m * 60) else { return }
        let h = Calendar.current.component(.hour, from: Date())
        if store.settings.quietNight && (h >= 23 || h < 8) { return }
        lastAlarm = Date()
        let open = store.notes.flatMap { n in n.open.map { (n.title, $0.text) } }
        guard !open.isEmpty else { Model.log("리마인더: 남은 할 일 없음 — 안 보냄"); return }
        let c = UNMutableNotificationContent()
        c.title = "남은 할 일 \(open.count)개"
        c.body = open.prefix(4).map { "• \($0.1)" }.joined(separator: "\n") + (open.count > 4 ? "\n… 외 \(open.count - 4)개" : "")
        c.sound = .default
        let n = open.count
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil)) { err in
            Model.log(err.map { "리마인더 보내기 실패: \($0.localizedDescription)" } ?? "리마인더 보냄(\(n)개)")
        }
    }
}

extension JSONDecoder { static let iso: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }() }
extension JSONEncoder { static let iso: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted]; return e }() }

// MARK: - 화면

let accent = Color(red: 0.25, green: 0.52, blue: 1.0)

enum Pop { case format, more, settings }

struct RootView: View {
    @ObservedObject var m = Model.shared
    @State var showList = false
    @State var confirmDelete = false
    @State var pop: Pop?

    var body: some View {
        VStack(spacing: 0) {
            header
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 0) {
                    if m.timerPage {
                        TimerPage()
                            .transition(.asymmetric(insertion: .move(edge: .leading).combined(with: .opacity), removal: .opacity))
                    } else if let i = m.currentIndex {
                        Editor(note: $m.store.notes[i], fontSize: m.store.settings.fontSize)
                            .id(m.store.notes[i].id)
                            .transition(.asymmetric(insertion: .move(edge: m.swipeDir > 0 ? .trailing : .leading).combined(with: .opacity),
                                                    removal: .opacity))
                    }
                    pageDots
                    UsageFooter()
                }
                if let r = m.ringing {
                    RingBanner(title: r).padding(.horizontal, 12).padding(.top, 6)
                        .frame(maxWidth: .infinity, alignment: .top)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if pop != nil {
                    Color.black.opacity(0.001).contentShape(Rectangle()).onTapGesture { pop = nil }
                    popCard.padding(.trailing, 10).transition(.scale(scale: 0.96, anchor: .topTrailing).combined(with: .opacity))
                }
            }
            .clipped()
        }
        .padding(.horizontal, m.notchMode ? NotchShape.ear : 0)
        .background(Color.black)
        .clipShape(m.notchMode ? AnyShape(NotchShape()) : AnyShape(RoundedRectangle(cornerRadius: 16)))
        // 12/9 사용자 [커질때 좀 부드럽게] — 노치에서 위쪽 가운데를 기준으로 스프링으로 펼친다
        .scaleEffect(x: m.expanded ? 1 : 0.5, y: m.expanded ? 1 : 0.15, anchor: .top)
        .opacity(m.expanded ? 1 : 0)
        .preferredColorScheme(.dark)
        .background(shortcuts)
        .animation(.easeOut(duration: 0.12), value: pop)
        .animation(.easeOut(duration: 0.2), value: m.ringing)
        .alert("이 작업을 지울까?", isPresented: $confirmDelete) {
            Button("지우기", role: .destructive) { m.deleteCurrent() }
            Button("취소", role: .cancel) {}
        } message: { Text("「\(m.current?.title ?? "")」 — 되돌릴 수 없다(직전 저장본 notes.json.bak 은 남는다).") }
        .onChange(of: pop) { _, p in PanelController.shared.menuOpen = p != nil }
    }

    var header: some View {
        HStack(spacing: 6) {
            if m.timerPage {
                Text("알람·타이머").font(.system(size: m.store.settings.fontSize + 5, weight: .bold))
            } else if let i = m.currentIndex {
                TextField("제목", text: $m.store.notes[i].title)
                    .textFieldStyle(.plain)
                    .font(.system(size: m.store.settings.fontSize + 5, weight: .bold))
            }
            Spacer(minLength: 4)
            if let end = m.timerEnd, !m.timerPage {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(TimerPage.left(end.timeIntervalSince(ctx.date)))
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                }
                .padding(.horizontal, 8).frame(height: 24)
                .background(Capsule().fill(accent.opacity(0.22)))
                .onTapGesture { m.swipeDir = -1; withAnimation(.easeOut(duration: 0.2)) { m.timerPage = true } }
                .help("타이머 — 누르면 알람·타이머 페이지")
            }
            circle(on: showList) { Image(systemName: "list.bullet").font(.system(size: 14)) } tap: { pop = nil; showList.toggle() }
                .popover(isPresented: $showList, arrowEdge: .bottom) { NoteList(close: { showList = false }, askDelete: { confirmDelete = true }) }
                .help("작업 목록 ⌘0")
            circle(on: pop == .format) { HStack(alignment: .lastTextBaseline, spacing: 0) { Text("가").font(.system(size: 14, weight: .bold)); Text("가").font(.system(size: 10, weight: .bold)) } }
                tap: { pop = pop == .format ? nil : .format }
                .help("줄 모양")
            let pinOn = m.store.settings.notch ? m.store.settings.notchPinned : m.store.settings.pinned
            circle(on: pinOn) { Image(systemName: pinOn ? "pin.fill" : "pin").font(.system(size: 14)) } tap: {
                if m.store.settings.notch { m.store.settings.notchPinned.toggle() } else { m.store.settings.pinned.toggle() }
                PanelController.shared.applyPin()
            }.help(m.store.settings.notch ? "고정(마우스가 나가도 안 접힘)" : "늘 위에 띄우기")
            circle(on: pop == .more || pop == .settings) { Image(systemName: "ellipsis.circle").font(.system(size: 16)) }
                tap: { pop = pop == nil ? .more : nil }
                .help("더 보기")
        }
        .padding(.leading, 18).padding(.trailing, 10).padding(.top, m.notchMode ? 6 : 10).padding(.bottom, 4)
    }

    func circle<L: View>(on: Bool, @ViewBuilder _ label: () -> L, tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            label().frame(width: 30, height: 30)
                .foregroundStyle(on ? Color.white : Color.secondary)
                .background(Circle().fill(Color.white.opacity(on ? 0.16 : 0)))
                .contentShape(Circle())
        }.buttonStyle(.plain)
    }

    var pageDots: some View {
        let list = m.current.map { m.notes(in: $0.folder) } ?? []
        return HStack(spacing: 6) {
            Image(systemName: "alarm.fill").font(.system(size: 7))
                .foregroundStyle(Color.white.opacity(m.timerPage ? 0.75 : 0.22))
                .onTapGesture { m.swipeDir = -1; withAnimation(.easeOut(duration: 0.2)) { m.timerPage = true } }
            if !list.isEmpty {
                ForEach(list) { n in
                    Circle().fill(Color.white.opacity(n.id == m.store.settings.current && !m.timerPage ? 0.75 : 0.22)).frame(width: 6, height: 6)
                        .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { m.select(n.id) } }
                }
            }
        }.frame(height: 14)
    }

    @ViewBuilder var popCard: some View {
        switch pop {
        case .format: FormatMenu(close: { pop = nil })
        case .more: MoreMenu(close: { pop = nil }, settings: { pop = .settings }, list: { pop = nil; showList = true })
        case .settings: SettingsCard(back: { pop = .more })
        case nil: EmptyView()
        }
    }

    // 보이지 않는 단축키 버튼
    var shortcuts: some View {
        ZStack {
            Button("") { m.newNote() }.keyboardShortcut("n", modifiers: .command)
            // ⌘⌫ 작업 삭제 단축키는 뺐다 — 12/9 [왜 backspace가 안되니]: 그냥 ⌫ 에도 삭제 확인이 걸려 창이 닫혔다(실측)
            Button("") { PanelController.shared.hide() }.keyboardShortcut("w", modifiers: .command)
            Button("") { if m.ringing != nil { m.stopRing() } else if pop != nil { pop = nil } else { PanelController.shared.hide() } }.keyboardShortcut(.escape, modifiers: [])
            Button("") { pop = nil; showList.toggle() }.keyboardShortcut("0", modifiers: .command)
            Button("") { pop = nil; showList.toggle() }.keyboardShortcut("o", modifiers: .command)
            Button("") { pop = .settings }.keyboardShortcut(",", modifiers: .command)
            Button("") { m.toggleFavorite() }.keyboardShortcut("s", modifiers: [.command, .shift])
            Button("") { m.applyKind(.heading) }.keyboardShortcut("1", modifiers: [.command, .option])
            Button("") { m.applyKind(.bullet) }.keyboardShortcut("7", modifiers: [.command, .shift])
            Button("") { m.applyKind(.dash) }.keyboardShortcut("8", modifiers: [.command, .shift])
            Button("") { m.applyKind(.number) }.keyboardShortcut("9", modifiers: [.command, .shift])
            Button("") { m.applyKind(.check) }.keyboardShortcut("l", modifiers: [.command, .shift])
            Button("") { m.applyKind(.check) }.keyboardShortcut("l", modifiers: .command)
            Button("") { m.applyKind(.body) }.keyboardShortcut("0", modifiers: [.command, .option])
            ForEach(1..<10) { n in
                Button("") { m.selectShortcut(n) }.keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: .command)
            }
        }.opacity(0).frame(width: 0, height: 0)
    }
}

// MARK: 메뉴 카드(12/9 사용자 화면 [이렇게 뜨게 해] — 어두운 둥근 카드, 줄마다 둥근 칸, 오른쪽에 키 모양)

struct Card<C: View>: View {
    @ViewBuilder var content: C
    var body: some View {
        VStack(spacing: 6) { content }
            .padding(8)
            .frame(width: 272)
            .background(RoundedRectangle(cornerRadius: 18).fill(Color(white: 0.11)))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.08)))
            .shadow(color: .black.opacity(0.5), radius: 12, y: 6)
    }
}

struct Keycaps: View {
    let keys: [String]
    var body: some View {
        HStack(spacing: 3) {
            ForEach(keys, id: \.self) { k in
                Text(k).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    .frame(minWidth: 18, minHeight: 18)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white.opacity(0.12)))
            }
        }
    }
}

struct MenuRow<Icon: View>: View {
    var icon: Icon
    var title: String
    var sub: String? = nil
    var keys: [String] = []
    var shortcutText: String? = nil
    var on = false
    var color: Color = .primary
    var action: () -> Void
    @State var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                icon.frame(width: 22).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(color)
                    if let sub { Text(sub).font(.system(size: 10)).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 6)
                if on { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(accent) }
                if !keys.isEmpty { Keycaps(keys: keys) }
                if let shortcutText { Text(shortcutText).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 12).frame(height: sub == nil ? 34 : 42)
            .background(RoundedRectangle(cornerRadius: 11).fill(Color.white.opacity(hover ? 0.11 : 0.06)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct FormatMenu: View {
    @ObservedObject var m = Model.shared
    var close: () -> Void
    var body: some View {
        let cur = m.current?.items.first { $0.id == m.lastFocus }?.kind
        Card {
            row(Text("H").font(.system(size: 14, weight: .heavy)), "제목", ["⌘", "⌥", "1"], .heading, cur)
            row(Image(systemName: "list.bullet"), "글머리 기호 목록", ["⌘", "⇧", "7"], .bullet, cur)
            row(Image(systemName: "list.dash"), "대시 목록", ["⌘", "⇧", "8"], .dash, cur)
            row(Image(systemName: "list.number"), "번호 목록", ["⌘", "⇧", "9"], .number, cur)
            row(Image(systemName: "checklist"), "체크리스트", ["⌘", "⇧", "L"], .check, cur)
            row(Image(systemName: "text.alignleft"), "본문", ["⌘", "⌥", "0"], .body, cur)
        }
    }
    func row<I: View>(_ icon: I, _ t: String, _ keys: [String], _ k: Kind, _ cur: Kind?) -> some View {
        MenuRow(icon: icon, title: t, keys: keys, on: cur == k) { m.applyKind(k); close() }
    }
}

struct MoreMenu: View {
    @ObservedObject var m = Model.shared
    var close: () -> Void
    var settings: () -> Void
    var list: () -> Void
    var body: some View {
        let fav = m.current?.favorite ?? false
        let on = m.store.settings.alarmMinutes > 0
        Card {
            MenuRow(icon: Image(systemName: fav ? "star.fill" : "star"), title: fav ? "즐겨찾기에서 빼기" : "즐겨찾기에 추가", shortcutText: "⇧⌘S") { m.toggleFavorite(); close() }
            Divider().padding(.horizontal, 4)
            MenuRow(icon: Image(systemName: "plus"), title: "새 작업", shortcutText: "⌘N") { m.newNote(); close() }
            MenuRow(icon: Image(systemName: "macwindow"), title: "작업창", shortcutText: "⌘0") { list() }
            MenuRow(icon: Image(systemName: "gearshape"), title: "설정", shortcutText: "⌘,") { settings() }
            Divider().padding(.horizontal, 4)
            MenuRow(icon: Image(systemName: on ? "bell" : "bell.slash"), title: on ? "리마인더 끄기" : "리마인더 켜기",
                    sub: on ? "현재 켜짐 · \(Self.every(m.store.settings.alarmMinutes))마다" : "현재 꺼짐") { m.toggleReminder() }
        }
    }
    static func every(_ m: Int) -> String { m % 60 == 0 ? "\(m / 60)시간" : "\(m)분" }
}

// 첫 페이지 — 왼쪽 타이머, 오른쪽 알람
struct TimerPage: View {
    @ObservedObject var m = Model.shared
    @State var newTime = Calendar.current.date(bySettingHour: (Calendar.current.component(.hour, from: Date()) + 1) % 24, minute: 0, second: 0, of: Date()) ?? Date()
    @State var newLabel = ""
    @State var newDays: Set<Int> = []
    @State var customMin = ""

    static func left(_ t: Double) -> String {
        let s = max(0, Int(t.rounded(.up)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            timer.frame(width: 170)
            Divider()
            alarms
        }
        .font(.system(size: 12))
        .toggleStyle(.switch).controlSize(.small)
        .padding(.horizontal, 18).padding(.top, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    var timer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("타이머", systemImage: "timer").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            if let end = m.timerEnd {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let left = end.timeIntervalSince(ctx.date)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Self.left(left)).font(.system(size: 36, weight: .semibold).monospacedDigit())
                        ProgressView(value: max(0, min(1, 1 - left / max(1, m.timerTotal)))).tint(accent)
                    }
                }
                Button("취소") { m.cancelTimer() }
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach([5.0, 10, 25, 50], id: \.self) { v in
                        Button { m.startTimer(minutes: v) } label: {
                            Text("\(Int(v))분").font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 28)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)))
                        }.buttonStyle(.plain)
                    }
                }
                HStack(spacing: 5) {
                    TextField("분", text: $customMin).textFieldStyle(.roundedBorder).frame(width: 50).onSubmit { startCustom() }
                    Button("시작") { startCustom() }.disabled(Double(customMin) == nil)
                }
            }
        }
    }

    var alarms: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("알람", systemImage: "alarm").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if m.store.settings.alarms.isEmpty { Text("알람 없음").foregroundStyle(.secondary) }
                    ForEach($m.store.settings.alarms) { $a in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(a.timeText).font(.system(size: 15, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(a.on ? Color.primary : Color.secondary)
                                Text([a.label, a.daysText].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Toggle("", isOn: $a.on).labelsHidden()
                            Button { m.store.settings.alarms.removeAll { $0.id == a.id } } label: { Image(systemName: "trash") }
                                .buttonStyle(.plain).foregroundStyle(.secondary)
                        }
                    }
                }
            }.frame(maxHeight: .infinity)
            Divider()
            HStack(spacing: 6) {
                DatePicker("", selection: $newTime, displayedComponents: .hourAndMinute).labelsHidden().datePickerStyle(.field)
                TextField("이름(선택)", text: $newLabel).textFieldStyle(.roundedBorder)
            }
            HStack(spacing: 3) {
                ForEach(1...7, id: \.self) { d in
                    let on = newDays.contains(d)
                    Text(Alarm.dayNames[d - 1]).font(.system(size: 11, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .background(RoundedRectangle(cornerRadius: 6).fill(on ? accent.opacity(0.5) : Color.white.opacity(0.07)))
                        .onTapGesture { if on { newDays.remove(d) } else { newDays.insert(d) } }
                        .help(newDays.isEmpty ? "요일을 안 고르면 한 번만 울린다" : "고른 요일마다")
                }
                Spacer(minLength: 4)
                Button("추가") { addAlarm() }
            }.padding(.bottom, 4)
        }
    }

    func startCustom() {
        guard let v = Double(customMin), v > 0 else { return }
        m.startTimer(minutes: v); customMin = ""
    }

    func addAlarm() {
        let c = Calendar.current.dateComponents([.hour, .minute], from: newTime)
        m.store.settings.alarms.append(Alarm(hour: c.hour ?? 9, minute: c.minute ?? 0, label: newLabel.trimmingCharacters(in: .whitespaces), days: newDays.sorted()))
        m.store.settings.alarms.sort { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
        newLabel = ""; newDays = []
    }
}

struct RingBanner: View {
    @ObservedObject var m = Model.shared
    var title: String
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "alarm.fill").font(.system(size: 18)).foregroundStyle(.orange)
                .symbolEffect(.bounce, options: .repeating)
            Text(title).font(.system(size: 14, weight: .bold)).lineLimit(2)
            Spacer(minLength: 4)
            Button("5분 뒤") { m.snooze(5) }
            Button("끄기") { m.stopRing() }.keyboardShortcut(.defaultAction)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(white: 0.16)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.orange.opacity(0.5)))
        .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
    }
}

struct SettingsCard: View {
    @ObservedObject var m = Model.shared
    var back: () -> Void
    var body: some View {
        Card {
            HStack {
                Button(action: back) { Image(systemName: "chevron.left") }.buttonStyle(.plain).foregroundStyle(.secondary)
                Text("설정").font(.system(size: 13, weight: .bold))
                Spacer()
            }.padding(.horizontal, 6).padding(.top, 2)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    labeled("리마인더 주기") {
                        Picker("", selection: $m.store.settings.alarmMinutes) {
                            Text("끔").tag(0); Text("15분").tag(15); Text("30분").tag(30); Text("1시간").tag(60); Text("2시간").tag(120); Text("3시간").tag(180)
                        }.labelsHidden().frame(width: 90)
                    }
                    Toggle("밤 11시~아침 8시 리마인더 쉬기", isOn: $m.store.settings.quietNight)
                    Toggle("노치에 마우스 올리면 열기", isOn: Binding(get: { m.store.settings.notch },
                                                             set: { m.store.settings.notch = $0; PanelController.shared.modeChanged() }))
                    labeled("글자 크기") {
                        Picker("", selection: $m.store.settings.fontSize) {
                            Text("작게").tag(13.0); Text("보통").tag(15.0); Text("크게").tag(18.0); Text("아주 크게").tag(22.0)
                        }.labelsHidden().frame(width: 100)
                    }
                    HStack {
                        Button("리마인더 시험") { m.lastAlarm = .distantPast; let q = m.store.settings.quietNight; m.store.settings.quietNight = false; m.alarmTick(); m.store.settings.quietNight = q }
                        Button("사용량 새로고침") { m.refreshUsage(force: true) }
                    }
                    HStack {
                        Button("저장 폴더 열기") { NSWorkspace.shared.open(m.dir) }
                        Button("종료") { NSApp.terminate(nil) }
                    }
                }
                .font(.system(size: 12))
                .toggleStyle(.switch).controlSize(.small)
                .padding(.horizontal, 8).padding(.bottom, 4)
            }.frame(maxHeight: 210)
        }
    }
    func labeled<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack { Text(t); Spacer(); c() }
    }
}

// MARK: 편집기 — 메모 하나 = 글상자 하나
// 12/10 사용자 [줄단위 선택 하게 하지 말고 글짜단위로 선택 가능하게 해]·[메모장처럼]: 줄마다 입력칸이던 것을 NSTextView 하나로 바꿨다.
// 문단(줄) 하나 = Item 하나. 글은 글상자가 정본이고, 줄 모양(체크·글머리·번호…)과 id 는 문단마다 meta 로 따로 든다.
// 모양 표시(○ ✓ • – 1.)는 문단 왼쪽 들여쓰기 자리에 직접 그리고, 체크 표시는 그 자리를 누르면 바뀐다.
final class NoteTextView: NSTextView {
    var meta: [Item] = []
    var fs: CGFloat = 15
    var onToggle: ((Int) -> Void)?

    var indentW: CGFloat { fs + 12 }
    func indent(_ k: Kind) -> CGFloat { k == .body || k == .heading ? 0 : indentW }

    func paraRanges() -> [NSRange] {
        let ns = string as NSString
        var out: [NSRange] = [], start = 0
        while true {
            let r = ns.range(of: "\n", range: NSRange(location: start, length: ns.length - start))
            if r.location == NSNotFound { out.append(NSRange(location: start, length: ns.length - start)); break }
            out.append(NSRange(location: start, length: r.location - start)); start = r.location + 1
        }
        return out
    }
    func para(at loc: Int) -> Int {
        let rs = paraRanges()
        return rs.lastIndex { $0.location <= loc } ?? 0
    }

    func font(_ k: Kind) -> NSFont { k == .heading ? .boldSystemFont(ofSize: fs + 5) : .systemFont(ofSize: fs) }
    func attrs(_ it: Item) -> [NSAttributedString.Key: Any] {
        let ps = NSMutableParagraphStyle()
        ps.firstLineHeadIndent = indent(it.kind); ps.headIndent = indent(it.kind)
        ps.paragraphSpacing = 5; ps.paragraphSpacingBefore = it.kind == .heading ? 4 : 0
        var a: [NSAttributedString.Key: Any] = [.font: font(it.kind), .paragraphStyle: ps,
                                                .foregroundColor: it.done ? NSColor.gray : NSColor(white: 0.95, alpha: 1)]
        a[.strikethroughStyle] = it.done ? NSUnderlineStyle.single.rawValue : 0
        a[.strikethroughColor] = NSColor.gray
        return a
    }

    func restyle() {
        guard let ts = textStorage, !hasMarkedText() else { return }
        let rs = paraRanges()
        while meta.count < rs.count { meta.append(Item(kind: meta.last.map { $0.kind == .heading ? .body : $0.kind } ?? .body)) }
        if meta.count > rs.count { meta.removeLast(meta.count - rs.count) }
        ts.beginEditing()
        for (i, r) in rs.enumerated() {
            let full = NSRange(location: r.location, length: min(r.length + 1, ts.length - r.location))
            if full.length > 0 { ts.setAttributes(attrs(meta[i]), range: full) }
        }
        ts.endEditing()
        updateTyping()
        needsDisplay = true
    }

    func updateTyping() {
        let i = para(at: selectedRange().location)
        if i < meta.count { typingAttributes = attrs(meta[i]) }
    }

    var lineH: CGFloat { layoutManager?.defaultLineHeight(for: font(.body)) ?? fs * 1.2 }

    // 문단 i 의 첫 줄 자리(글상자 안 좌표)
    func firstLine(_ i: Int, _ rs: [NSRange]) -> NSRect? {
        guard let lm = layoutManager, i < rs.count else { return nil }
        let r = rs[i], len = (string as NSString).length
        if r.location >= len {
            if len == 0 { lm.ensureLayout(for: textContainer!) }
            let x = lm.extraLineFragmentRect
            return x.height > 0 ? x : nil
        }
        lm.ensureLayout(forCharacterRange: NSRange(location: r.location, length: 1))
        return lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: r.location), effectiveRange: nil)
    }

    func markerBox(_ line: NSRect) -> NSRect {
        let d = fs + 1, o = textContainerOrigin
        let cy = o.y + line.minY + lineH / 2 + (line.height > lineH + 1 && meta.isEmpty ? 0 : 0)
        return NSRect(x: o.x + (indentW - d) / 2, y: cy - d / 2, width: d, height: d)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let rs = paraRanges()
        var num = 0
        for (i, _) in rs.enumerated() where i < meta.count {
            let k = meta[i].kind
            num = k == .number ? num + 1 : 0
            guard k != .body && k != .heading, let line = firstLine(i, rs) else { continue }
            let box = markerBox(line)
            switch k {
            case .check:
                let d = box.width
                let c = NSColor(red: 0.25, green: 0.52, blue: 1.0, alpha: 1)
                if meta[i].done {
                    c.setFill(); NSBezierPath(ovalIn: box).fill()
                    let p = NSBezierPath(); p.lineWidth = 1.8; p.lineCapStyle = .round; p.lineJoinStyle = .round
                    p.move(to: NSPoint(x: box.minX + d * 0.28, y: box.midY))
                    p.line(to: NSPoint(x: box.minX + d * 0.44, y: box.midY + d * 0.17))
                    p.line(to: NSPoint(x: box.minX + d * 0.73, y: box.midY - d * 0.2))
                    NSColor.white.setStroke(); p.stroke()
                } else {
                    c.setStroke(); let p = NSBezierPath(ovalIn: box.insetBy(dx: 0.75, dy: 0.75)); p.lineWidth = 1.5; p.stroke()
                }
            default:
                let t = k == .bullet ? "•" : k == .dash ? "–" : "\(num)."
                let f: NSFont = k == .number ? .monospacedDigitSystemFont(ofSize: fs, weight: .regular) : (k == .bullet ? .boldSystemFont(ofSize: fs) : .systemFont(ofSize: fs))
                let a = NSAttributedString(string: t, attributes: [.font: f, .foregroundColor: NSColor.secondaryLabelColor])
                let sz = a.size()
                let x = k == .number ? textContainerOrigin.x + indentW - 4 - sz.width : box.midX - sz.width / 2
                a.draw(at: NSPoint(x: x, y: box.midY - sz.height / 2))
            }
        }
    }

    // 체크 표시 자리를 누르면 체크/해제
    func checkHit(_ p: NSPoint) -> Int? {
        let rs = paraRanges()
        for i in rs.indices where i < meta.count && meta[i].kind == .check {
            if let line = firstLine(i, rs), markerBox(line).insetBy(dx: -5, dy: -4).contains(p) { return i }
        }
        return nil
    }

    override func mouseDown(with e: NSEvent) {
        if let i = checkHit(convert(e.locationInWindow, from: nil)) { onToggle?(i); return }
        super.mouseDown(with: e)
    }
}

struct Editor: NSViewRepresentable {
    @Binding var note: Note
    var fontSize: Double

    func makeCoordinator() -> Coord { Coord(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let sv = NSScrollView()
        sv.drawsBackground = false; sv.hasVerticalScroller = false; sv.hasHorizontalScroller = false
        sv.automaticallyAdjustsContentInsets = false; sv.horizontalScrollElasticity = .none
        let tv = NoteTextView(usingTextLayoutManager: false)
        tv.fs = fontSize
        tv.isRichText = false; tv.importsGraphics = false; tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false; tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false; tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false; tv.isGrammarCheckingEnabled = false
        tv.drawsBackground = false
        tv.insertionPointColor = .white
        tv.textContainerInset = NSSize(width: 14, height: 4)
        tv.textContainer?.lineFragmentPadding = 4
        tv.isVerticallyResizable = true; tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.minSize = .zero; tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.delegate = context.coordinator
        tv.onToggle = { [weak coord = context.coordinator] i in coord?.toggle(i) }
        sv.documentView = tv
        context.coordinator.tv = tv
        context.coordinator.load(note)
        if note.items.count == 1 && note.items[0].text.isEmpty {
            DispatchQueue.main.async { tv.window?.makeFirstResponder(tv) }
        }
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        let c = context.coordinator
        c.parent = self
        guard let tv = c.tv else { return }
        if tv.fs != fontSize { tv.fs = fontSize; tv.restyle() }
        if note.items != c.pushed {
            let texts = note.items.map(\.text), mine = c.pushed.map(\.text)
            if texts == mine && note.items.map(\.id) == c.pushed.map(\.id) {
                tv.meta = note.items; c.pushed = note.items; tv.restyle()     // 모양만 바뀜(메뉴·단축키)
            } else { c.load(note) }
        }
        if let f = Model.shared.refocus, note.items.contains(where: { $0.id == f }) {
            DispatchQueue.main.async { Model.shared.refocus = nil; tv.window?.makeFirstResponder(tv) }
        }
    }

    final class Coord: NSObject, NSTextViewDelegate {
        var parent: Editor
        weak var tv: NoteTextView?
        var pushed: [Item] = []
        init(_ p: Editor) { parent = p }

        func load(_ n: Note) {
            guard let tv else { return }
            let items = n.items.isEmpty ? [Item()] : n.items
            tv.meta = items
            tv.string = items.map(\.text).joined(separator: "\n")
            tv.restyle()
            pushed = items
            tv.undoManager?.removeAllActions(withTarget: tv.textStorage as Any)
        }

        func push() {
            guard let tv else { return }
            let rs = tv.paraRanges(), ns = tv.string as NSString
            while tv.meta.count < rs.count { tv.meta.append(Item()) }
            if tv.meta.count > rs.count { tv.meta.removeLast(tv.meta.count - rs.count) }
            var items = tv.meta
            for (i, r) in rs.enumerated() { items[i].text = ns.substring(with: r) }
            tv.meta = items
            pushed = items
            if parent.note.items != items { parent.note.items = items; parent.note.updated = Date() }
        }

        // 글이 바뀌기 직전: 줄바꿈이 생기고 없어지는 만큼 meta 를 맞춘다
        func textView(_ textView: NSTextView, shouldChangeTextIn r: NSRange, replacementString s: String?) -> Bool {
            guard let tv, let s else { return true }
            let rs = tv.paraRanges()
            let a = tv.para(at: r.location), b = tv.para(at: r.location + r.length)
            let k = s.reduce(0) { $1 == "\n" || $1 == "\r\n" || $1 == "\r" ? $0 + 1 : $0 }
            guard a < tv.meta.count, b < tv.meta.count else { return true }
            var mid: [Item] = [tv.meta[a]]
            let base = tv.meta[a]
            for _ in 0..<k { mid.append(Item(kind: base.kind == .heading ? .body : base.kind)) }
            // 문단 맨 앞에서 Return = 빈 줄이 위에 생기고 원래 줄은 아래로
            if k > 0, r.length == 0, r.location == rs[a].location, rs[a].length > 0, s.allSatisfy({ $0 == "\n" }) {
                mid = Array(mid.dropFirst()) + [base]
            }
            tv.meta.replaceSubrange(a...b, with: mid)
            return true
        }

        func textDidChange(_ n: Notification) {
            guard let tv else { return }
            if !tv.hasMarkedText() { applyPrefix() }
            push()
            tv.restyle()
        }

        // 줄 맨 앞에 치면 모양이 바뀐다: [] 체크 · # 제목 · * 글머리 · - 대시 · 1. 번호
        func applyPrefix() {
            guard let tv else { return }
            let i = tv.para(at: tv.selectedRange().location)
            guard i < tv.meta.count, tv.meta[i].kind == .body else { return }
            let r = tv.paraRanges()[i]
            let t = (tv.string as NSString).substring(with: r)
            let rules: [(String, Kind)] = [("- [ ] ", .check), ("[ ] ", .check), ("[] ", .check), ("# ", .heading),
                                          ("* ", .bullet), ("• ", .bullet), ("- ", .dash), ("1. ", .number)]
            for (p, k) in rules where t.hasPrefix(p) {
                let pr = NSRange(location: r.location, length: (p as NSString).length)
                if tv.shouldChangeText(in: pr, replacementString: "") {
                    tv.textStorage?.replaceCharacters(in: pr, with: "")
                    tv.meta[i].kind = k
                    tv.didChangeText()
                }
                return
            }
        }

        func textView(_ textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            guard let tv else { return false }
            let sr = tv.selectedRange()
            let i = tv.para(at: sr.location)
            guard i < tv.meta.count else { return false }
            let r = tv.paraRanges()[i]
            if sel == #selector(NSResponder.insertNewline(_:)) {
                // 빈 목록 줄에서 Return = 목록 끝
                if r.length == 0, tv.meta[i].kind != .body, tv.meta[i].kind != .heading {
                    tv.meta[i].kind = .body; tv.meta[i].done = false; push(); tv.restyle(); return true
                }
            }
            if sel == #selector(NSResponder.deleteBackward(_:)), sr.length == 0, sr.location == r.location {
                // 줄 맨 앞 ⌫: 목록 줄이면 모양만 뺀다(글은 그대로)
                if tv.meta[i].kind != .body {
                    tv.meta[i].kind = .body; tv.meta[i].done = false; push(); tv.restyle(); return true
                }
            }
            return false
        }

        func textViewDidChangeSelection(_ n: Notification) {
            guard let tv else { return }
            let sr = tv.selectedRange()
            let a = tv.para(at: sr.location), b = tv.para(at: sr.location + sr.length)
            if a < tv.meta.count { Model.shared.lastFocus = tv.meta[a].id }
            Model.shared.selIds = (a...max(a, min(b, tv.meta.count - 1))).compactMap { $0 < tv.meta.count ? tv.meta[$0].id : nil }
            tv.updateTyping()
        }

        func toggle(_ i: Int) {
            guard let tv, i < tv.meta.count else { return }
            tv.meta[i].done.toggle()
            push(); tv.restyle()
        }
    }
}

struct NoteList: View {
    @ObservedObject var m = Model.shared
    var close: () -> Void
    var askDelete: () -> Void
    @State var newFolderName = ""
    @State var addingFolder = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    chip("남은 할 일", count: m.openCount, icon: "checklist", on: m.folderTab == nil) { m.folderTab = nil }
                    ForEach(m.store.folders) { f in
                        chip(f.name, count: m.notes(in: f.id).count, icon: nil, on: m.folderTab == f.id) { m.folderTab = f.id }
                            .contextMenu { if m.store.folders.count > 1 { Button("폴더 지우기(작업은 다른 폴더로)", role: .destructive) { m.deleteFolder(f.id) } } }
                    }
                    if addingFolder {
                        TextField("폴더 이름", text: $newFolderName)
                            .textFieldStyle(.roundedBorder).frame(width: 110)
                            .onSubmit { m.newFolder(newFolderName); newFolderName = ""; addingFolder = false }
                    } else {
                        chip("새 폴더", count: nil, icon: "plus", on: false) { addingFolder = true }
                    }
                }
            }
            Divider()
            if let tab = m.folderTab {
                let list = m.notes(in: tab)
                ForEach(Array(list.enumerated()), id: \.element.id) { i, n in
                    Button { m.select(n.id); close() } label: {
                        HStack {
                            Text(i < 9 ? "⌘ \(i + 1)" : "").font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
                            Text(n.title.isEmpty ? "(제목 없음)" : n.title).fontWeight(.semibold).lineLimit(1)
                            if !n.open.isEmpty { Text("\(n.open.count)").font(.caption).foregroundStyle(accent) }
                            Spacer()
                            if n.id == m.store.settings.current { Image(systemName: "checkmark") }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(n.id == m.store.settings.current ? 0.12 : 0.05)))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .contextMenu {
                        Menu("폴더 옮기기") {
                            ForEach(m.store.folders) { f in
                                Button(f.name) { if let k = m.store.notes.firstIndex(where: { $0.id == n.id }) { m.store.notes[k].folder = f.id } }
                            }
                        }
                    }
                }
            } else {
                let open = m.store.notes.flatMap { n in n.open.map { (n, $0) } }
                if open.isEmpty { Text("남은 할 일 없음 🎉").foregroundStyle(.secondary).padding(.vertical, 6) }
                ForEach(open, id: \.1.id) { n, it in
                    HStack(alignment: .firstTextBaseline) {
                        Button { setDone(n.id, it.id) } label: { Image(systemName: "circle").foregroundStyle(accent) }.buttonStyle(.plain)
                        Text(it.text).lineLimit(2)
                        Spacer()
                        Button(n.title) { m.select(n.id); close() }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Divider()
            HStack(spacing: 8) {
                action("새 작업", icon: "plus", key: "⌘N", color: .primary) { m.newNote(); close() }
                action("작업 삭제", icon: "trash", key: "", color: .red) { close(); askDelete() }
            }
        }
        .padding(12)
        .frame(width: 330)
        .preferredColorScheme(.dark)
    }

    func setDone(_ note: UUID, _ item: UUID) {
        guard let a = m.store.notes.firstIndex(where: { $0.id == note }),
              let b = m.store.notes[a].items.firstIndex(where: { $0.id == item }) else { return }
        m.store.notes[a].items[b].done = true
    }

    func chip(_ t: String, count: Int?, icon: String?, on: Bool, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon).font(.system(size: 11)) }
                Text(t).fontWeight(.semibold)
                if let count { Text("\(count)").foregroundStyle(.secondary) }
            }
            .font(.system(size: 13)).padding(.horizontal, 11).padding(.vertical, 6)
            .background(Capsule().fill(Color.white.opacity(on ? 0.16 : 0.06)))
        }.buttonStyle(.plain)
    }

    func action(_ t: String, icon: String, key: String, color: Color, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack { Image(systemName: icon); Text(t).fontWeight(.semibold); Spacer(); Text(key).foregroundStyle(.secondary).font(.caption) }
                .foregroundStyle(color)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

// 12/9 사용자 [완전 네모 각지게 말고 이것처럼 곡선을] — 위 두 모서리는 메뉴 막대 쪽으로 오목하게 휘어 들어가고(노치처럼),
// 아래 두 모서리는 크게 둥글다. 창 너비 = 내용 + 양옆 ear.
struct NotchShape: Shape {
    static let ear: CGFloat = 10
    var bottom: CGFloat = 22
    func path(in r: CGRect) -> Path { Path(NotchShape.cgPath(r.size, ear: NotchShape.ear, bottom: bottom)) }
    // 왼쪽 위가 원점(y 아래로)
    static func cgPath(_ s: CGSize, ear e: CGFloat, bottom rb: CGFloat) -> CGPath {
        let w = s.width, h = s.height, b = min(rb, (h - e) / 2, (w - 2 * e) / 2)
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 0, y: 0))
        p.addQuadCurve(to: CGPoint(x: e, y: e), control: CGPoint(x: e, y: 0))
        p.addLine(to: CGPoint(x: e, y: h - b))
        p.addQuadCurve(to: CGPoint(x: e + b, y: h), control: CGPoint(x: e, y: h))
        p.addLine(to: CGPoint(x: w - e - b, y: h))
        p.addQuadCurve(to: CGPoint(x: w - e, y: h - b), control: CGPoint(x: w - e, y: h))
        p.addLine(to: CGPoint(x: w - e, y: e))
        p.addQuadCurve(to: CGPoint(x: w, y: 0), control: CGPoint(x: w - e, y: 0))
        p.closeSubpath()
        return p
    }
}

struct AGPool { var name: String; var used: Double; var reset: Date? }

// Claude 로고(주황 별꽃) — 길이가 조금씩 다른 광선 12개
struct ClaudeLogo: View {
    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2), r = min(size.width, size.height) / 2
            let lens: [CGFloat] = [1, 0.82, 0.95, 0.78, 1, 0.86, 0.92, 0.8, 1, 0.84, 0.94, 0.79]
            for (i, l) in lens.enumerated() {
                let a = CGFloat(i) / 12 * .pi * 2 - .pi / 2
                var p = Path()
                p.move(to: CGPoint(x: c.x + cos(a) * r * 0.12, y: c.y + sin(a) * r * 0.12))
                p.addLine(to: CGPoint(x: c.x + cos(a) * r * l, y: c.y + sin(a) * r * l))
                ctx.stroke(p, with: .color(Color(red: 0.85, green: 0.47, blue: 0.34)), style: StrokeStyle(lineWidth: r * 0.2, lineCap: .round))
            }
        }
    }
}

// Gemini 로고 — 오목한 네 꼭짓점 별, 파랑→보라 그라데이션
struct GeminiLogo: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height, cx = w / 2, cy = h / 2
            var p = Path()
            p.move(to: CGPoint(x: cx, y: 0))
            p.addQuadCurve(to: CGPoint(x: w, y: cy), control: CGPoint(x: cx, y: cy))
            p.addQuadCurve(to: CGPoint(x: cx, y: h), control: CGPoint(x: cx, y: cy))
            p.addQuadCurve(to: CGPoint(x: 0, y: cy), control: CGPoint(x: cx, y: cy))
            p.addQuadCurve(to: CGPoint(x: cx, y: 0), control: CGPoint(x: cx, y: cy))
            ctx.fill(p, with: .linearGradient(Gradient(colors: [Color(red: 0.26, green: 0.52, blue: 0.96), Color(red: 0.61, green: 0.45, blue: 0.80), Color(red: 0.85, green: 0.40, blue: 0.45)]),
                                              startPoint: CGPoint(x: 0, y: h), endPoint: CGPoint(x: w, y: 0)))
        }
    }
}

struct UsageFooter: View {
    @ObservedObject var m = Model.shared

    var body: some View {
        VStack(spacing: 4) {
            claudeRow
            if !m.ag.isEmpty { agRow }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    // 안티그래비티: 할당량 묶음마다 쓴 비율. 앱이 꺼져 있으면 마지막 값을 흐리게.
    // 안티그래비티(Gemini 묶음): 5시간·주간 한도 쓴 %. 앱이 꺼져 있으면 마지막 값을 흐리게.
    var agRow: some View {
        HStack(spacing: 10) {
            GeminiLogo().frame(width: 12, height: 12).help("Google Antigravity · Gemini")
            ForEach(Array(m.ag.enumerated()), id: \.offset) { _, p in
                meter(p.name, p.used, reset: p.reset, fmt: p.name == "주간" ? "E HH:mm" : "HH:mm")
            }
            Spacer(minLength: 0)
        }
        .opacity(m.agStale ? 0.45 : 1)
        .contentShape(Rectangle())
        .onTapGesture { m.refreshAG() }
        .help("Antigravity Gemini 사용량" + (m.agStale ? " — 앱이 꺼져 있어 마지막 값" : "") + (m.agChecked.map { " · 확인 " + Self.f("M/d HH:mm", $0) } ?? ""))
    }

    var claudeRow: some View {
        HStack(spacing: 10) {
            ClaudeLogo().frame(width: 12, height: 12)
            if let f = m.usage5, let w = m.usage7 {
                meter("5시간", f.pct, reset: f.reset, fmt: "HH:mm")
                meter("주간", w.pct, reset: w.reset, fmt: "E HH:mm")
            } else {
                Text(m.usageError.map { "Claude 사용량 못 읽음 — \($0)" } ?? "Claude 사용량 읽는 중…")
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if m.usageError != nil, m.usage5 != nil {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 10)).foregroundStyle(.orange)
                    .help("마지막으로 못 읽음: \(m.usageError ?? "")")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { m.refreshUsage(force: true) }
        .help("Claude 사용량 — 누르면 새로고침" + (m.usageChecked.map { " · 마지막 확인 " + Self.f("HH:mm:ss", $0) } ?? ""))
    }

    func meter(_ name: String, _ pct: Double, reset: Date?, fmt: String) -> some View {
        let color: Color = pct >= 90 ? .red : pct >= 70 ? .orange : accent
        return HStack(spacing: 5) {
            Text(name).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 30, alignment: .leading)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.1)).frame(width: 46, height: 5)
                Capsule().fill(color).frame(width: 46 * min(1, pct / 100), height: 5)
            }
            Text("\(Int(pct))%").font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(pct >= 90 ? .red : .primary)
                .frame(width: 32, alignment: .leading)   // 두 줄의 막대가 세로로 맞게
        }
        .help(reset.map { "\(name) 한도 초기화 " + Self.f(fmt, $0) } ?? "")
    }

    static func f(_ s: String, _ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR"); f.dateFormat = s; return f.string(from: d)
    }
}

// MARK: - 창·메뉴 막대·단축키

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

// 노치(또는 노치 없는 화면의 메뉴 막대 가운데)에 깔아 두는 투명한 감지 창
// 12/9 사용자 [마우스를 올려놓으면 좀 커지고 클릭했을 때 나오게] — 올리면 노치가 살짝 커지고(검은 모양), 눌러야 창이 열린다.
final class HoverView: NSView {
    var onEnter: () -> Void = {}
    var onExit: () -> Void = {}
    var onClick: () -> Void = {}
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        shape.fillColor = NSColor.clear.cgColor
        shape.isGeometryFlipped = true
        layer?.addSublayer(shape)
    }
    let shape = CAShapeLayer()
    var filled = false { didSet { shape.fillColor = (filled ? NSColor.black : NSColor.clear).cgColor } }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        shape.frame = bounds
        shape.path = NotchShape.cgPath(bounds.size, ear: 8, bottom: 12)
        CATransaction.commit()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseEntered(with e: NSEvent) { onEnter() }
    override func mouseExited(with e: NSEvent) { onExit() }
    override func mouseDown(with e: NSEvent) { onClick() }
}

@MainActor
final class PanelController {
    static let shared = PanelController()
    var notch: Bool { Model.shared.store.settings.notch }
    var pinned: Bool { notch ? Model.shared.store.settings.notchPinned : Model.shared.store.settings.pinned }
    var zone: NSPanel?
    var watcher: Timer?
    var outsideSince: Date?
    var observers: [Any] = []
    var animating = false

    lazy var panel: KeyPanel = {
        let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 460),
                         styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false   // 12/9 사용자 [위에 뜨는 선 없게] — 창 그림자가 가장자리에 회색 테두리를 그렸다
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.minSize = NSSize(width: 300, height: 20)   // 노치로 접히는 움직임 때문에 낮게(직접 줄이는 건 노치 모드에서 다시 붙임)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let host = NSHostingView(rootView: RootView())
        host.sizingOptions = []   // SwiftUI 내용 크기에 창이 끌려 줄어들지 않게(창 크기는 우리가 정한다)
        p.contentView = host
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: p, queue: .main) { _ in
            // 다른 곳을 누르면 접는다(우리 팝오버·메뉴로 키가 넘어간 건 빼고)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MainActor.assumeIsolated { PanelController.shared.resignedKey() } }
        })
        return p
    }()

    var screen: NSScreen { NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0] }

    // 노치 가운데 사각형(노치 없으면 메뉴 막대 가운데 200pt)
    var notchRect: NSRect {
        let s = screen, f = s.frame
        let h = max(s.safeAreaInsets.top, f.maxY - s.visibleFrame.maxY, 24)
        if let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea, s.safeAreaInsets.top > 0 {
            return NSRect(x: f.minX + l.width, y: f.maxY - h, width: f.width - l.width - r.width, height: h)
        }
        return NSRect(x: f.midX - 100, y: f.maxY - h, width: 200, height: h)
    }

    /// 두 손가락 가로 넘기기 판정. true = 이 이벤트는 넘기기 동작이라 글상자에 안 보낸다.
    func scrolled(phase: NSEvent.Phase, momentum: NSEvent.Phase, dx: CGFloat, dy: CGFloat) -> Bool {
        if phase == .began || phase == .mayBegin { swipeAcc = 0; swipeAccY = 0; swipeFired = false; swipeAxis = 0 }
        if momentum != [] {
            // 관성: 아직 안 넘겼고 가로로 잠겼으면 관성 시작에서 한 번 판정
            if swipeAxis == 1 && !swipeFired && momentum == .began && abs(swipeAcc) > 0.5 {
                swipeFired = true; Model.shared.swipe(swipeAcc < 0 ? 1 : -1)
            }
            return swipeAxis == 1
        }
        swipeAcc += dx; swipeAccY += dy
        if swipeAxis == 0, abs(swipeAcc) + abs(swipeAccY) > 0.5 { swipeAxis = abs(swipeAcc) > abs(swipeAccY) * 0.8 ? 1 : 2 }
        guard swipeAxis == 1 else { return false }
        if !swipeFired, abs(swipeAcc) > 0.5 {
            swipeFired = true; Model.shared.swipe(swipeAcc < 0 ? 1 : -1)
        }
        return true
    }

    var swipeAcc: CGFloat = 0, swipeAccY: CGFloat = 0, swipeFired = false, swipeAxis = 0  // 0 미정 1 가로 2 세로
    func setup() {
        modeChanged()
        // ⌘ 또는 ⌃ + A C V X Z (12/10 사용자 [컨트롤 a c v x 다 되게 해]) — 메뉴 막대가 없는 앱이라 직접 보낸다.
        // 한글 입력 중이어도 되게 keyCode 로 본다: A 0 · X 7 · C 8 · V 9 · Z 6
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            MainActor.assumeIsolated {
                let c = PanelController.shared
                guard e.window === c.panel, let tv = c.panel.firstResponder as? NSTextView, !tv.hasMarkedText() else { return e }
                let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
                let one = mods == [.command] || mods == [.control]
                let shifted = mods == [.command, .shift] || mods == [.control, .shift]
                switch e.keyCode {
                case 0 where one: tv.selectAll(nil)
                case 8 where one: tv.copy(nil)
                case 7 where one: tv.cut(nil)
                case 9 where one: tv.pasteAsPlainText(nil)
                case 6 where one: tv.undoManager?.undo()
                case 6 where shifted: tv.undoManager?.redo()
                default: return e
                }
                return nil
            }
        }
        // 두 손가락 옆으로 넘기기 → 다음·이전 작업(12/9 사용자 [두손가락으로 넘겼을때 다음 페이지로])
        // 12/10 [잘 안 넘어간다] — 처음 몇 칸으로 가로/세로를 정해 잠그고(대각선으로 쓸어도 가로면 가로),
        // 살짝만 움직여도 바로(12/10 [살짝움직임도 그냥 다 넘어가게해]), 짧게 튕긴 건 손 뗄 때(또는 관성 첫 구간) 넘으면 넘긴다. 가로로 잠긴 동작은 글상자에 안 보낸다(옆으로 출렁임 방지).
        NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            MainActor.assumeIsolated {
                let c = PanelController.shared
                guard e.window === c.panel, e.hasPreciseScrollingDeltas else { return e }
                return c.scrolled(phase: e.phase, momentum: e.momentumPhase, dx: e.scrollingDeltaX, dy: e.scrollingDeltaY) ? nil : e
            }
        }
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PanelController.shared.menuOpen = true } }
        NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PanelController.shared.menuOpen = false; PanelController.shared.outsideSince = nil } }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PanelController.shared.modeChanged() }
        }
    }

    func modeChanged() {
        zone?.orderOut(nil); zone = nil
        if notch {
            let z = NSPanel(contentRect: notchRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            z.isOpaque = false; z.backgroundColor = .clear; z.hasShadow = false
            z.level = .statusBar; z.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            z.ignoresMouseEvents = false
            let v = HoverView(frame: NSRect(origin: .zero, size: notchRect.size))
            v.onEnter = { MainActor.assumeIsolated { PanelController.shared.peek(true) } }
            v.onExit = { MainActor.assumeIsolated { PanelController.shared.peek(false) } }
            v.onClick = { MainActor.assumeIsolated { PanelController.shared.peek(false); PanelController.shared.show() } }
            z.contentView = v
            z.orderFrontRegardless()
            zone = z
            Model.shared.notchMode = true
            panel.level = .statusBar
            panel.isMovableByWindowBackground = false
            if panel.isVisible { panel.setFrame(notchFrame(), display: true) }
        } else {
            Model.shared.notchMode = false
            panel.setContentSize(NSSize(width: 472, height: 320))
            panel.level = pinned ? .floating : .normal
            panel.isMovableByWindowBackground = true
            if !panel.setFrameUsingName("CheckNotePanel"), let s = NSScreen.main?.visibleFrame {
                panel.setFrameOrigin(NSPoint(x: s.maxX - 440, y: s.maxY - 480))
            }
        }
    }

    // 노치 살짝 키우기(양옆 18pt, 아래 10pt) + 햅틱(12/9 사용자 [노치에 올리면 햅틱 줘] — 트랙패드에 손이 닿아 있을 때만 느껴진다)
    func peek(_ on: Bool) {
        guard notch, let z = zone, let v = z.contentView as? HoverView else { return }
        if on && panel.isVisible { return }
        if on == v.filled { return }
        let r = notchRect
        let big = NSRect(x: r.minX - 14, y: r.minY - 6, width: r.width + 28, height: r.height + 6)   // 12/9 [커지는 정도 조금만 줄이자]
        if on { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
        v.filled = on
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.22; c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            z.animator().setFrame(on ? big : r, display: true)
        }
    }

    func notchFrame() -> NSRect {
        let f = screen.frame
        // 12/9 사용자 [크기 조절기능 빼 그냥 기본 크기 이거에 맞춰] — 보내 준 화면 기준 내용 472×320pt(+ 양옆 ear)
        let w: CGFloat = 472 + 2 * NotchShape.ear, h: CGFloat = 320
        return NSRect(x: f.midX - w / 2, y: f.maxY - h, width: w, height: h)
    }

    func applyPin() {
        if !notch { panel.level = pinned ? .floating : .normal }
        else if !pinned { startWatch() }
    }

    // 노치에 마우스 → 포커스는 뺏지 않고 내려온다
    func hoverShow() {
        guard notch, !(panel.isVisible && Model.shared.expanded) else { return }
        Model.shared.expanded = false
        panel.alphaValue = 1
        panel.setFrame(notchFrame(), display: true)
        panel.orderFrontRegardless()
        // 12/9 사용자 [조금 더 부드럽게 열리게] — 튕김 없이 느긋한 스프링
        DispatchQueue.main.async { withAnimation(.spring(response: 0.5, dampingFraction: 0.92)) { Model.shared.expanded = true } }
        startWatch()
    }

    func startWatch() {
        watcher?.invalidate(); outsideSince = nil; mouseWasInside = false
        let t = Timer(timeInterval: 0.05, repeats: true) { _ in MainActor.assumeIsolated { PanelController.shared.watch() } }
        RunLoop.main.add(t, forMode: .common)
        watcher = t
    }

    // 마우스가 창 밖으로 나가 0.5초 지나면 접는다(12/9 사용자 [마우스를 빼면 알아서 들어가게] — 글을 쓰던 중이어도).
    // 📌 이거나 우리 메뉴·팝오버·확인창이 열려 있으면 안 접는다.
    var menuOpen = false
    var mouseWasInside = false   // ⌃⌥Space·메뉴 막대로 연 뒤 마우스가 아직 안 들어왔으면 접지 않는다
    func watch() {
        guard notch, panel.isVisible else { watcher?.invalidate(); return }
        if pinned || menuOpen || ownPopupOpen() || Model.shared.ringing != nil { outsideSince = nil; return }
        let p = NSEvent.mouseLocation
        if panel.frame.insetBy(dx: -6, dy: -6).contains(p) || notchRect.contains(p) { outsideSince = nil; mouseWasInside = true; return }
        if !mouseWasInside { return }
        // 12/9 사용자 [마우스가 벗어나면 더 빨리] 0.5초 → 0.12초
        if let t = outsideSince { if Date().timeIntervalSince(t) > 0.12 { hide("mouse-out") } } else { outsideSince = Date() }
    }

    func ownPopupOpen() -> Bool {
        NSApp.windows.contains { $0 !== panel && $0 !== zone && $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
            || NSApp.keyWindow.map { $0 !== panel } ?? false
    }

    func resignedKey() {
        guard notch, !pinned, panel.isVisible, !panel.isKeyWindow, Model.shared.ringing == nil else { return }
        if ownPopupOpen() { return }
        let p = NSEvent.mouseLocation
        if panel.frame.contains(p) { startWatch(); return }   // 아직 창 위면 마우스가 나갈 때 접힌다
        hide("resign-key \(NSApp.keyWindow.map { String(describing: type(of: $0)) } ?? "nil")")
    }

    func show() {
        if notch {
            if !panel.isVisible || !Model.shared.expanded { hoverShow() }
        } else {
            applyPin()
            panel.orderFrontRegardless()
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKey()
    }

    func hide(_ why: String = "?") {
        watcher?.invalidate(); watcher = nil
        guard panel.isVisible else { return }
        if notch {
            withAnimation(.easeIn(duration: 0.14)) { Model.shared.expanded = false }   // 접힐 땐 빠르게
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { MainActor.assumeIsolated {
                if !Model.shared.expanded { PanelController.shared.panel.orderOut(nil) } } }
        } else { panel.orderOut(nil) }
    }

    // 알람이 울리면 포커스는 뺏지 않고 창을 내린다. 끌 때까지 안 접힌다.
    func ringShow() {
        if notch { hoverShow() } else { panel.orderFrontRegardless() }
    }
    func ringEnded() {
        guard notch, !pinned else { return }
        // 끄고 나면: 마우스가 창 밖이면 바로 접고, 창 위면 평소처럼 나갈 때 접는다
        if panel.frame.insetBy(dx: -6, dy: -6).contains(NSEvent.mouseLocation) { startWatch(); mouseWasInside = true } else { hide("ring-ended") }
    }

    func toggle() { panel.isVisible && panel.isKeyWindow && Model.shared.expanded ? hide("toggle") : show() }
}

extension Double { var nonZero: Double? { self == 0 ? nil : self } }

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    var status: NSStatusItem!
    var hotKey: EventHotKeyRef?
    var timers: [Timer] = []
    var watch: Any?

    func applicationDidFinishLaunching(_ n: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.target = self
        status.button?.action = #selector(clicked)
        status.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        MainActor.assumeIsolated {
            updateStatus()
            watch = Model.shared.$store.sink { [weak self] _ in DispatchQueue.main.async { self?.updateStatus(); Model.shared.alarmsChanged() } }
            Model.shared.alarmsChanged()
            Model.shared.refreshUsage()
        }

        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, err in
            UNUserNotificationCenter.current().getNotificationSettings { st in
                Model.log("알림 권한: 요청 \(ok) · 상태 \(st.authorizationStatus.rawValue) · 배너 \(st.alertSetting.rawValue)" + (err.map { " · \($0.localizedDescription)" } ?? ""))
            }
        }
        // 시험용: 터미널에서 리마인더를 바로 한 번 보내 본다 —
        // swift -e 'import Foundation; DistributedNotificationCenter.default().postNotificationName(.init("com.macbook-bot.checknote.test"), object: nil, deliverImmediately: true)'
        // 알람 시험: .testTimer = 5초 타이머, .stopRing = 울림 끄기
        DistributedNotificationCenter.default().addObserver(forName: .init("com.macbook-bot.checknote.testTimer"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Model.shared.startTimer(minutes: 5.0 / 60) }
        }
        // 화면 확인용: 첫 페이지(알람·타이머)를 포커스 안 뺏고 내린다 / .hide = 접기
        DistributedNotificationCenter.default().addObserver(forName: .init("com.macbook-bot.checknote.showTimerPage"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Model.shared.timerPage = true; PanelController.shared.ringShow() }
        }
        // 넘기기 판정 시험: object = "dx,dy,칸수" (예 "-8,1,8" = 왼쪽으로 쓸기 → 다음 작업). 실제 트랙패드 대신 판정 함수에 같은 값을 넣는다.
        DistributedNotificationCenter.default().addObserver(forName: .init("com.macbook-bot.checknote.testSwipe"), object: nil, queue: .main) { n in
            let v = ((n.object as? String) ?? "-8,0,8").split(separator: ",").compactMap { Double($0) }
            MainActor.assumeIsolated {
                guard v.count == 3 else { return }
                let c = PanelController.shared
                _ = c.scrolled(phase: .began, momentum: [], dx: 0, dy: 0)
                for _ in 0..<Int(v[2]) { _ = c.scrolled(phase: .changed, momentum: [], dx: v[0], dy: v[1]) }
                _ = c.scrolled(phase: .ended, momentum: [], dx: 0, dy: 0)
            }
        }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.macbook-bot.checknote.hide"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PanelController.shared.hide("test") }
        }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.macbook-bot.checknote.stopRing"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Model.shared.stopRing() }
        }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.macbook-bot.checknote.test"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let m = Model.shared, q = m.store.settings.quietNight
                m.lastAlarm = .distantPast; m.store.settings.quietNight = false; m.alarmTick(); m.store.settings.quietNight = q
            }
        }

        let t1 = Timer(timeInterval: 120, repeats: true) { _ in MainActor.assumeIsolated { Model.shared.refreshUsage() } }
        let t2 = Timer(timeInterval: 30, repeats: true) { _ in MainActor.assumeIsolated { Model.shared.alarmTick() } }
        for t in [t1, t2] { t.tolerance = 5; RunLoop.main.add(t, forMode: .common); timers.append(t) }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Model.shared.reschedule() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { MainActor.assumeIsolated { Model.shared.refreshUsage() } }
        }
        registerHotKey()
        MainActor.assumeIsolated {
            PanelController.shared.setup()
            if !Model.shared.store.settings.notch { PanelController.shared.show() }
        }
    }

    @MainActor func updateStatus() {
        guard let b = status.button else { return }
        b.image = NSImage(systemSymbolName: "checklist", accessibilityDescription: "popnote")
        b.image?.isTemplate = true
        b.imagePosition = .imageLeading
        let c = Model.shared.openCount
        b.title = c > 0 ? " \(c)" : ""
        b.toolTip = "popnote — 남은 할 일 \(c)개 (⌃⌥Space)"
    }

    @objc func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let m = NSMenu()
            m.addItem(withTitle: "popnote 열기", action: #selector(openPanel), keyEquivalent: "").target = self
            m.addItem(.separator())
            m.addItem(withTitle: "종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            status.menu = m; status.button?.performClick(nil); status.menu = nil
        } else {
            MainActor.assumeIsolated { PanelController.shared.toggle() }
        }
    }
    @objc func openPanel() { MainActor.assumeIsolated { PanelController.shared.show() } }

    func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { PanelController.shared.toggle() } }
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x434E5445), id: 1)   // 'CNTE'
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(controlKey | optionKey), id, GetApplicationEventTarget(), 0, &hotKey)
    }

    // 앱이 앞에 있어도 알림을 띄우고, 누르면 창을 연다
    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification, withCompletionHandler h: @escaping (UNNotificationPresentationOptions) -> Void) {
        h([.banner, .sound])
    }
    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse, withCompletionHandler h: @escaping () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { PanelController.shared.show() } }
        h()
    }
}

#if !CHECKNOTE_TEST
@main
#endif
struct Main {
    static func main() {
        let app = NSApplication.shared
        let d = AppDelegate()
        app.delegate = d
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
