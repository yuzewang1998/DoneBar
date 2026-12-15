// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import SwiftUI
import ServiceManagement

private let defaults = UserDefaults.standard
private let teal = Color(nsColor:NSColor(name:nil) { appearance in
    appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        ? NSColor(srgbRed:0.27,green:0.84,blue:0.70,alpha:1)
        : NSColor(srgbRed:0.02,green:0.45,blue:0.36,alpha:1)
})

enum AppLanguage: String, CaseIterable {
    case system, chinese = "zh-Hans", english = "en"
    static var current = AppLanguage(rawValue:defaults.string(forKey:"language") ?? "") ?? .system
    func resolved(_ preferred:[String] = Locale.preferredLanguages) -> AppLanguage {
        if self != .system { return self }
        for id in preferred {
            switch Locale(identifier:id).language.languageCode?.identifier {
            case "zh": return .chinese
            case "en": return .english
            default: continue
            }
        }
        return .english
    }
    static let bundles:[AppLanguage:Bundle] = {
        #if PREVIEW
        let root = URL(fileURLWithPath:#filePath).deletingLastPathComponent()
        #else
        let root = Bundle.main.resourceURL!
        #endif
        var result = [AppLanguage:Bundle]()
        for language in [AppLanguage.chinese,.english] {
            let url = root.appendingPathComponent(language.rawValue + ".lproj")
            result[language] = Bundle(url:url)
        }
        return result
    }()
}

private func tr(_ key:String, _ arguments:CVarArg...) -> String {
    let language = AppLanguage.current.resolved()
    let bundle = AppLanguage.bundles[language] ?? .main
    let text = bundle.localizedString(forKey:key,value:nil,table:nil)
    return arguments.isEmpty ? text : String(format:text,arguments:arguments)
}
private func waitingLabel(_ count:Int) -> String {
    count == 1 ? tr("waiting") : tr("waiting.count",count)
}

extension Source {
    var appURL: URL? {
        let names = self == .codex ? ["Codex", "ChatGPT"] : [app]
        for id in bundleIDs {
            if let active = NSRunningApplication.runningApplications(withBundleIdentifier:id).first?.bundleURL { return active }
        }
        for dir in [URL(fileURLWithPath:"/Applications"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")] {
            for name in names {
                let url = dir.appendingPathComponent(name + ".app")
                if let id = Bundle(url:url)?.bundleIdentifier, bundleIDs.contains(id) { return url }
            }
        }
        return bundleIDs.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier:$0) }.first
    }
    var appIcon: NSImage {
        if let url = appURL {
            if self == .codex, let icon = NSImage(contentsOf: url.appendingPathComponent("Contents/Resources/icon-codex-light.png")) {
                return icon
            }
            if let icon = Bundle(url:url)?.object(forInfoDictionaryKey:"CFBundleIconFile") as? String {
                let path = url.appendingPathComponent("Contents/Resources").appendingPathComponent(icon)
                if let image = NSImage(contentsOf:path) { return image }
            }
            return NSWorkspace.shared.icon(forFile:url.path)
        }
        return NSImage(systemSymbolName:"app.dashed",accessibilityDescription:label)!
    }
}

// Brief completion alerts preempt motion. A persistent unread badge only
// replaces its own source, so it cannot hide another app for hours.
struct StatusLine {
    struct Entry {
        let source: Source
        let count: Int
        let active: Bool
        let waiting: Int
        let unread: Int
        var name: String { source.app }
        var description: String {
            if waiting > 0 { return name + " " + waitingLabel(waiting) }
            if unread > 0 { return name }
            let done = count > 1 ? " ×\(count)" : ""
            let work = active ? "◌ " : ""
            return work + name + done
        }
    }
    let entries: [Entry]
    var spinning: Bool { entries.contains { $0.active } }
    var waitingTotal: Int { entries.reduce(0) { $0 + $1.waiting } }
    var compactTitle: String {
        var labels = [String]()
        if waitingTotal > 0 { labels.append(waitingLabel(waitingTotal)) }
        if entries.contains(where: { $0.count > 0 && $0.waiting == 0 && $0.unread == 0 }) { labels.append(tr("done")) }
        return labels.joined(separator:" · ")
    }
    init(_ counts: [Source:Int], active: [Source:Int] = [:], waiting: [Source:Int] = [:], pins:[Source:Int] = [:]) {
        let transient = counts.contains { source,count in count > pins[source,default:0] }
        let pauseMotion = transient || waiting.values.contains { $0 > 0 }
        entries = Source.apps.compactMap { source in
            let count = counts[source,default:0]
            let running = !pauseMotion && count == 0 && active[source,default:0] > 0
            let questions = waiting[source,default:0]
            guard count > 0 || running || questions > 0 else { return nil }
            let unread = min(count,pins[source,default:0])
            return Entry(source:source, count:count-unread, active:running, waiting:questions, unread:unread)
        }
    }
    var text: String { entries.map(\.description).joined(separator:" · ") }
    var details: String {
        entries.map { item in
            var state = [String]()
            if item.waiting > 0 { state.append(tr("detail.waiting",item.waiting)) }
            if item.unread > 0 { state.append(tr("detail.unread",item.unread)) }
            if item.active { state.append(tr("working")) }
            if item.count > 0 { state.append(tr("detail.count",item.count)) }
            return item.source.label + " · " + state.joined(separator:" · ")
        }.joined(separator:"\n")
    }

