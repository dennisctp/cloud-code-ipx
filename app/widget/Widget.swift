// The home screen widget: the first sessions with what each one is doing, and how much of the plan's limits is used.
// A tap on a session opens it, a tap on the bars opens the Usage page. The round arrow asks for new numbers: widgets of iOS 16
// can only open their app, so the app opens for a moment and goes back, or not at all with app/homescreen. The small widget has room for one link only, so no arrow.
import SwiftUI
import WidgetKit

struct Session: Decodable, Identifiable { let id: String, name: String, state: String }
struct Limit: Decodable, Identifiable { let id: String, name: String, used: Double, resets: Double }
struct Limits: Decodable { let at: Double, rows: [Limit], refreshing: Bool? }
struct Entry: TimelineEntry { var date: Date; var sessions: [Session] = []; var limits: [Limit] = []; var at = 0.0; var refreshing = false; var problem: String? = nil }

let data = "/var/jb/var/mobile/cloud-code-ipx/data"
func ask<T: Decodable>(_ what: String, tries: Int = 5) async -> T? {
    for n in 1...tries {
        if n > 1 { try? await Task.sleep(nanoseconds: 2_000_000_000) }       // the core may be starting
        guard let t = try? String(contentsOfFile: data + "/token", encoding: .utf8) else { continue }
        var r = URLRequest(url: URL(string: "http://127.0.0.1:8790/" + what)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5); r.setValue("Bearer " + t.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "Authorization")
        if let (d, _) = try? await URLSession.shared.data(for: r), let x = try? JSONDecoder().decode(T.self, from: d) { return x }
    }
    return nil
}

struct Provider: TimelineProvider {
    func load() async -> Entry {
        guard let s: [Session] = await ask("sessions") else { return Entry(date: Date(), problem: "Not running") }
        let l: Limits? = await ask("limits", tries: 1); return Entry(date: Date(), sessions: s, limits: Array((l?.rows ?? []).prefix(2)), at: l?.at ?? 0, refreshing: l?.refreshing ?? false)
    }
    func placeholder(in c: Context) -> Entry { Entry(date: Date(), sessions: [Session(id: "", name: "Session", state: "waiting")], limits: [Limit(id: "5h", name: "", used: 0.3, resets: 0), Limit(id: "7d", name: "", used: 0.1, resets: 0)]) }
    func getSnapshot(in c: Context, completion: @escaping (Entry) -> Void) { Task { completion(await load()) } }
    func getTimeline(in c: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        Task {       // also draw at each reset, when a bar goes back to empty
            let e = await load(), resets = e.limits.map { Date(timeIntervalSince1970: $0.resets + 1) }.filter { $0 > e.date }.sorted()
            completion(Timeline(entries: [e] + resets.map { var x = e; x.date = $0; return x }, policy: .after(e.date.addingTimeInterval(e.problem == nil ? 900 : 60))))
        }
    }
}

struct Face: View {
    let entry: Entry
    @Environment(\.widgetFamily) var family
    var small: Bool { family == .systemSmall }
    var large: Bool { family == .systemLarge }
    func look(_ s: String) -> (String, Color) { s == "busy" ? ("Working…", .orange) : s == "background" ? ("Background task", .blue) : s == "waiting" ? ("Ready", .green) : ("Closed", .gray) }
    func when(_ t: Double) -> String { let d = Date(timeIntervalSince1970: t), f = DateFormatter(); f.setLocalizedDateFormatFromTemplate(Calendar.current.isDate(d, inSameDayAs: entry.date) ? "jmm" : "EEEjmm"); return f.string(from: d) }