    func icons(_ images: [Source:NSImage], frame: Int = 0) -> NSImage {
        let widths: [CGFloat] = entries.map { item in
            if item.waiting > 0 { return 27 }
            if item.unread > 0 { return 24 }
            return item.count == 0 ? 20 : item.count == 1 ? 24 : (item.count < 10 ? 29 : 36)
        }
        let width = widths.reduce(0,+) + CGFloat(max(0,entries.count-1)) * 4
        let image = NSImage(size: NSSize(width:width, height:20), flipped:false) { _ in
            NSGraphicsContext.current?.imageInterpolation = .high
            var x: CGFloat = 0
            for (i, item) in entries.enumerated() {
                let inset: CGFloat = item.active ? 2.3 : 0
                let rect = NSRect(x:x,y:0,width:20,height:20).insetBy(dx:inset,dy:inset)
                images[item.source]?.draw(in:rect)
                if item.active {
                    let center = NSPoint(x:x+10,y:10)
                    let angle = CGFloat(90 - (frame % 16) * 360 / 16)
                    let track = NSBezierPath(ovalIn:NSRect(x:x+1.2,y:1.2,width:17.6,height:17.6))
                    track.lineWidth = 2
                    NSColor(calibratedRed:0.16,green:0.5,blue:0.91,alpha:0.28).setStroke()
                    track.stroke()
                    let arc = NSBezierPath()
                    arc.appendArc(withCenter:center,radius:8.8,startAngle:angle,endAngle:angle+228)
                    arc.lineWidth = 2.1
                    arc.lineCapStyle = .round
                    NSColor(srgbRed:0.13,green:0.62,blue:1,alpha:1).setStroke()
                    arc.stroke()
                }
                if item.waiting > 0 {
                    let badge = NSRect(x:x+13,y:0,width:14,height:14)
                    NSColor(srgbRed:0.94,green:0.41,blue:0.02,alpha:1).setFill()
                    NSBezierPath(ovalIn:badge).fill()
                    let label = NSAttributedString(string:"?",attributes:[
                        .font:NSFont.systemFont(ofSize:12,weight:.heavy), .foregroundColor:NSColor.white])
                    label.draw(at:NSPoint(x:badge.midX-label.size().width/2,y:badge.midY-label.size().height/2))
                }
                if item.unread > 0 {
                    let paired = item.waiting > 0 || item.count > 0
                    let dot = NSRect(x:paired ? x : x+13,y:paired ? 10 : 0,width:10,height:10)
                    NSColor.white.setFill()
                    NSBezierPath(ovalIn:dot).fill()
                    NSColor(srgbRed:0.0,green:0.48,blue:1,alpha:1).setFill()
                    NSBezierPath(ovalIn:dot.insetBy(dx:0.9,dy:0.9)).fill()
                }
                if item.waiting == 0 && item.count > 0 && (item.count == 1 || item.unread > 0) {
                    let circle = NSBezierPath(ovalIn:NSRect(x:x+13,y:0,width:11,height:11))
                    NSColor(srgbRed:0.01,green:0.55,blue:0.39,alpha:1).setFill()
                    circle.fill()
                    let mark = NSBezierPath()
                    mark.move(to:NSPoint(x:x+15.8,y:5.5))
                    mark.line(to:NSPoint(x:x+17.9,y:3.5))
                    mark.line(to:NSPoint(x:x+21.4,y:7.6))
                    mark.lineWidth = 1.45
                    mark.lineCapStyle = .round
                    mark.lineJoinStyle = .round
                    NSColor.white.setStroke()
                    mark.stroke()
                } else if item.waiting == 0 && item.count > 1 {
                    let number = item.count > 99 ? "99+" : String(item.count)
                    let attr: [NSAttributedString.Key:Any] = [
                        .font:NSFont.monospacedDigitSystemFont(ofSize:item.count > 99 ? 9 : 10,weight:.bold),
                        .foregroundColor:NSColor.white]
                    let badge = NSRect(x:x+15,y:2,width:widths[i]-15,height:16)
                    NSColor(srgbRed:0.01,green:0.48,blue:0.37,alpha:1).setFill()
                    NSBezierPath(roundedRect:badge,xRadius:7,yRadius:7).fill()
                    let label = NSAttributedString(string:number,attributes:attr)
                    label.draw(at:NSPoint(x:badge.midX-label.size().width/2,y:badge.midY-label.size().height/2))
                }
                x += widths[i] + 4
            }
            return true
        }
        // MenuBarAgent can request a fresh representation on every update.
        // Rasterize a tiny Retina bitmap once, never resample full app artwork on a tick.
        let size = image.size
        guard let rep = NSBitmapImageRep(bitmapDataPlanes:nil,
                    pixelsWide:Int(size.width * 2), pixelsHigh:Int(size.height * 2),
                    bitsPerSample:8, samplesPerPixel:4, hasAlpha:true, isPlanar:false,
                    colorSpaceName:.deviceRGB, bytesPerRow:0, bitsPerPixel:0),
              let context = NSGraphicsContext(bitmapImageRep:rep) else { return image }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x:2,y:2)
        image.draw(in:NSRect(origin:.zero,size:size))
        NSGraphicsContext.restoreGraphicsState()
        rep.size = size
        let result = NSImage(size:size)
        result.addRepresentation(rep)
        result.isTemplate = false
        result.accessibilityDescription = details
        return result
    }
}

struct SliderToggle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack {
                configuration.label.font(.system(size:13))
                Spacer()
                Capsule().fill(configuration.isOn ? teal : Color.secondary.opacity(0.32))
                    .frame(width:32,height:19)
                    .overlay(alignment:configuration.isOn ? .trailing : .leading) {
                        Circle().fill(Color.white).shadow(color:.black.opacity(0.15),radius:1,y:1)
                            .frame(width:15,height:15).padding(2)
                    }
            }.frame(height:23).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue(configuration.isOn ? tr("enabled") : tr("disabled"))
    }
}

struct AppMatch {
    let application: URL?
    let directories: [String]
    let blocked: Bool
    var matched: Bool { application != nil && !directories.isEmpty }
    var label: String {
        if application == nil { return tr("missing") }
        if blocked { return tr("blocked") }
        return matched ? tr("matched") : tr("unused")
    }
    var hint: String {
        guard let url = application else { return tr("install.first") }
        let locations = directories.isEmpty ? [tr("send.first")] : directories
        return ([url.path] + locations).joined(separator:"\n")
    }
    static func detect(_ scanner:Scanner, apps:[Source:URL], disabled:Set<Source> = []) -> [Source:AppMatch] {
        Dictionary(uniqueKeysWithValues:Source.apps.filter { !disabled.contains($0) }.map { source in
            let files = scanner.matchFiles(source)
            let readable = files.filter { FileManager.default.isReadableFile(atPath:$0.path) }
            let dirs = Set(readable.map { url -> String in
                if url.lastPathComponent.hasPrefix("rollout-") { return scanner.root(.codex).path }
                if url.lastPathComponent == "audit.jsonl" { return scanner.root(.cowork).path }
                if source == .gravity { return scanner.root(.gravity).path }
                return url.deletingLastPathComponent().path
            })
            return (source,AppMatch(application:apps[source],directories:dirs.sorted(),blocked:files.count != readable.count))
        })
    }
}