    func session(_ s: Session) -> some View {
        Link(destination: URL(string: "cloudcode://open?session=" + s.id)!) {
            HStack(spacing: 7) { Circle().fill(look(s.state).1).frame(width: 8, height: 8); Text(s.name).font(small ? .footnote : .subheadline).foregroundColor(.primary).lineLimit(1); Spacer(minLength: 0); if large { Text(look(s.state).0).font(.caption).foregroundColor(.secondary) } }
        }
    }
    func sessions(_ n: Int) -> some View {
        VStack(alignment: .leading, spacing: small ? 5 : 8) {
            if let p = entry.problem ?? (entry.sessions.isEmpty ? "No sessions yet" : nil) { Text(p).font(.footnote).foregroundColor(.secondary) }
            ForEach(entry.sessions.prefix(n)) { session($0) }
        }
    }
    func bar(_ l: Limit) -> some View {
        let old = l.resets > 0 && l.resets <= entry.date.timeIntervalSince1970, used = old ? 0 : min(max(l.used, 0), 1), font: Font = large ? .subheadline : .footnote
        return VStack(alignment: .leading, spacing: 3) {
            HStack { Text(l.id == "5h" ? (large ? "Current session" : "Session") : (large ? "Weekly, all models" : "Week")).lineLimit(1); Spacer(minLength: 2); Text("\(Int((used * 100).rounded()))%" + (large ? " used" : "")).foregroundColor(.secondary) }.font(font)
            GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Color.primary.opacity(0.13)); Capsule().fill(used >= 0.9 ? Color.red : used >= 0.75 ? .orange : .blue).frame(width: used == 0 ? 0 : max(6, g.size.width * CGFloat(used))) } }.frame(height: 6)
            if !small && l.resets > 0 { Text(old ? "Was reset" : "Resets " + when(l.resets)).font(.caption2).foregroundColor(.secondary).lineLimit(1) }
        }
    }
    var usage: some View {
        Link(destination: URL(string: "cloudcode://usage")!) {
            VStack(alignment: .leading, spacing: small ? 6 : 8) { ForEach(entry.limits) { bar($0) } }.foregroundColor(.primary)
        }
    }
    var asOf: String { entry.refreshing ? "Updating…" : "As of " + when(entry.at) }
    // more: a tap this far around the icon counts too
    func round(_ icon: String, _ link: String, _ more: CGFloat = 0) -> some View { Link(destination: URL(string: "cloudcode://" + link)!) { Image(systemName: icon).foregroundColor(Color(red: 0.1, green: 0.42, blue: 0.3)).padding(.top, more).padding(.trailing, more).padding(.bottom, more / 2).contentShape(Rectangle()) }.padding(.top, -more).padding(.trailing, -more).padding(.bottom, -more / 2) }
    var title: some View { HStack(spacing: 12) { Text("Cloud Code").font(.caption).bold().foregroundColor(.secondary); Spacer(); round("plus.circle.fill", "new"); if large || entry.limits.isEmpty { round("arrow.clockwise.circle.fill", "refresh", 14) } } }

    var body: some View {
        Group {
            if small { VStack(alignment: .leading, spacing: 9) { if !entry.limits.isEmpty { usage }; sessions(entry.limits.isEmpty ? 4 : 2); Spacer(minLength: 0) }.padding(12) }
            else if large {
                VStack(alignment: .leading, spacing: 9) {
                    title; sessions(entry.limits.isEmpty ? 9 : 5); Spacer(minLength: 0)
                    if !entry.limits.isEmpty { Divider(); usage; Text(asOf).font(.caption2).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .trailing) }
                }.padding(16)
            } else {
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) { title; sessions(3); Spacer(minLength: 0) }.frame(maxWidth: .infinity)
                    if !entry.limits.isEmpty { Divider(); VStack(alignment: .leading, spacing: 4) { Link(destination: URL(string: "cloudcode://refresh")!) { HStack { Text(asOf).font(.caption2).foregroundColor(.secondary).lineLimit(1); Spacer(minLength: 2); Image(systemName: "arrow.clockwise.circle.fill").foregroundColor(Color(red: 0.1, green: 0.42, blue: 0.3)) }.padding(.top, 14).padding(.bottom, 4).padding(.trailing, 14).contentShape(Rectangle()) }.padding(.top, -14).padding(.trailing, -14); usage }.frame(maxWidth: .infinity) }
                }.padding(14)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Color(UIColor.systemBackground)).widgetURL(URL(string: entry.sessions.first.map { "cloudcode://open?session=" + $0.id } ?? "cloudcode://open"))
    }
}

@main struct SessionsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "sessions", provider: Provider()) { Face(entry: $0) }
            .configurationDisplayName("Cloud Code").description("Your sessions, and how much of your Claude limits is used.").supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