final class Inbox: ObservableObject {
    static let lifetime: TimeInterval = 8
    @Published var unread: [Source: Int] = [:]
    @Published var waiting: [Source: Int] = [:]
    var visibleWaiting: [Source:Int] { waiting.filter { !disabled.contains($0.key) } }
    var waitingTotal: Int { visibleWaiting.values.reduce(0,+) }
    @Published var running: [Source: Int] = [:]
    private var expirations: [Source:[Date]] = [:]
    // A rollout can finish either before or after the desktop marks it unread.
    // Keep a single notice per conversation across both observations.
    @Published private(set) var pinned = Set<DesktopThread>()
    var pinCounts: [Source:Int] {
        Dictionary(grouping:pinned,by:\.source).mapValues { $0.count }
    }
    private var timed = [DesktopThread:Date]()
    private var recentlyRead = [DesktopThread:Date]()
    private var nextExpiry: Timer?
    private var demoPhase = 0
    private var demoID = UUID()
    var visibleRunning: [Source:Int] { running.filter { !disabled.contains($0.key) } }
    func expire(at now: Date = Date()) {
        nextExpiry?.invalidate()
        nextExpiry = nil
        expirations = expirations.compactMapValues { times in
            let left = times.filter { $0 > now }
            return left.isEmpty ? nil : left
        }
        timed = timed.filter { $0.value > now }
        var counts = expirations.mapValues { $0.count }
        for thread in pinned.union(timed.keys) { counts[thread.source,default:0] += 1 }
        if unread != counts { unread = counts; update() }
        if let deadline = (expirations.values.compactMap({ $0.min() }) + timed.values).min() {
            let timer = Timer(fire:deadline,interval:0,repeats:false) { [weak self] _ in self?.expire() }
            nextExpiry = timer
            RunLoop.main.add(timer,forMode:.common)
        }
    }
    @Published var dates: [Source: Date] = [:]
    @Published var disabled = Set((defaults.stringArray(forKey: "disabled") ?? []).compactMap(Source.init(rawValue:))).intersection(Source.apps)
    @Published var counts = [Source:Int]()
    @Published var failures = Set<Source>()
    @Published var error = ""
    @Published var sound = defaults.bool(forKey: "sound")
    @Published var compact = defaults.object(forKey: "compact") as? Bool ?? true
    @Published var settings = false
    @Published var launch = false
    @Published var demo = false
    @Published var hover: Source?
    var update: () -> Void = {}
    var close: () -> Void = {}
    @Published var language = AppLanguage.current
    func selectLanguage(_ selection:AppLanguage) {
        AppLanguage.current = selection
        language = selection
        #if !PREVIEW
        defaults.set(selection.rawValue,forKey:"language")
        #endif
        error = ""
        update()
    }
    @Published var preferences = false
    @Published var showProgress = defaults.object(forKey:"showProgress") as? Bool ?? true
    @Published var matches = [Source:AppMatch]()
    @Published var matching = false
    @Published var didMatch = false
    var rescan: () -> Void = {}
    var pauseSources: (Set<Source>) -> Void = { _ in }
    func matchApps(manual:Bool = true) {
        guard !matching else { return }
        matching = true
        didMatch = false
        let muted = disabled
        let apps = Source.apps.filter { !muted.contains($0) }.reduce(into:[Source:URL]()) { $0[$1] = $1.appURL }
        DispatchQueue.global(qos:.utility).async { [weak self] in
            #if PREVIEW
            let probe = Scanner(home:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),environment:[:])
            #else
            let probe = Scanner()
            #endif
            let results = AppMatch.detect(probe,apps:apps,disabled:muted)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if muted != self.disabled {
                    self.matching = false
                    self.matchApps(manual:false)
                    return
                }
                self.matches = results
                self.icons = Dictionary(uniqueKeysWithValues:Source.apps.map { ($0,$0.appIcon) })
                self.matching = false
                self.didMatch = manual
                if manual { self.rescan() }
                self.update()
            }
        }
    }
    @Published var icons = Dictionary(uniqueKeysWithValues: Source.apps.map { ($0,$0.appIcon) })
    var statusLine: StatusLine {
        if demo && total == 0 && waitingTotal == 0, let example = Source.apps.first(where:{ !disabled.contains($0) }) {
            if demoPhase == 0 && showProgress {
                let active = Source.apps.filter { !disabled.contains($0) }.map { ($0,1) }
                return StatusLine([:],active:Dictionary(uniqueKeysWithValues:active))
            }
            if demoPhase == 1 && example == .codex { return StatusLine([:],waiting:[.codex:1]) }
            return StatusLine([example:1],pins:demoPhase == 2 ? [:] : [example:1])
        }
        return StatusLine(unread,active:showProgress ? visibleRunning : [:],waiting:visibleWaiting,pins:pinCounts)
    }
    var total: Int { unread.values.reduce(0,+) }
    var ordered: [Source] {
        func rank(_ s:Source) -> Int {
            if visibleWaiting[s] != nil { return 3 }
            if unread[s] != nil { return 2 }
            return visibleRunning[s] != nil ? 1 : 0
        }
        return Source.apps.sorted {
            let a = rank($0), b = rank($1)
            if a != b { return a > b }
            return dates[$0,default:.distantPast] > dates[$1,default:.distantPast]
        }
    }
    func receive(_ feed:[Source], counts:[Source:Int], failures:Set<Source>, active:[Source:Int] = [:], waiting:[Source:Int] = [:], codex:CodexNotices = CodexNotices(), now:Date = Date()) {
        let feed = feed.map(\.display)
        let counts = Source.grouped(counts)
        let failures = Set(failures.map(\.display))
        let active = Source.grouped(active)
        let waiting = Source.grouped(waiting)
        if self.counts != counts { self.counts = counts }
        if self.failures != failures { self.failures = failures }
        let changed = running != active || self.waiting != waiting
        let newQuestion = waiting.contains { !disabled.contains($0.key) && $0.value > self.waiting[$0.key,default:0] }
        if running != active { running = active }
        if self.waiting != waiting { self.waiting = waiting }
        let news = feed.filter { !disabled.contains($0) }
        let previousPins = pinned
        let previousTimers = timed
        let current: Set<DesktopThread> = codex.unread.filter { !disabled.contains($0.source) }
        let deadline = now.addingTimeInterval(Self.lifetime)
        recentlyRead = recentlyRead.filter { $0.value > now }
        for thread in pinned.subtracting(current) { recentlyRead[thread] = deadline }
        // Only suppress late duplicate events from the previous turn.
        for thread in codex.started { recentlyRead[thread] = nil }
        if current != pinned { pinned = current }
        for thread in current { timed[thread] = nil }
        for thread in codex.completed where !disabled.contains(thread.source) && !codex.unread.contains(thread) && recentlyRead[thread] == nil {
            timed[thread] = deadline
        }
        let arrivals = current.union(timed.keys).subtracting(previousPins).subtracting(previousTimers.keys)
        let newCompletion = !arrivals.isEmpty
        let noticesChanged = previousPins != pinned || previousTimers != timed
        if newQuestion || !news.isEmpty || newCompletion {
            demo = false
            if sound { NSSound(named:"Glass")?.play() }
            for thread in codex.completed where !disabled.contains(thread.source) { dates[thread.source] = now }
            for source in news {
                expirations[source,default:[]].append(deadline)
                dates[source] = now
            }
        }
        if noticesChanged || !news.isEmpty { expire(at:now) }
        if changed || noticesChanged || !news.isEmpty { update() }
    }
    func clear(_ s: Source? = nil) {
        // Dismiss only short-lived confirmations. A blue dot belongs to
        // the conversation until the source app reports a read.
        timed = timed.filter { s != nil && $0.key.source != s }
        if let s { expirations[s] = nil }
        else { expirations.removeAll(); demo = false }
        expire()
        update()
    }
    func enable(_ s: Source, _ value: Bool) {
        if value {
            disabled.remove(s)
        } else {
            disabled.insert(s)
            pinned = pinned.filter { $0.source != s }
            clear(s)
        }
        demo = false
        running[s] = nil
        waiting[s] = nil
        counts[s] = nil
        matches[s] = nil
        pauseSources(disabled)
        matchApps(manual:false)
        defaults.set(disabled.map(\.rawValue), forKey: "disabled")
        update()
    }
    func open(_ s: Source) {
        guard let url = s.appURL else {
            error = tr("missing.app",s.app)
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, problem in
            DispatchQueue.main.async {
                if problem == nil {
                    if self.pinCounts[s] == nil { self.clear(s) }
                    self.close()
                }
                else { self.error = tr("failed.open",s.app) }
            }
        }
    }
    func login(_ value: Bool) {
        do {
            if value { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch { self.error = tr("login.failed") }
        launch = SMAppService.mainApp.status == .enabled
    }
    func preview() {
        guard !demo, disabled.count < Source.apps.count, waitingTotal == 0, total == 0 else { return }
        settings = false
        demo = true
        demoPhase = 0
        demoID = UUID()
        let id = demoID
        update()
        for (phase,delay) in [(1,1.5),(2,3.5)] {
            DispatchQueue.main.asyncAfter(deadline:.now() + delay) { [weak self] in
                guard let self, self.demo, self.demoID == id else { return }
                self.demoPhase = phase
                self.update()
            }
        }
        if sound { NSSound(named:"Glass")?.play() }
        DispatchQueue.main.asyncAfter(deadline:.now() + 5) { if self.demoID == id { self.demo = false; self.update() } }
    }
}

struct Panel: View {
    var standalone = false
    @ObservedObject var box: Inbox
    private func headerButton(_ name: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action:action) {
            Image(systemName:name).font(.system(size:14,weight:.medium))
                .frame(width:28,height:28).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(.secondary).help(title).accessibilityLabel(title)
    }
    private var configuration: some View {
        VStack(spacing:7) {
            HStack(spacing:2) {
                ForEach([false,true],id:\.self) { prefs in
                    Button {
                        box.preferences = prefs
                        box.error = ""
                    } label: {
                        Text(prefs ? tr("display") : tr("apps"))
                            .font(.system(size:12,weight:.medium))
                            .foregroundStyle(box.preferences == prefs ? Color.primary : .secondary)
                            .frame(maxWidth:.infinity).frame(height:24)
                            .background(RoundedRectangle(cornerRadius:6).fill(box.preferences == prefs ? Color(nsColor:.controlBackgroundColor) : .clear))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(box.preferences == prefs ? .isSelected : [])
                }
            }.padding(3).background(RoundedRectangle(cornerRadius:9).fill(Color.secondary.opacity(0.11)))
            if box.preferences {
                VStack(spacing:8) {
                    Toggle(tr("progress"),isOn:Binding(get:{box.showProgress},set:{box.showProgress=$0; defaults.set($0,forKey:"showProgress"); box.update()}))
                    Toggle(tr("names"),isOn:Binding(get:{!box.compact},set:{box.compact = !$0; defaults.set(!$0,forKey:"compact"); box.update()}))
                    Divider()
                    Toggle(tr("sound"),isOn:Binding(get:{box.sound},set:{box.sound=$0; defaults.set($0,forKey:"sound")}))
                    Toggle(tr("login"),isOn:Binding(get:{box.launch},set:box.login))
                }.padding(.horizontal,3).padding(.vertical,4)
            } else {
                VStack(spacing:0) {
                    ForEach(Source.apps,id:\.self) { source in
                        let match = box.matches[source]
                        let paused = box.disabled.contains(source)
                        Toggle(isOn:Binding(get:{!box.disabled.contains(source)},set:{box.enable(source,$0)})) {
                            HStack(spacing:9) {
                                Image(nsImage:box.icons[source]!).resizable().interpolation(.high).frame(width:25,height:25)
                                Text(source.app).fontWeight(.medium)
                                Spacer(minLength:0)
                                Text(paused ? tr("paused") : (box.matching ? tr("looking") : (match?.label ?? tr("pending"))))
                                    .font(.system(size:11))
                                    .foregroundStyle(match?.blocked == true ? Color.orange : (match?.matched == true ? teal : Color.secondary))
                            }
                        }.help(paused ? tr("paused.help") : (match?.hint ?? tr("lookup"))).frame(height:42)
                    }
                }
            }
        }.toggleStyle(SliderToggle()).tint(teal).padding(.horizontal,16).frame(height:184)
    }

    private func status(_ source: Source) -> String {
        if box.disabled.contains(source) { return tr("paused") }
        if let n = box.visibleWaiting[source] { return n == 1 ? tr("reply") : waitingLabel(n) }
        if let n = box.pinCounts[source] {
            let recent = box.unread[source,default:0] - n
            return tr("unread.chats",n) + (recent > 0 ? tr("also.done",recent) : "")
        }
        if box.failures.contains(source) { return tr("read.failed") }
        if let count = box.unread[source], count > 0 {
            return tr("done.tasks",count)
        }
        if box.visibleRunning[source] != nil {
            let current = tr("working")
            if let date = box.dates[source], Calendar.current.isDateInToday(date) {
                return current + " · " + tr("done.time",date.formatted(Date.FormatStyle(date:.omitted,time:.shortened).locale(Locale(identifier:AppLanguage.current.resolved().rawValue))))
            }
            return current
        }
        if let date = box.dates[source] {
            let style = Date.FormatStyle(date:Calendar.current.isDateInToday(date) ? .omitted : .numeric,time:.shortened)
            return tr("done.time",date.formatted(style.locale(Locale(identifier:AppLanguage.current.resolved().rawValue))))
        }
        if let match = box.matches[source] {
            if match.application == nil || match.blocked { return match.label }
            if match.matched { return tr("listening") }
            if box.counts[source,default:0] == 0 { return match.label }
        }
        if box.counts[source] == nil { return tr("checking") }
        if box.counts[source] == 0 { return tr("first.task") }
        return tr("listening")
    }
    private func row(_ source: Source) -> some View {
        let hasUnread = box.pinCounts[source] != nil
        let n = box.pinCounts[source] ?? box.unread[source, default:0]
        let tint = hasUnread ? Color.blue : teal
        return HStack(spacing:9) {
            Button { box.open(source) } label: {
                HStack(spacing:10) {
                    Image(nsImage:box.icons[source]!).resizable().interpolation(.high).aspectRatio(contentMode:.fit).frame(width:35,height:35)
                    VStack(alignment:.leading,spacing:2) {
                        Text(source.label).font(.system(size:13,weight:.medium))
                        Text(status(source)).font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                    }
                    Spacer(minLength:0)
                    if n > 0 {
                        Text("\(n)").font(.system(size:12,weight:.bold,design:.rounded))
                            .foregroundColor(.white).padding(.horizontal,7).frame(minWidth:21,minHeight:21)
                            .background(tint,in:Capsule())
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(tr("open",source.app))
            if box.visibleWaiting[source] != nil {
                Image(systemName:"questionmark.circle.fill").foregroundStyle(.orange).frame(width:28)
            } else if box.statusLine.entries.contains(where:{ $0.source == source && $0.active }) {
                ProgressView().controlSize(.small).frame(width:28)
            } else if n > 0 && !hasUnread { headerButton("xmark.circle", tr("dismiss")) { box.clear(source) } }
            else {
                Image(systemName: box.disabled.contains(source) ? "pause.circle" : (box.failures.contains(source) ? "exclamationmark.triangle" : "chevron.right"))
                    .font(.system(size:11,weight:.medium)).foregroundStyle(.tertiary).frame(width:28)
            }
        }.padding(.leading,8).padding(.trailing,4).frame(height:49)
            .background(RoundedRectangle(cornerRadius:10).fill(box.hover == source ? Color.primary.opacity(0.07) : (n > 0 ? tint.opacity(0.09) : .clear)))
            .onHover { inside in if inside { box.hover = source } else if box.hover == source { box.hover = nil } }
    }
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:8) {
                Image(systemName:"checkmark.bubble.fill").font(.system(size:19,weight:.medium)).foregroundStyle(teal)
                Text(box.settings ? tr("settings.title") : "DoneBar").font(.system(size:16,weight:.semibold,design:.rounded))
                    .help(tr("version",Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "—"))
                Spacer()
                if box.settings {
                    Menu {
                        Picker(tr("language"),selection:Binding(get:{box.language},set:box.selectLanguage)) {
                            Text(tr("system")).tag(AppLanguage.system)
                            Text("简体中文").tag(AppLanguage.chinese)
                            Text("English").tag(AppLanguage.english)
                        }.pickerStyle(.inline)
                    } label: {
                        Label(tr("language"),systemImage:"globe")
                            .font(.system(size:12,weight:.medium))
                    }.id(box.language).menuStyle(.borderlessButton).fixedSize().help("语言 / Language")
                        .accessibilityLabel("语言 / Language")
                }
                if !box.settings && box.total > box.pinned.count {
                    Button(tr("dismiss.all")) { box.clear() }.buttonStyle(.plain).foregroundStyle(teal)
                }
                headerButton(box.settings ? "chevron.backward.circle" : "gearshape",box.settings ? tr("back") : tr("settings")) {
                    box.settings.toggle()
                    box.error = ""
                    if box.settings {
                        box.preferences = false
                        box.matchApps(manual:false)
                        box.launch = SMAppService.mainApp.status == .enabled
                    }
                }
            }.padding(.leading,17).padding(.trailing,11).frame(height:49)
            Divider()
            if box.settings {
                configuration
            } else {
                VStack(spacing:3) {
                    ForEach(box.ordered,id:\.self) { source in row(source) }
                }.padding(.horizontal,9).frame(height:184)
            }
            Divider()
            HStack(spacing:6) {
                if !box.error.isEmpty { Text(box.error).foregroundStyle(.orange) }
                else if box.settings && !box.preferences {
                    Button { box.matchApps() } label: {
                        Label(box.matching ? tr("matching") : tr("match"),systemImage:"arrow.clockwise")
                    }.buttonStyle(.plain).foregroundStyle(teal).disabled(box.matching || box.disabled.count == Source.apps.count)
                    Spacer()
                    Text(box.disabled.count == Source.apps.count ? tr("paused.all") : (box.didMatch ? tr("matched.count",box.matches.values.filter(\.matched).count,Source.apps.count-box.disabled.count) : tr("local")))
                        .font(.system(size:11)).foregroundStyle(.secondary)
                } else if box.settings && box.preferences {
                    if !standalone && box.disabled.count < Source.apps.count && box.total == 0 && box.waitingTotal == 0 && !box.demo {
                        Button(tr("test.five")) { box.preview() }.buttonStyle(.plain).foregroundStyle(teal)
                    } else {
                        Text(tr("pins")).foregroundStyle(.secondary)
                    }
                } else if box.waitingTotal > 0 {
                    Image(systemName:"questionmark.circle.fill").foregroundStyle(.orange)
                    Text(waitingLabel(box.waitingTotal)).foregroundStyle(.secondary)
                } else if !box.pinned.isEmpty {
                    Circle().fill(Color.blue).frame(width:8,height:8)
                    Text(tr("read")).foregroundStyle(.secondary)
                } else if box.demo {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(teal)
                    Text(tr("test.running")).foregroundStyle(teal)
                } else {
                    Circle().fill(box.disabled.count == Source.apps.count ? Color.secondary : teal).frame(width:6,height:6)
                    Text(box.total > 0 ? tr("timer") : (!box.visibleRunning.isEmpty ? tr("busy") : (box.disabled.count == Source.apps.count ? tr("paused") : tr("monitoring")))).foregroundStyle(.secondary)
                }
                Spacer()
                headerButton("power",tr("quit")) { NSApp.terminate(nil) }
            }.font(.system(size:12)).padding(.leading,18).padding(.trailing,11).frame(height:41)
        }.frame(width:304)
    }
}

struct Dashboard: View {
    @ObservedObject var box: Inbox
    var body: some View {
        VStack(spacing: 0) {
            Panel(standalone:true,box:box)
            Divider()
            HStack {
                Button(tr("test")) { box.preview() }.controlSize(.small).disabled(box.disabled.count == Source.apps.count || box.demo || box.total > 0 || box.waitingTotal > 0)
                Spacer()
                Button { box.close() } label: {
                    Label(tr("hide"), systemImage: "menubar.rectangle")
                }.controlSize(.small).keyboardShortcut("w", modifiers: .command)
                    .help(tr("hide.help"))
            }.padding(.horizontal, 16).frame(height: 42)
        }.frame(width: 304)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let box = Inbox()
    private var watcher: Watcher!
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private var lastCount = 0
    private var wasSpinning = false
    private var lastWaiting = 0
    private var spinTimer: Timer?
    private var spinFrames: [NSImage] = []
    private var phase = 0
    private var frameKey = ""
    private func animate(_ line: StatusLine, button: NSStatusBarButton) {
        let animate = line.spinning && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let key = line.details + (animate ? "/spin" : "/still")
        if frameKey == key { return }
        frameKey = key
        spinTimer?.invalidate()
        spinTimer = nil
        spinFrames.removeAll()
        guard !line.entries.isEmpty else { return }
        spinFrames = (0..<(animate ? 16 : 1)).map { line.icons(box.icons,frame:$0) }
        phase = 0
        button.image = spinFrames[0]
        guard animate else { return }
        let timer = Timer(timeInterval:1.0/12.0,repeats:true) { [weak self] _ in
            guard let self, !self.spinFrames.isEmpty else { return }
            self.phase = (self.phase + 1) % self.spinFrames.count
            self.item.button?.image = self.spinFrames[self.phase]
        }
        timer.tolerance = 0.012
        RunLoop.main.add(timer,forMode:.common)
        spinTimer = timer
    }
    private var dashboard: NSWindow?
    private var keyMonitor: Any?
    private func showDashboard() {
        if popover.isShown { popover.performClose(nil) }
        if dashboard == nil {
            let controller = NSHostingController(rootView: Dashboard(box: box))
            let window = NSWindow(contentViewController: controller)
            window.title = "DoneBar"
            window.titleVisibility = .hidden
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.setContentSize(NSSize(width:304, height:318))
            dashboard = window
        }
        guard let window = dashboard else { return }
        if !window.isVisible || window.screen == nil {
            box.settings = false
            box.error = ""
            box.hover = nil
            window.center()
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showDashboard()
        return false
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "DoneBarMain"
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on:[.leftMouseUp,.rightMouseUp])
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView:Panel(box:box))
        box.close = { [weak self] in
            self?.popover.performClose(nil)
            self?.dashboard?.orderOut(nil)
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  event.charactersIgnoringModifiers == "w" else { return event }
            self.box.close()
            return nil
        }
        box.update = { [weak self] in self?.refresh() }
        refresh()
        watcher = Watcher { [weak self] feed, counts, failures, active, waiting, codex in
            DispatchQueue.main.async { self?.box.receive(feed,counts:counts,failures:failures,active:active,waiting:waiting,codex:codex) }
        }
        box.rescan = { [weak self] in
            self?.frameKey = ""
            self?.watcher.rescan()
        }
        box.matchApps(manual:false)
        box.pauseSources = { [weak self] apps in self?.watcher.setPaused(apps) }
        watcher.start(paused:box.disabled)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName:NSWorkspace.didLaunchApplicationNotification,object:nil,queue:.main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let id = app.bundleIdentifier, Source.apps.contains(where:{ $0.bundleIDs.contains(id) }) else { return }
            self?.box.matchApps(manual:false)
        }
        workspace.addObserver(forName:NSWorkspace.didWakeNotification,object:nil,queue:.main) { [weak self] _ in
            self?.box.expire()
            self?.watcher.rescan()
        }
        workspace.addObserver(forName:NSWorkspace.didTerminateApplicationNotification,object:nil,queue:.main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let id = app.bundleIdentifier else { return }
            let ended = Source.allCases.filter { $0.bundleIDs.contains(id) }
            if !ended.isEmpty { self?.watcher.ended(ended) }
        }
        DispatchQueue.main.async { [weak self] in self?.showDashboard() }
    }
    func refresh() {
        guard let button = item.button else { return }
        let n = box.total
        let line = box.statusLine
        let busy = !line.entries.isEmpty
        let symbol = busy ? "checkmark.circle.fill" : (box.disabled.count == Source.apps.count ? "pause.circle" : "bubble.left")
        let config = NSImage.SymbolConfiguration(pointSize:15, weight:.medium)
        var image = (NSImage(systemSymbolName:symbol,accessibilityDescription:"DoneBar") ??
                     NSImage(systemSymbolName:"checkmark.circle",accessibilityDescription:"DoneBar"))?.withSymbolConfiguration(config)
        if busy {
            image = image?.withSymbolConfiguration(.init(paletteColors:[NSColor.systemGreen]))
            image?.isTemplate = false
        } else { image?.isTemplate = true }
        let showIcons = box.compact && busy
        let titleText = showIcons ? line.compactTitle : line.text
        let title = (box.demo ? (titleText.isEmpty ? tr("demo") : tr("demo") + " · ") : "") + titleText
        if showIcons || line.spinning || line.waitingTotal > 0 || !box.pinned.isEmpty {
            animate(line,button:button)
        } else {
            animate(StatusLine([:]),button:button)
            button.image = image
        }
        button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        button.title = title.isEmpty ? "" : " " + title
        button.font = .systemFont(ofSize:12,weight:.medium)
        let description = busy ? line.details : tr("idle.help")
        button.toolTip = box.demo ? tr("test") : description
        button.setAccessibilityLabel(busy ? "DoneBar · " + description : description)
        if (box.waitingTotal > lastWaiting || n > lastCount || (line.spinning && !wasSpinning) || box.demo) && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let pulse = CAKeyframeAnimation(keyPath:"opacity")
            pulse.values = [1,0.32,1,0.32,1]
            pulse.duration = 1.25
            button.wantsLayer = true
            button.layer?.add(pulse, forKey:"donebar-pulse")
        }
        lastCount = n
        wasSpinning = line.spinning
        lastWaiting = box.waitingTotal
    }
    @objc func toggle() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            box.clear()
            return
        }
        if popover.isShown { popover.performClose(nil); return }
        if dashboard?.isVisible == true { dashboard?.orderOut(nil) }
        guard let button = item.button else { return }
        box.settings = false
        box.error = ""
        NSApp.activate()
        popover.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)
        popover.contentViewController?.view.window?.makeKey()
    }
}

@main struct DoneBar {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        #if PREVIEW
        AppLanguage.current = .chinese
        let box = Inbox()
        precondition(AppLanguage.system.resolved(["zh-Hans-CN"]) == .chinese)
        precondition(AppLanguage.system.resolved(["fr-FR","en-US"]) == .english)
        precondition(AppLanguage.system.resolved(["de-DE"]) == .english)
        precondition(AppLanguage.english.resolved(["zh-CN"]) == .english)
        box.sound = false
        box.disabled = []
        box.counts = [.codex:1,.code:1,.gravity:1]
        box.showProgress = true
        box.matches = Dictionary(uniqueKeysWithValues:Source.apps.map {
            ($0,AppMatch(application:URL(fileURLWithPath:"/Applications/"+$0.app+".app"),directories:["demo"],blocked:false))
        })
        let isolated = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let missing = AppMatch.detect(Scanner(home:isolated),apps:[.code:URL(fileURLWithPath:"/Applications/Claude.app")])
        precondition(missing[.code]?.label == "等待首次使用" && missing[.gravity]?.label == "未找到应用")
        let excluded = AppMatch.detect(Scanner(home:isolated),apps:[:],disabled:[.code])
        precondition(excluded[.code] == nil && excluded.count == 2)
        let matchTest = Inbox()
        matchTest.disabled = []
        var rescans = 0
        matchTest.rescan = { rescans += 1 }
        matchTest.matchApps()
        let timeout = Date().addingTimeInterval(5)
        while matchTest.matching && Date() < timeout { RunLoop.current.run(until:Date().addingTimeInterval(0.05)) }
        precondition(matchTest.didMatch && rescans == 1 && matchTest.matches.count == 3)
        print("PASS missing installation, fresh profile, manual match callback")
        for mode in ["empty","unread","busy","settings","preferences"] {
            if mode == "unread" { box.receive([],counts:box.counts,failures:[],codex:CodexNotices(unread:[DesktopThread(host:"claude-chat",id:"demo"),DesktopThread(host:"antigravity",id:"demo")])) }
            if mode == "busy" { box.receive([.codex,.codex,.gravity],counts:box.counts,failures:[]) }
            box.settings = mode == "settings" || mode == "preferences"
            box.preferences = mode == "preferences"
            let originalPins = box.pinned
            for language in [AppLanguage.english,.chinese] {
                box.selectLanguage(language)
                let test = StatusLine([.code:1],waiting:[.codex:2],pins:[.code:1])
                precondition(test.compactTitle == (language == .english ? "Needs input ×2" : "待回复 ×2"))
                precondition(test.details.contains(language == .english ? "Unread 1" : "未读 1"))
                precondition(box.pinned == originalPins)
                let prefix = language == .english ? "en-" : ""
                let view = NSHostingView(rootView:Panel(box:box).background(Color(nsColor:.windowBackgroundColor)).environment(\.colorScheme,.light))
                view.appearance = NSAppearance(named:.aqua)
                let window = NSWindow(contentRect:NSRect(x:0,y:0,width:304,height:275),styleMask:[.borderless],backing:.buffered,defer:false)
                window.appearance = view.appearance
                window.contentView = view
                view.layoutSubtreeIfNeeded()
                let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
                view.cacheDisplay(in:view.bounds,to:bitmap)
                try! bitmap.representation(using:.png,properties:[:])!.write(to: URL(fileURLWithPath:"work/\(prefix)\(mode).png"))
            }
        }
        print("PASS English and Chinese, system fallback, live language switch and preserved pins")
        precondition(box.total == 3 && box.unread[.codex] == 2)
        box.clear(.codex)
        precondition(box.total == 1 && box.ordered.first == .gravity)
        box.clear()
        precondition(box.total == 0)
        box.disabled = [.gravity]
        box.receive([.gravity],counts:box.counts,failures:[])
        precondition(box.total == 0)
        box.preview()
        precondition(box.demo && box.total == 0)
        print("PASS unread counts, single and bulk read, mute and demo")
        precondition(box.statusLine.entries.map(\.source) == [.codex,.code])
        box.demo = false
        precondition(box.statusLine.text.isEmpty)
        box.disabled = []
        box.receive([.code,.codex,.codex],counts:box.counts,failures:[])
        precondition(box.statusLine.text == "Codex ×2 · Claude")
        box.clear(.codex)
        precondition(box.statusLine.text == "Claude")
        box.receive([.cowork,.gravity],counts:box.counts,failures:[])
        precondition(box.statusLine.text == "Claude ×2 · Antigravity")
        box.clear()
        precondition(box.statusLine.entries.isEmpty)
        for mask in 1..<(1 << Source.apps.count) {
            let sources = Source.apps.enumerated().filter { (mask & (1 << $0.offset)) != 0 }.map(\.element)
            let line = StatusLine(Dictionary(uniqueKeysWithValues:sources.map { ($0,2) }))
            precondition(line.entries.map(\.source) == sources && !line.text.isEmpty)
            precondition(line.icons(box.icons).size.width > 0)
        }
        print("PASS 7 source combinations, individual unread labels and dismissal")
        let start = Date()
        box.receive([.codex,.code],counts:box.counts,failures:[],active:[.codex:1],now:start)
        box.receive([.codex],counts:box.counts,failures:[],active:[.codex:1],now:start.addingTimeInterval(3))
        box.expire(at:start.addingTimeInterval(8.1))
        precondition(box.unread == [.codex:1] && !box.statusLine.spinning)
        precondition(box.statusLine.text == "Codex" && box.visibleRunning[.codex] != nil)
        box.expire(at:start.addingTimeInterval(11.1))
        precondition(box.total == 0 && box.statusLine.spinning)
        box.clear()
        precondition(box.statusLine.spinning)
        box.receive([],counts:box.counts,failures:[])
        precondition(box.statusLine.entries.isEmpty)
        print("PASS independent expiry and concurrent running sessions")
        let sample = StatusLine([.codex:1,.code:1], active:[.codex:1,.gravity:1])
        let priority = StatusLine([.codex:1],active:[.codex:2,.gravity:1])
        precondition(!priority.spinning && priority.text == "Codex" && priority.entries.count == 1)
        precondition(priority.details.contains("已完成") && !priority.details.contains("处理中"))
        precondition(!sample.spinning && sample.text == "Codex · Claude")
        box.receive([.code],counts:box.counts,failures:[],active:[.codex:2])
        box.receive([],counts:box.counts,failures:[],active:[.gravity:1])
        precondition(!box.statusLine.spinning && box.statusLine.text == "Claude")
        box.clear()
        precondition(box.statusLine.spinning && box.statusLine.entries.first?.source == .gravity)
        box.receive([.codex],counts:box.counts,failures:[],active:[.codex:2])
        box.receive([],counts:box.counts,failures:[],active:[:])
        box.expire(at:Date().addingTimeInterval(9))
        precondition(box.statusLine.entries.isEmpty)
        print("PASS messages preempt spinners globally, restore current active set or idle")
        let single = StatusLine([:],active:[.codex:1])
        for jobs in [2,3,12,103] {
            let concurrent = StatusLine([:],active:[.codex:jobs])
            precondition(concurrent.entries.count == 1 && concurrent.spinning)
            precondition(concurrent.details == "Codex · 处理中" && concurrent.text == single.text)
            precondition(concurrent.icons(box.icons,frame:4).tiffRepresentation == single.icons(box.icons,frame:4).tiffRepresentation)
        }
        box.showProgress = false
        box.receive([],counts:[:],failures:[],active:[.code:1])
        precondition(box.statusLine.entries.isEmpty && box.visibleRunning[.code] == 1)
        box.receive([],counts:[:],failures:[],active:[.codex:1],waiting:[.codex:1])
        precondition(box.statusLine.compactTitle == "待回复")
        box.showProgress = true
        print("PASS hide progress without muting important notices")
        print("PASS identical spinner image and labels with one or many jobs")
        let motion = StatusLine([:],active:[.codex:2,.gravity:1])
        box.receive([.code,.codex],counts:box.counts,failures:[],active:[.codex:2,.gravity:1],waiting:[.codex:1])
        precondition(!box.statusLine.spinning && box.statusLine.text == "Codex 待回复 · Claude")
        precondition(box.ordered.first == .codex)
        box.expire(at:Date().addingTimeInterval(10))
        box.clear()
        precondition(box.statusLine.compactTitle == "待回复" && !box.statusLine.spinning)
        box.receive([],counts:box.counts,failures:[],active:[.codex:2],waiting:[.codex:2])
        precondition(box.statusLine.compactTitle == "待回复 ×2")
        box.disabled = [.codex]
        precondition(box.statusLine.entries.isEmpty)
        box.disabled = []
        box.receive([],counts:box.counts,failures:[],active:[.codex:2])
        precondition(box.statusLine.spinning && box.waitingTotal == 0)
        print("PASS awaiting input, concurrent completions, expiry, mute and resume")
        let a = DesktopThread(host:"local",id:"a"), b = DesktopThread(host:"local",id:"b")
        let pinnedBox = Inbox()
        pinnedBox.sound = false
        pinnedBox.disabled = []
        func deliver(_ seconds:Double, unread:Set<DesktopThread>, finished:Set<DesktopThread> = []) {
            pinnedBox.receive([],counts:[:],failures:[],active:[.codex:2],
                              codex:CodexNotices(unread:unread,completed:finished),now:start.addingTimeInterval(seconds))
        }
        deliver(0,unread:[],finished:[a])
        precondition(pinnedBox.statusLine.compactTitle == "已完成")
        deliver(0.4,unread:[a])
        precondition(pinnedBox.total == 1)
        pinnedBox.expire(at:start.addingTimeInterval(19))
        let blue = pinnedBox.statusLine
        precondition(pinnedBox.total == 1 && blue.compactTitle.isEmpty && !blue.spinning)
        precondition(blue.text == "Codex" && blue.details.contains("未读 1") && !blue.details.contains("已完成"))
        let both = StatusLine([.codex:1],active:[.codex:1],waiting:[.codex:1],pins:[.codex:1])
        precondition(both.compactTitle == "待回复" && !both.spinning)
        deliver(20,unread:[a,b])
        deliver(20.3,unread:[a,b],finished:[b])
        precondition(pinnedBox.total == 2 && pinnedBox.statusLine.compactTitle.isEmpty)
        precondition(pinnedBox.statusLine.icons(box.icons).tiffRepresentation == blue.icons(box.icons).tiffRepresentation)
        precondition(pinnedBox.statusLine.details.contains("未读 2"))
        print("PASS identical single/multiple unread icons with counts retained for accessibility")
        deliver(21,unread:[b])
        precondition(pinnedBox.total == 1 && pinnedBox.pinned == [b])
        deliver(22,unread:[])
        precondition(pinnedBox.total == 0 && pinnedBox.statusLine.spinning)
        deliver(26,unread:[a])
        pinnedBox.clear()
        deliver(27,unread:[a])
        precondition(pinnedBox.total == 1)
        deliver(28,unread:[])
        deliver(29,unread:[a])
        precondition(pinnedBox.total == 1)
        deliver(30,unread:[])
        deliver(31,unread:[],finished:[a])
        precondition(pinnedBox.total == 0)
        pinnedBox.receive([],counts:[:],failures:[],codex:CodexNotices(completed:[a],started:[a]),now:start.addingTimeInterval(33))
        precondition(pinnedBox.total == 1)
        print("PASS fast follow-up survives previous turn suppression")
        print("PASS 19s unread with other tasks, either delivery order, partial reads, protected pins and new reply")
        let mixed = Inbox()
        mixed.disabled = []
        mixed.sound = false
        let notice = CodexNotices(unread:[a])
        mixed.receive([],counts:[:],failures:[],active:[.codex:1,.code:1],codex:notice,now:start)
        let thinking = mixed.statusLine
        precondition(thinking.entries.filter(\.active).map(\.source) == [.code] && thinking.entries.first?.unread == 1)
        mixed.receive([.code],counts:[:],failures:[],active:[.codex:1],codex:notice,now:start.addingTimeInterval(7))
        let completed = mixed.statusLine
        precondition(completed.compactTitle == "已完成" && !completed.spinning && completed.entries.last?.source == .code)
        mixed.expire(at:start.addingTimeInterval(16))
        precondition(mixed.statusLine.text == "Codex" && mixed.pinCounts == [.codex:1])
        print("PASS Codex unread remains visible through Claude processing and completion")
        let chat = DesktopThread(host:"claude-chat",id:"demo")
        mixed.receive([],counts:[:],failures:[],active:[.codex:1],codex:CodexNotices(unread:[chat]),now:start.addingTimeInterval(25))
        mixed.expire(at:start.addingTimeInterval(3600))
        let claudeBlue = mixed.statusLine
        precondition(claudeBlue.entries.first(where: { $0.source == .code })?.unread == 1 && claudeBlue.compactTitle.isEmpty)
        mixed.receive([],counts:[:],failures:[],codex:CodexNotices(unread:[chat,a],completed:[chat]))
        let twoApps = mixed.statusLine
        precondition(twoApps.compactTitle.isEmpty && mixed.total == 2)
        mixed.clear(.codex)
        precondition(mixed.total == 2)
        mixed.receive([],counts:[:],failures:[],codex:CodexNotices(unread:[chat]))
        precondition(mixed.statusLine.text == "Claude" && mixed.pinCounts == [.code:1])
        mixed.receive([],counts:[:],failures:[])
        precondition(mixed.total == 0)
        print("PASS Claude unread retention, cross-app dismissal, opening and deduplication")
        precondition(mixed.ordered.count == 3 && Set(mixed.ordered.map(\.app)) == ["Claude","Codex","Antigravity"])
        mixed.receive([],counts:[.code:2,.cowork:3],failures:[],active:[.code:1,.cowork:1])
        precondition(mixed.statusLine.spinning && mixed.statusLine.entries.count == 1 && mixed.counts[.code] == 5)
        let ag = DesktopThread(host:"antigravity",id:"demo")
        mixed.receive([.cowork],counts:[:],failures:[],active:[.code:1],codex:CodexNotices(unread:[chat,ag],completed:[ag]),now:start)
        let combined = mixed.statusLine.icons(mixed.icons).tiffRepresentation
        mixed.expire(at:start.addingTimeInterval(86400))
        precondition(combined != mixed.statusLine.icons(mixed.icons).tiffRepresentation)
        print("PASS distinguish Cowork completion while Claude has unread messages")
        mixed.clear()
        precondition(mixed.statusLine.compactTitle.isEmpty && mixed.pinned == [ag,chat])
        let before = mixed.statusLine
        mixed.receive([],counts:[:],failures:[],codex:CodexNotices(unread:[chat]))
        precondition(mixed.statusLine.text == "Claude" && mixed.pinCounts == [.code:1])
        print("PASS 3 applications, single Claude spinner, 24-hour pins and scoped read")
        let sequence = [before,mixed.statusLine]
        let states = HStack(spacing:10) {
            ForEach(sequence.indices,id:\.self) { i in
                if i > 0 { Image(systemName:"arrow.right").foregroundStyle(.gray) }
                HStack(spacing:4) {
                    Image(nsImage:sequence[i].icons(box.icons,frame:3))
                    if !sequence[i].compactTitle.isEmpty {
                        Text(sequence[i].compactTitle).font(.system(size:12,weight:.medium)).foregroundStyle(.white)
                    }
                }
            }
        }.fixedSize().padding(8).background(Color(white:0.17))
        let sequencePreview = ImageRenderer(content:states)
        sequencePreview.scale = 2
        let png = NSBitmapImageRep(cgImage:sequencePreview.cgImage!)
        try! png.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"work/priority.png"))
        var frames = Set<Data>()
        for phase in 0..<16 {
            let v = Image(nsImage:motion.icons(box.icons,frame:phase)).padding(6).background(Color(white:0.17))
            let r = ImageRenderer(content:v)
            r.scale = 2
            let bm = NSBitmapImageRep(cgImage:r.cgImage!)
            let data = bm.representation(using:.png,properties:[:])!
            frames.insert(data)
            if phase == 0 { try! data.write(to:URL(fileURLWithPath:"work/spinning.png")) }
        }
        precondition(frames.count == 16)
        print("PASS 16 distinct spinner frames")
        let examples = [sample,StatusLine([.codex:2,.code:3,.gravity:27])]
        for (i,example) in examples.enumerated() {
            let bar = HStack(spacing:7) {
                Image(systemName:"checkmark.circle.fill").foregroundStyle(.green).font(.system(size:15,weight:.medium))
                Text(example.text).font(.system(size:12,weight:.medium)).foregroundStyle(.white)
                Divider().frame(height:16).padding(.horizontal,7)
                Image(nsImage:example.icons(box.icons))
            }.padding(.horizontal,12).frame(height:30).background(Color(white:0.17))
            let r = ImageRenderer(content:bar.environment(\.colorScheme,.dark))
            r.scale = 2
            let bm = NSBitmapImageRep(cgImage:r.cgImage!)
            try! bm.representation(using:.png,properties:[:])!.write(to: URL(fileURLWithPath:"work/bar-\(i).png"))
        }
        if CommandLine.arguments.contains("--real-expiry") {
            box.receive([.codex],counts:box.counts,failures:[],active:[.codex:2,.code:1])
            mixed.receive([.cowork],counts:[:],failures:[],codex:CodexNotices(unread:[chat,ag]))
            let startTime = Date()
            RunLoop.main.run(until:startTime.addingTimeInterval(7))
            precondition(box.total == 1 && !box.statusLine.spinning && box.statusLine.text == "Codex")
            RunLoop.main.run(until:startTime.addingTimeInterval(8.5))
            precondition(box.total == 0 && box.statusLine.spinning)
            precondition(box.statusLine.entries.map(\.source) == [.codex,.code] && box.statusLine.entries.allSatisfy { $0.active })
            precondition(mixed.total == 2 && mixed.pinned == [chat,ag])
            print("PASS live eight second timer and spinner restoration, both blue pins survived")
        }
        #else
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
        #endif
    }
}
