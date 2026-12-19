// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import AVFoundation
import UniformTypeIdentifiers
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
private func waitingLabel(_ count:Int, source:Source = .codex) -> String {
    if source == .gravity { return count == 1 ? tr("approval") : tr("approval.count",count) }
    return count == 1 ? tr("waiting") : tr("waiting.count",count)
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

// A monochrome robot with a transparent visor. The menu bar supplies
// the foreground color, including when the status button is highlighted.
private enum MenuMark {
    static func check(in rect:NSRect, weight:CGFloat, color:NSColor) {
        let tick = NSBezierPath()
        tick.move(to:NSPoint(x:rect.minX,y:rect.minY+rect.height*0.44))
        tick.line(to:NSPoint(x:rect.minX+rect.width*0.37,y:rect.minY))
        tick.line(to:NSPoint(x:rect.maxX,y:rect.maxY))
        tick.lineWidth = weight
        tick.lineCapStyle = .round
        tick.lineJoinStyle = .round
        color.setStroke()
        tick.stroke()
    }

    static let idle:NSImage = {
        let image = NSImage(size:NSSize(width:20,height:20),flipped:false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.beginTransparencyLayer(auxiliaryInfo:nil)
            NSColor.black.setFill()
            func rounded(_ rect:NSRect,_ radius:CGFloat) {
                NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius).fill()
            }
            rounded(NSRect(x:9,y:14,width:2,height:4),1)
            NSBezierPath(ovalIn:NSRect(x:8,y:16,width:4,height:4)).fill()
            rounded(NSRect(x:0,y:6,width:20,height:5),1.6)
            rounded(NSRect(x:2,y:2,width:16,height:13),4.5)
            context.setBlendMode(.destinationOut)
            rounded(NSRect(x:4,y:5,width:12,height:7),3)
            context.setBlendMode(.normal)
            for x:CGFloat in [6,12] {
                rounded(NSRect(x:x,y:6.5,width:2,height:4),1)
            }
            context.endTransparencyLayer()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "DoneBar"
        return image
    }()
}

enum RunningCounts:String, CaseIterable {
    case off, perApp, total, both
    var showsApps:Bool { self == .perApp || self == .both }
    var showsTotal:Bool { self == .total || self == .both }
    var title:String { tr("runningCounts." + rawValue) }
}

// Each app occupies one slot. Its own pending alerts take precedence over motion.
struct StatusLine {
    struct Entry {
        let source: Source
        let count: Int
        let active: Bool
        let jobs: Int
        let showBadge: Bool
        let waiting: Int
        let unread: Int
        var name: String { source.app }
        var iconWidth: CGFloat {
            if showBadge { return jobs < 10 ? 27 : (jobs < 100 ? 33 : 37) }
            if waiting > 0 { return 27 }
            if count > 1 { return count < 10 ? 35 : (count < 100 ? 41 : 47) }
            if count == 1 { return 27 }
            return unread > 0 ? 24 : 20
        }
        var actionable: Bool { waiting > 0 || unread > 0 || count > 0 }
        var description: String {
            if waiting > 0 { return name + " " + waitingLabel(waiting,source:source) }
            if unread > 0 { return name }
            let done = count > 1 ? " ×\(count)" : ""
            let work = active ? "◌ " : ""
            return work + name + done
        }
    }
    let entries: [Entry]
    let countMode: RunningCounts
    var runningTotal:Int { entries.reduce(0) { $0 + $1.jobs } }
    var totalLabel:String? {
        guard countMode.showsTotal, runningTotal > 1 else { return nil }
        // Avoid repeating the same number next to a single busy app.
        if entries.contains(where:{ $0.showBadge && $0.jobs == runningTotal }) { return nil }
        return String(runningTotal)
    }
    var spinning: Bool { entries.contains { $0.active } }
    var waitingTotal: Int { entries.reduce(0) { $0 + $1.waiting } }
    var requestTitle: String {
        let pending = entries.filter { $0.waiting > 0 }
        if pending.count > 1 { return tr("requests",waitingTotal) }
        guard let item = pending.first else { return "" }
        return waitingLabel(item.waiting,source:item.source)
    }
    var compactTitle: String {
        var labels = [String]()
        if waitingTotal > 0 { labels.append(requestTitle) }
        if entries.contains(where: { $0.count > 0 && $0.waiting == 0 && $0.unread == 0 }) { labels.append(tr("done")) }
        if let totalLabel { labels.append(totalLabel) }
        return labels.joined(separator:" · ")
    }
    init(_ counts: [Source:Int], active: [Source:Int] = [:], waiting: [Source:Int] = [:], pins:[Source:Int] = [:], countMode:RunningCounts = .off) {
        self.countMode = countMode
        entries = Source.apps.compactMap { source in
            let count = counts[source,default:0]
            let questions = waiting[source,default:0]
            let jobs = max(0,active[source,default:0])
            let running = questions == 0 && count == 0 && jobs > 0
            guard count > 0 || running || questions > 0 else { return nil }
            let unread = min(count,pins[source,default:0])
            return Entry(source:source, count:count-unread, active:running, jobs:jobs,
                         showBadge:running && countMode.showsApps && jobs > 1,
                         waiting:questions, unread:unread)
        }
    }
    var text: String { (entries.map(\.description) + [totalLabel].compactMap { $0 }).joined(separator:" · ") }
    var details: String {
        var lines = entries.map { item in
            var state = [String]()
            if item.waiting > 0 { state.append(item.source == .gravity ? waitingLabel(item.waiting,source:.gravity) : tr("detail.waiting",item.waiting)) }
            if item.unread > 0 { state.append(tr("detail.unread",item.unread)) }
            if countMode != .off && item.jobs > 0 {
                state.append(tr("runningCounts.busy",item.jobs))
            } else if item.active { state.append(tr("working")) }
            if item.count > 0 { state.append(tr("detail.count",item.count)) }
            return item.source.label + " · " + state.joined(separator:" · ")
        }
        if totalLabel != nil { lines.append(tr("runningCounts.sum",runningTotal)) }
        return lines.joined(separator:"\n")
    }

    // The icon strip has variable-width badges and a four-point gap.
    func iconTarget(at x:CGFloat) -> Source? {
        var left: CGFloat = 0
        for item in entries {
            if x >= left && x < left + item.iconWidth && item.actionable { return item.source }
            left += item.iconWidth + 4
        }
        return nil
    }

    func icons(_ images: [Source:NSImage], frame: Int = 0) -> NSImage {
        let widths = entries.map(\.iconWidth)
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
                if item.showBadge {
                    let badge = NSRect(x:x+14,y:0,width:widths[i]-14,height:13)
                    NSColor(srgbRed:0.03,green:0.37,blue:0.76,alpha:1).setFill()
                    NSBezierPath(roundedRect:badge,xRadius:6.5,yRadius:6.5).fill()
                    let label = NSAttributedString(string:item.jobs > 99 ? "99+" : String(item.jobs),attributes:[
                        .font:NSFont.monospacedDigitSystemFont(ofSize:item.jobs > 99 ? 9 : 10,weight:.bold),
                        .foregroundColor:NSColor.white])
                    label.draw(at:NSPoint(x:badge.midX-label.size().width/2,y:badge.midY-label.size().height/2))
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
                if item.waiting == 0 && item.count > 0 {
                    let badge = NSRect(x:x+12,y:0,width:widths[i]-12,height:15)
                    let shape = NSBezierPath(roundedRect:badge,xRadius:7.5,yRadius:7.5)
                    NSColor.white.setFill()
                    shape.fill()
                    NSColor(srgbRed:0.0,green:0.53,blue:0.37,alpha:1).setFill()
                    NSBezierPath(roundedRect:badge.insetBy(dx:0.8,dy:0.8),xRadius:6.7,yRadius:6.7).fill()
                    MenuMark.check(in:NSRect(x:badge.minX+4,y:4.8,width:7,height:5.5),weight:1.9,color:.white)
                    if item.count > 1 {
                        let number = item.count > 99 ? "99+" : String(item.count)
                        let label = NSAttributedString(string:number,attributes:[
                            .font:NSFont.monospacedDigitSystemFont(ofSize:item.count > 99 ? 9 : 10,weight:.bold),
                            .foregroundColor:NSColor.white])
                        label.draw(at:NSPoint(x:badge.minX+13,y:badge.midY-label.size().height/2))
                    }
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

struct AlertCue: Equatable {
    enum Kind { case request, reply, done, test }
    let source: Source
    let kind: Kind
    var thread: DesktopThread? = nil
    var title: String {
        switch kind {
        case .request: return waitingLabel(1,source:source)
        case .reply: return tr("new.reply")
        case .done: return tr("done")
        case .test: return tr("test")
        }
    }
    var symbol: String {
        switch kind {
        case .request: return "questionmark.circle.fill"
        case .reply: return "bubble.left.fill"
        case .done: return "checkmark.circle.fill"
        case .test: return "bell.fill"
        }
    }
    var color: Color {
        switch kind {
        case .request: return Color(red:1,green:0.70,blue:0.23)
        case .reply: return Color(red:0.35,green:0.76,blue:1)
        case .done, .test: return Color(red:0.25,green:0.93,blue:0.70)
        }
    }
    var priority:Int {
        switch kind {
        case .request: return 3
        case .reply: return 2
        case .done: return 1
        case .test: return 0
        }
    }
    // One actionable row per application. An approval always wins for its
    // own app. Preserve the incoming order for cues with equal priority.
    static func grouped(_ incoming:[Self], keeping previous:[Self] = []) -> [Self] {
        let candidates = incoming + previous
        return candidates.sorted { $0.priority > $1.priority }.reduce(into:[]) { result, cue in
            if !result.contains(where:{ $0.source == cue.source }) { result.append(cue) }
        }
    }
}

// No prompts, thread names or message text appear in the banner.
struct FlashCard: View {
    var cues: [AlertCue]
    let icons: [Source:NSImage]
    let reducedMotion: Bool
    let open: (AlertCue) -> Void
    private let start = Date()
    var body: some View {
        TimelineView(.animation(minimumInterval:1.0/30,paused:reducedMotion)) { context in
            let elapsed = max(0,context.date.timeIntervalSince(start))
            card(intensity:reducedMotion ? 0.75 : 0.5 + 0.5 * cos(elapsed * 2 * .pi / 1.2))
        }
    }
    private func card(intensity:Double) -> some View {
        let tint = cues.first?.color ?? Color.clear
        return VStack(spacing:0) {
            ForEach(cues,id:\.source) { cue in
                if cue != cues.first {
                    Divider().background(.white.opacity(0.16)).padding(.horizontal,14)
                }
                Button { open(cue) } label: {
                    HStack(spacing:11) {
                        if let icon = icons[cue.source] {
                            Image(nsImage:icon).resizable().interpolation(.high).frame(width:39,height:39)
                        }
                        VStack(alignment:.leading,spacing:3) {
                            Text(cue.source.app).font(.system(size:14,weight:.semibold)).foregroundStyle(.white)
                            HStack(spacing:5) {
                                Image(systemName:cue.symbol)
                                Text(cue.title)
                            }.font(.system(size:13,weight:.semibold)).foregroundStyle(cue.color)
                        }
                        Spacer(minLength:0)
                        if cue.kind != .test {
                            Image(systemName:"arrow.up.right").font(.system(size:14,weight:.medium)).foregroundStyle(.white.opacity(0.8))
                        }
                    }
                    .lineLimit(1).padding(.leading,12).padding(.trailing,17)
                    .frame(width:242,height:cues.count == 1 ? 66 : 58)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .background(Color(red:0.07,green:0.10,blue:0.15))
        .overlay(alignment:.leading) {
            LinearGradient(colors:[tint.opacity(0.06 + 0.28 * intensity),.clear],startPoint:.leading,endPoint:.trailing)
                .frame(width:60).allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius:17))
        .overlay(RoundedRectangle(cornerRadius:17).strokeBorder(tint.opacity(0.38 + 0.62 * intensity),lineWidth:2).allowsHitTesting(false))
        .shadow(color:tint.opacity(0.1 + 0.42 * intensity),radius:8)
        .padding(17)
    }
}

private final class FlashHost: NSHostingView<FlashCard> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// A single stereo chime with a soft attack and a user-selected release.
private enum Chime {
    static func wave(seconds:Int, urgent:Bool) -> Data {
        let rate = 22050
        let count = rate * min(8,max(1,seconds))
        let bytesPerFrame = 2 * MemoryLayout<Int16>.size
        let byteCount = count * bytesPerFrame
        var data = Data(capacity:44 + byteCount)
        func write<T:FixedWidthInteger>(_ value:T) {
            var le = value.littleEndian
            withUnsafeBytes(of:&le) { data.append(contentsOf:$0) }
        }
        data.append(contentsOf:"RIFF".utf8)
        write(UInt32(36 + byteCount))
        data.append(contentsOf:"WAVEfmt ".utf8)
        write(UInt32(16)); write(UInt16(1)); write(UInt16(2))
        write(UInt32(rate)); write(UInt32(rate*bytesPerFrame)); write(UInt16(bytesPerFrame)); write(UInt16(16))
        data.append(contentsOf:"data".utf8)
        write(UInt32(byteCount))
        let root = urgent ? 329.628 : 246.942
        let duration = Double(count) / Double(rate)
        var samples = [Double](repeating:0,count:count)
        func mode(_ ratio:Double, _ gain:Double, attack:Double, decay:Double) {
            let step = 2 * Double.pi * root * ratio / Double(rate)
            let fall = exp(-1 / (Double(rate) * decay))
            let rise = exp(-1 / (Double(rate) * attack))
            var level = gain, onset = 1.0
            for i in samples.indices {
                samples[i] += level * (1 - onset) * sin(step * Double(i))
                level *= fall
                onset *= rise
            }
        }

        // A soft strike. Bright partials fade first, independent of tail length.
        mode(2, 0.54, attack:0.005, decay:0.225)
        mode(4.035, 0.20, attack:0.002, decay:0.103)
        mode(8.17, 0.055, attack:0.0015, decay:0.05)
        mode(11.63, 0.032, attack:0.0008, decay:0.018)
        mode(1, 0.39, attack:0.01, decay:0.18)
        if urgent { mode(3, 0.39, attack:0.012, decay:0.31) }
        let strike = samples

        // A soft open ninth blooms behind the strike.
        mode(0.75, 0.105, attack:0.07, decay:duration*0.23)
        mode(1.002, 0.15, attack:0.05, decay:duration*0.24)
        mode(1.497, 0.12, attack:0.062, decay:duration*0.28)
        mode(2.246, 0.132, attack:0.126, decay:duration*0.21)
        mode(2.99, 0.17, attack:0.084, decay:duration*0.17)
        mode(3.755, 0.104, attack:0.097, decay:duration*0.135)

        // Short all-pass diffusers give the resonance space around a centered attack.
        var stereo = [Double](repeating:0,count:byteCount)
        for channel in 0...1 {
            var room = samples
            let delays = channel == 0 ? [113,191,331,509,739,991] : [127,173,307,557,701,1021]
            for delay in delays {
                var line = [Double](repeating:0,count:delay)
                for i in room.indices {
                    let j = i % delay
                    let y = line[j] - 0.6 * room[i]
                    line[j] = room[i] + 0.6 * y
                    room[i] = y
                }
            }
            for i in samples.indices {
                let release = min(1,Double(count-1-i) / (0.22 * Double(count)))
                stereo[2*i+channel] = (0.64*strike[i] + 0.36*samples[i] + 0.52*room[i]) * release
            }
        }
        let peak = stereo.reduce(0.001) { max($0, abs($1)) }
        let scale = (urgent ? 23000.0 : 21000.0) / peak
        for sample in stereo { write(Int16(sample * scale)) }
        return data
    }
}

// Spoken by an installed macOS voice. No conversation text is passed to speech.
private enum WorkerLine: String, CaseIterable {
    case start, done, request, failed

    var category:String {
        switch self {
        case .start: return "task.acknowledge"
        case .done: return "task.complete"
        case .request: return "input.required"
        case .failed: return "task.error"
        }
    }

    var text:String {
        switch self {
        case .start: return "Getting started."
        case .done: return "Your result is ready."
        case .request: return "Your input, please."
        case .failed: return "That task didn't finish."
        }
    }

    // These brief cues use a standard macOS voice, independent of imported files.
    var peonText:String {
        switch self {
        case .start: return "Work, work."
        case .done: return "Work complete!"
        case .request: return "Something need doing?"
        case .failed: return "Can't do that!"
        }
    }

    func phrase(_ theme:VoicePreset?) -> String {
        switch theme {
        case nil: return text
        case .peon: return peonText
        case .peasant:
            switch self {
            case .start: return "Tools ready!"
            case .done: return "All built and ready!"
            case .request: return "Your orders, please?"
            case .failed: return "We hit a snag."
            }
        case .brewmaster:
            switch self {
            case .start: return "Brewing now."
            case .done: return "Your brew is ready."
            case .request: return "A little guidance?"
            case .failed: return "This batch needs another try."
            }
        }
    }

    func utterance(_ theme:VoicePreset? = nil) -> AVSpeechUtterance {
        let line = AVSpeechUtterance(string:phrase(theme))
        let profile:(String,Float,Float)
        switch theme {
        case .peasant: profile = ("com.apple.voice.compact.en-GB.Daniel",0.51,1.07)
        case .brewmaster: profile = ("com.apple.eloquence.en-US.Reed",0.43,0.73)
        default: profile = ("com.apple.eloquence.en-US.Grandpa",self == .failed ? 0.49 : 0.47,0.80)
        }
        line.voice = AVSpeechSynthesisVoice(identifier:profile.0) ?? AVSpeechSynthesisVoice(language:"en-US")
        line.rate = profile.1
        line.pitchMultiplier = profile.2 + (self == .request ? 0.1 : 0)
        return line
    }

    static var directory:URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("DoneBar/Voice",isDirectory:true)
    }

    func file(in directory:URL = Self.directory) -> URL {
        directory.appendingPathComponent(rawValue + ".audio")
    }

    func install(_ source:URL, in directory:URL = Self.directory) throws {
        let metadata = try source.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
        guard metadata.isRegularFile == true, let size = metadata.fileSize, size <= 5_242_880 else {
            throw CocoaError(.fileReadTooLarge)
        }
        let bytes = try Data(contentsOf:source)
        guard let sample = NSSound(data:bytes), sample.duration > 0, sample.duration <= 8 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        try bytes.write(to:file(in:directory),options:.atomic)
    }
}

private final class AlertPresenter {
    private lazy var speech = AVSpeechSynthesizer()
    private var speaking = false
    private var lastStart = Date.distantPast
    private var lastClip = [String:String]()
    @discardableResult
    func speak(_ line:WorkerLine, box:Inbox, preview:Bool = false, source:Source? = nil) -> Bool {
        let choice = source.map { box.soundChoice(for:$0) } ?? box.soundChoice
        if case .ring(let seconds) = choice {
            guard line == .request || line == .done else { return false }
            silence()
            let urgent = line == .request
            sound = seconds == 0 ? NSSound(named:NSSound.Name(urgent ? "Hero" : "Glass")) :
                NSSound(data:Chime.wave(seconds:seconds,urgent:urgent))
            if sound?.play() != true { NSSound.beep() }
            return true
        }
        if !preview {
            if line == .start {
                guard Date().timeIntervalSince(lastStart) > 4, sound?.isPlaying != true,
                      !speech.isSpeaking else { return false }
                lastStart = Date()
            }
            if line == .failed && Date().timeIntervalSince(lastUrgent) < 2 { return false }
        }
        if case .pack = choice {
            guard let pack = box.soundPack(for:choice), preview || !box.mutedEvents.contains(line.category),
                  let data = pack.pick(line.category,last:&lastClip), let clip = NSSound(data:data) else { return false }
            silence()
            sound = clip
            clip.volume = Float(box.packVolume) / 100
            return clip.play()
        }
        silence()
        speaking = true
        if case .synth(let theme) = choice {
            speech.speak(line.utterance(theme))
        } else if let bytes = try? Data(contentsOf:line.file()), let clip = NSSound(data:bytes), clip.play() {
            sound = clip
        } else {
            speech.speak(line.utterance())
        }
        return true
    }

    private var panels = [NSPanel]()
    private var card:FlashCard?
    private var showingAll = true
    private var presentationID:UUID?
    private var dismissal: Timer?
    private static let burst:TimeInterval = 1.5
    private var lastBanner = Date.distantPast
    private var sound: NSSound?
    private var playing: AlertCue?
    private var lastTone = Date.distantPast
    private var lastUrgent = Date.distantPast

    func dismiss() {
        dismissal?.invalidate()
        dismissal = nil
        presentationID = nil
        card = nil
        for panel in panels { panel.orderOut(nil) }
        panels.removeAll()
    }

    func silence() {
        sound?.stop()
        if speaking { speech.stopSpeaking(at:.immediate); speaking = false }
        playing = nil
    }

    func sync(_ box:Inbox) {
        if !box.sound { silence() }
        if let playing, !box.sound || !box.stillActive(playing) { silence() }
        guard let shown = card?.cues else { return }
        retain(box.flash ? shown.filter(box.stillActive) : [],box:box)
        if showingAll != box.allDisplays { refreshDisplays(box) }
    }

    // AppKit lists the primary display first. NSScreen.main follows the
    // key window and can therefore point at a different display.
    static func targets(_ screens:[NSRect], all:Bool) -> [NSRect] {
        var frames = [NSRect]()
        for area in screens where !area.isEmpty && !frames.contains(area) {
            frames.append(area)
            if !all { break }
        }
        return frames
    }

    func refreshDisplays(_ box:Inbox) {
        guard let card else { return }
        let frames = Self.targets(NSScreen.screens.map(\.visibleFrame),all:box.allDisplays)
        showingAll = box.allDisplays
        // A settings change or hot-plug only changes the windows. The same
        // event keeps its deadline and its single audio playback.
        for panel in panels { panel.orderOut(nil) }
        panels.removeAll()
        for area in frames {
            let host = FlashHost(rootView:card)
            let size = host.fittingSize
            let rect = NSRect(x:area.maxX-size.width,y:area.maxY-size.height,width:size.width,height:size.height)
            let window = NSPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hasShadow = false
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            window.level = .statusBar
            window.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle,.transient]
            window.contentView = host
            window.setFrame(rect,display:false)
            panels.append(window)
            window.orderFrontRegardless()
        }
    }

    func opened(_ source:Source, box:Inbox) {
        if let shown = card?.cues { retain(shown.filter { $0.source != source },box:box) }
        if playing?.source == source { silence() }
    }

    private func retain(_ remaining:[AlertCue], box:Inbox) {
        guard remaining != card?.cues else { return }
        guard !remaining.isEmpty else { dismiss(); return }
        card?.cues = remaining
        refreshDisplays(box)
    }

    func present(_ batch:[AlertCue], box:Inbox, onFailure:@escaping () -> Void) {
        guard let cue = batch.first else { return }
        let now = Date()
        let urgent = cue.kind == .request
        let test = cue.kind == .test
        let existing = card?.cues.filter { $0.kind != .test && box.stillActive($0) } ?? []
        if test && !existing.isEmpty { return }
        let keepRequest = existing.contains { $0.kind == .request }
        // Play one sound per burst, allowing a request to interrupt a routine cue.
        if box.sound && (test || ((!keepRequest || urgent) && now.timeIntervalSince(urgent ? lastUrgent : lastTone) >= Self.burst)) {
            let example = test && box.worker ?
                WorkerLine.allCases.first { box.activePack?.supports($0.category) ?? true } : nil
            let played = speak(example ?? (urgent ? .request : .done),box:box,
                               preview:test,source:test ? nil : cue.source)
            if played {
                playing = cue
                if !test { lastTone = now }
                if urgent { lastUrgent = now }
            }
        }
        guard box.flash else { return }
        let merge = keepRequest || now.timeIntervalSince(lastBanner) < Self.burst
        let rows = AlertCue.grouped(batch,keeping:merge ? existing : [])
        guard rows != card?.cues || test else { return }
        dismiss()
        lastBanner = now
        let id = UUID()
        presentationID = id
        card = FlashCard(cues:rows,icons:box.icons,reducedMotion:NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) { [weak self, weak box] selected in
            guard let self, let box, self.presentationID == id, let shown = self.card?.cues,
                  shown.contains(selected) else { return }
            self.retain(shown.filter { $0 != selected },box:box)
            if self.playing == selected { self.silence() }
            if selected.kind != .test { box.open(selected.source,cue:selected,onFailure:onFailure) }
        }
        refreshDisplays(box)
        let timer = Timer(timeInterval:TimeInterval(box.hoverSeconds),repeats:false) { [weak self] _ in self?.dismiss() }
        RunLoop.main.add(timer,forMode:.common)
        dismissal = timer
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
    // A follow-up can arrive before the previous unread bit is cleared.
    private var startedWhileUnread = Set<DesktopThread>()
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
    @Published var worker:Bool
    @Published private var syntheticTheme:VoicePreset?
    @Published private var appSounds:[String:String]
    private let audioPreferences:UserDefaults
    @Published var sound:Bool
    init(audioPreferences prefs:UserDefaults = defaults) {
        // Pre-theme versions stored a chime length without a workerVoice key.
        let hasRing = prefs.object(forKey:"ringSeconds") != nil
        let savedVoice = prefs.object(forKey:"workerVoice") as? Bool
        let hasPack = prefs.bool(forKey:"usePack")
        worker = savedVoice ?? (hasPack || !hasRing)
        audioPreferences = prefs
        runningCounts = prefs.string(forKey:"runningCounts").flatMap(RunningCounts.init(rawValue:)) ?? .off
        appSounds = prefs.dictionary(forKey:"appSounds") as? [String:String] ?? [:]
        let synth = prefs.object(forKey:"syntheticPeon") as? Bool
            ?? (savedVoice == nil && !hasRing && !hasPack)
        syntheticTheme = synth ? (prefs.string(forKey:"syntheticTheme").flatMap(VoicePreset.init) ?? .peon) : nil
        sound = prefs.object(forKey:"sound") as? Bool ?? (savedVoice == nil && !hasRing && !hasPack)
        allDisplays = prefs.object(forKey:"allDisplays") as? Bool ?? true
        ringSeconds = Self.preference("ringSeconds",Self.ringOptions,0,store:prefs)
    }
    fileprivate var voice:(WorkerLine,Bool,Source?) -> Void = { _,_,_ in }
    var stopSound:() -> Void = {}
    var themeNames = [String:[String:String]]()
    @Published var pack:SoundPack?
    @Published var library:SoundLibrary? {
        didSet { overridePacks.removeAll() }
    }
    private var overridePacks = [String:SoundPack]()
    @Published var packVolume = Inbox.preference("packVolume",[25,50,75,100],100)
    @Published var mutedEvents = Set(defaults.stringArray(forKey:"mutedEvents") ?? [])
    var activePack:SoundPack? { worker ? pack : nil }
    enum SoundChoice:Hashable {
        case synth(VoicePreset), recording, pack(String), ring(Int)
        var key:String {
            switch self {
            case .synth(let theme): return "synth:" + theme.rawValue
            case .recording: return "recording"
            case .pack(let id): return "pack:" + id
            case .ring(let seconds): return "ring:" + String(seconds)
            }
        }
        var isVoice:Bool {
            if case .ring = self { return false }
            return true
        }
    }
    var soundChoice:SoundChoice {
        if let pack = activePack { return .pack(pack.identifier) }
        return worker ? (syntheticTheme.map(SoundChoice.synth) ?? .recording) : .ring(ringSeconds)
    }
    var choices:[SoundChoice] {
        VoicePreset.allCases.map(SoundChoice.synth) + [.recording] +
            (library?.entries ?? []).map { .pack($0.id) } + Self.ringOptions.map(SoundChoice.ring)
    }
    func soundPack(for choice:SoundChoice) -> SoundPack? {
        guard case .pack(let id) = choice else { return nil }
        if let current = activePack, current.identifier == id { return current }
        if overridePacks[id] == nil { overridePacks[id] = library?.load(id) }
        return overridePacks[id]
    }
    func overrideChoice(for source:Source) -> SoundChoice? {
        guard let key = appSounds[source.display.rawValue],
              let choice = choices.first(where:{ $0.key == key }) else { return nil }
        if case .pack = choice, soundPack(for:choice) == nil { return nil }
        return choice
    }
    func soundChoice(for source:Source) -> SoundChoice {
        overrideChoice(for:source) ?? soundChoice
    }
    func setOverride(_ choice:SoundChoice?, for source:Source) {
        if let choice, !choices.contains(choice) { return }
        if let choice, case .pack = choice, soundPack(for:choice) == nil { error = tr("pack.error"); return }
        stopSound()
        appSounds[source.display.rawValue] = choice?.key
        overridePacks = overridePacks.filter { appSounds.values.contains(SoundChoice.pack($0.key).key) }
        audioPreferences.set(appSounds,forKey:"appSounds")
    }
    func removePack(_ id:String) throws {
        try library?.remove(id)
        for source in Source.apps where appSounds[source.rawValue] == SoundChoice.pack(id).key {
            setOverride(nil,for:source)
        }
        if soundChoice == .pack(id) { selectSound(.recording) }
    }
    func restoreThemes(_ catalog:SoundLibrary, selected:String?, enabled:Bool) {
        library = catalog
        if enabled, let id = selected ?? catalog.legacyID { pack = catalog.load(id) }
    }
    func selectSound(_ choice:SoundChoice) {
        var next:SoundPack?
        switch choice {
        case .pack(let id):
            guard let value = library?.load(id) else { error = tr("pack.error"); return }
            next = value
        case .ring(let seconds):
            guard Inbox.ringOptions.contains(seconds) else { return }
            ringSeconds = seconds
        case .synth, .recording: break
        }
        stopSound()
        error = ""
        pack = next
        if case .synth(let theme) = choice { syntheticTheme = theme } else { syntheticTheme = nil }
        worker = choice.isVoice
        #if !PREVIEW
        defaults.set(ringSeconds,forKey:"ringSeconds")
        defaults.set(worker,forKey:"workerVoice")
        defaults.set(syntheticTheme != nil,forKey:"syntheticPeon")
        defaults.set(syntheticTheme?.rawValue,forKey:"syntheticTheme")
        defaults.set(next != nil,forKey:"usePack")
        defaults.set(next?.identifier,forKey:"selectedPackID")
        #endif
    }
    @Published var allDisplays:Bool
    @Published var flash = defaults.object(forKey:"flash") as? Bool ?? true
    static let ringOptions = [0,2,3,5,8]
    static let hoverOptions = [5,10,15,30,60,120]
    private static func preference(_ key:String, _ choices:[Int], _ fallback:Int, store:UserDefaults = defaults) -> Int {
        guard let value = store.object(forKey:key) as? Int, choices.contains(value) else { return fallback }
        return value
    }
    @Published var ringSeconds:Int
    @Published var hoverSeconds = Inbox.preference("hoverSeconds",Inbox.hoverOptions,5)
    var completionLifetime:TimeInterval { flash ? max(Self.lifetime,TimeInterval(hoverSeconds)) : Self.lifetime }
    var notify: ([AlertCue]) -> Void = { _ in }
    private var receivedInitialState = false
    private var restoring = Set<Source>()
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
    enum SettingsTab:String,CaseIterable { case apps, display, sounds }
    @Published var tab = SettingsTab.apps
    @Published private(set) var runningCounts:RunningCounts
    func selectRunningCounts(_ mode:RunningCounts) {
        runningCounts = mode
        audioPreferences.set(mode.rawValue,forKey:"runningCounts")
        update()
    }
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
                let active = Source.apps.filter { !disabled.contains($0) }.map { ($0,$0 == example ? 2 : 1) }
                return StatusLine([:],active:Dictionary(uniqueKeysWithValues:active),countMode:runningCounts)
            }
            if demoPhase == 1 && example == .codex { return StatusLine([:],waiting:[.codex:1]) }
            return StatusLine([example:1],pins:demoPhase == 2 ? [:] : [example:1])
        }
        return StatusLine(unread,active:showProgress ? visibleRunning : [:],waiting:visibleWaiting,pins:pinCounts,countMode:runningCounts)
    }
    private(set) var requests = Set<DesktopThread>()
    private var seenAt = [DesktopThread:Date]()
    private var requestedAt = [DesktopThread:Date]()
    private func latest(_ candidates:Set<DesktopThread>, _ source:Source, requests:Bool = false) -> DesktopThread? {
        let times = requests ? requestedAt : seenAt
        return candidates.filter { $0.source == source }.max {
            let a = times[$0,default:.distantPast], b = times[$1,default:.distantPast]
            return a == b ? $0.identity < $1.identity : a < b
        }
    }
    func sessionTarget(_ source:Source) -> DesktopThread? {
        guard !demo, !disabled.contains(source) else { return nil }
        if visibleWaiting[source] != nil { return latest(requests,source,requests:true) }
        return latest(pinned.union(timed.keys),source)
    }
    func stillActive(_ cue:AlertCue) -> Bool {
        guard !disabled.contains(cue.source) else { return false }
        switch cue.kind {
        case .test: return true
        case .request:
            return cue.thread.map { requests.contains($0) } ?? (visibleWaiting[cue.source] != nil)
        case .reply, .done:
            return cue.thread.map { pinned.contains($0) || timed[$0] != nil } ?? (unread[cue.source] != nil)
        }
    }
    private var alertTimes = [Source:Date]()
    func clickTarget(iconX:CGFloat? = nil, panelRequested:Bool = false) -> Source? {
        guard !panelRequested, !demo else { return nil }
        let line = statusLine
        if let iconX, let source = line.iconTarget(at:iconX) { return source }
        // Clicks on a label, spinner or padding go to the most recent request,
        // then the most recent unread or completion. Activity alone opens the panel.
        return line.entries.filter { $0.actionable }.max { a,b in
            if (a.waiting > 0) != (b.waiting > 0) { return b.waiting > 0 }
            return alertTimes[a.source,default:.distantPast] < alertTimes[b.source,default:.distantPast]
        }?.source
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
        // A startup or re-enabled snapshot can contain old unread conversations.
        let quiet = restoring
        restoring.removeAll()
        let first = !receivedInitialState
        receivedInitialState = true
        let feed = feed.map(\.display)
        let counts = Source.grouped(counts)
        let failures = Set(failures.map(\.display))
        let active = Source.grouped(active)
        let waiting = Source.grouped(waiting)
        if self.counts != counts { self.counts = counts }
        if self.failures != failures { self.failures = failures }
        let began = Source.apps.first { source in
            active[source,default:0] > 0 && running[source] == nil && self.waiting[source] == nil &&
                !quiet.contains(source) && !disabled.contains(source) && soundChoice(for:source).isVoice
        }
        let changed = running != active || self.waiting != waiting
        let previousRequests = requests
        requests = codex.requests.filter { !disabled.contains($0.source) && waiting[$0.source] != nil }
        let newIDs = requests.subtracting(previousRequests)
        requestedAt = requestedAt.filter { requests.contains($0.key) }
        for thread in newIDs { requestedAt[thread] = first ? (codex.activityTimes[thread] ?? now) : now }
        let newRequests = waiting.filter { item in
            !disabled.contains(item.key) && (item.value > self.waiting[item.key,default:0] || newIDs.contains { $0.source == item.key })
        }
        for source in newRequests.keys { alertTimes[source] = now }
        if running != active { running = active }
        if self.waiting != waiting { self.waiting = waiting }
        let news = feed.filter { !disabled.contains($0) }
        let previousPins = pinned
        let previousTimers = timed
        let current: Set<DesktopThread> = codex.unread.filter { !disabled.contains($0.source) }
        let deadline = now.addingTimeInterval(completionLifetime)
        recentlyRead = recentlyRead.filter { $0.value > now }
        startedWhileUnread.formUnion(codex.started.intersection(pinned))
        for thread in pinned.subtracting(current) where !startedWhileUnread.contains(thread) {
            recentlyRead[thread] = now.addingTimeInterval(Self.lifetime)
        }
        let newReplies = codex.completed.intersection(startedWhileUnread)
        startedWhileUnread.formIntersection(current)
        startedWhileUnread.subtract(newReplies)
        // Only suppress late duplicate events from the previous turn.
        for thread in codex.started {
            recentlyRead[thread] = nil
            timed[thread] = nil
        }
        if current != pinned { pinned = current }
        for thread in current { timed[thread] = nil }
        for thread in codex.completed where !disabled.contains(thread.source) && !codex.unread.contains(thread) && recentlyRead[thread] == nil {
            timed[thread] = deadline
        }
        // A long banner may overlap the next turn. Code and Cowork send
        // deduplicated completion events without a separate start marker.
        let continuing = previousTimers.keys.filter {
            !codex.started.contains($0) && !($0.source == .code && codex.completed.contains($0))
        }
        let previous = previousPins.subtracting(newReplies)
        let arrivals = current.union(timed.keys).subtracting(previous).subtracting(continuing)
        seenAt = seenAt.filter { current.contains($0.key) || timed[$0.key] != nil }
        for thread in arrivals {
            seenAt[thread] = first ? (codex.activityTimes[thread] ?? now) : now
        }
        let newCompletion = !arrivals.isEmpty
        let noticesChanged = previousPins != pinned || previousTimers != timed
        for arrival in arrivals { alertTimes[arrival.source] = now }
        for source in news { alertTimes[source] = now }
        if !newRequests.isEmpty || !news.isEmpty || newCompletion {
            demo = false
            for thread in codex.completed where !disabled.contains(thread.source) { dates[thread.source] = now }
            for source in news {
                expirations[source,default:[]].append(deadline)
                dates[source] = now
            }
        }
        if noticesChanged || !news.isEmpty { expire(at:now) }
        if changed || previousRequests != requests || noticesChanged || !news.isEmpty { update() }
        guard sound || flash else { return }
        let fresh = arrivals.filter { !quiet.contains($0.source) && (!first || codex.completed.contains($0)) }
        var batch = [AlertCue]()
        for source in Source.apps where !quiet.contains(source) {
            if !first && newRequests[source] != nil {
                batch.append(AlertCue(source:source,kind:.request,thread:latest(newIDs,source,requests:true)))
            } else if let reply = latest(fresh.intersection(current),source) {
                batch.append(AlertCue(source:source,kind:.reply,thread:reply))
            } else if news.contains(source) || fresh.contains(where:{ $0.source == source }) {
                batch.append(AlertCue(source:source,kind:.done,thread:latest(fresh,source)))
            }
        }
        if !batch.isEmpty {
            notify(AlertCue.grouped(batch))
        } else if sound && !first && !demo && visibleWaiting.isEmpty {
            // Audio only. Never turn a failed task or a start into an unread badge.
            let failed = Set(codex.failedTasks.map(\.display))
            if let source = Source.apps.first(where:{
                failed.contains($0) && !disabled.contains($0) && !quiet.contains($0) && soundChoice(for:$0).isVoice
            }) {
                voice(.failed,false,source)
            } else if let began { voice(.start,false,began) }
        }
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
            restoring.insert(s)
        } else {
            disabled.insert(s)
            pinned = pinned.filter { $0.source != s }
            startedWhileUnread = startedWhileUnread.filter { $0.source != s }
            clear(s)
        }
        demo = false
        running[s] = nil
        waiting[s] = nil
        requests = requests.filter { $0.source != s }
        counts[s] = nil
        matches[s] = nil
        pauseSources(disabled)
        matchApps(manual:false)
        defaults.set(disabled.map(\.rawValue), forKey: "disabled")
        update()
    }
    func open(_ s: Source, cue:AlertCue? = nil, onFailure: @escaping () -> Void = {}) {
        guard let app = s.appURL else {
            error = tr("missing.app",s.app)
            onFailure()
            return
        }
        // A banner is bound to the original event, even if another thread arrives.
        let target = cue == nil ? sessionTarget(s) : cue?.thread
        let link = target?.source == s ? target?.deepLink : nil
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        func finish(_ problem:Error?) {
            DispatchQueue.main.async {
                if problem == nil {
                    if let target {
                        self.timed[target] = nil
                        self.expire()
                    } else if self.visibleWaiting[s] == nil {
                        self.expirations[s] = nil
                        self.expire()
                    }
                    self.close()
                } else {
                    self.error = tr("failed.open",s.app)
                    onFailure()
                }
            }
        }
        func activateApp() {
            NSWorkspace.shared.openApplication(at:app,configuration:config) { _,error in finish(error) }
        }
        guard let link else { activateApp(); return }
        // Explicitly target the installed app instead of the system's URL handler.
        NSWorkspace.shared.open([link],withApplicationAt:app,configuration:config) { running,error in
            if running == nil || error != nil { activateApp() }
            else { finish(nil) }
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
        guard !demo, let example = Source.apps.first(where:{ !disabled.contains($0) }) else { return }
        if sound || flash { notify([AlertCue(source:example,kind:.test)]) }
        guard waitingTotal == 0 && total == 0 else { return }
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
    private func importRecording(_ line:WorkerLine) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.message = tr("worker.pick",tr("worker."+line.rawValue))
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            do {
                try line.install(url)
                box.error = ""
                box.selectSound(.recording)
                if box.sound { box.voice(line,true,nil) }
            } catch { box.error = tr("worker.invalid") }
        }
    }
    private func packDetails(_ pack:SoundPack) -> String {
        let labels = WorkerLine.allCases.filter { pack.supports($0.category) }.map { tr("worker."+$0.rawValue) }
        let license = pack.license ?? tr("pack.unknown")
        let cc = license == "CC-BY-NC-4.0" ? "\nhttps://creativecommons.org/licenses/by-nc/4.0/" : ""
        let mode = pack.preset.map { tr("preset.summary",tr($0.titleKey)) } ?? ""
        return [pack.identifier + " · " + pack.version, mode,
                tr("pack.author",pack.author ?? tr("pack.unknown")),
                tr("pack.license",license) + cc,
                tr("pack.events",pack.count,labels.joined(separator:" · ")),
                tr("pack.rights")].filter { !$0.isEmpty }.joined(separator:"\n\n")
    }

    private func showPack(_ pack:SoundPack, importing:Bool) {
        let alert = NSAlert()
        alert.messageText = pack.name
        alert.informativeText = packDetails(pack)
        if importing {
            alert.informativeText += "\n\n" + tr("pack.replace")
            alert.addButton(withTitle:tr("pack.confirm"))
            alert.addButton(withTitle:tr("pack.cancel"))
        }
        guard alert.runModal() == .alertFirstButtonReturn, importing else { return }
        do {
            guard var library = box.library else { return }
            try library.install(pack)
            box.library = library
            box.selectSound(.pack(pack.identifier))
        } catch { packError(error) }
    }

    private func packError(_ error:Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = tr("pack.error")
        switch error {
        case SoundPack.Issue.preset: alert.informativeText = tr("preset.mismatch")
        case SoundPack.Issue.digest: alert.informativeText = tr("pack.digest")
        case SoundPack.Issue.audio, SoundPack.Issue.size: alert.informativeText = tr("pack.audio")
        case SoundPack.Issue.empty: alert.informativeText = tr("pack.empty")
        default: alert.informativeText = tr("pack.invalid")
        }
        alert.runModal()
    }

    private func importPack(_ preset:VoicePreset? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.folder,.json]
        panel.resolvesAliases = false
        panel.message = preset.map { tr("preset.pick",tr($0.titleKey),$0.rawValue) } ?? tr("pack.pick")
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            DispatchQueue.global(qos:.userInitiated).async {
                let pack = Result { try SoundPack(selection:url,preset:preset) }
                DispatchQueue.main.async {
                    switch pack {
                    case .success(let value): showPack(value,importing:true)
                    case .failure(let error): packError(error)
                    }
                }
            }
        }
    }

    private func packMenu(_ pack:SoundPack) -> some View {
        Menu(tr("pack.options")) {
            Button(tr("pack.about")) { showPack(pack,importing:false) }
            Picker(tr("pack.volume"),selection:Binding(get:{ box.packVolume },set:{ value in
                box.packVolume = value
                defaults.set(value,forKey:"packVolume")
            })) {
                ForEach([25,50,75,100],id:\.self) { value in Text("\(value)%").tag(value) }
            }
            Divider()
            ForEach(WorkerLine.allCases,id:\.self) { line in
                if pack.supports(line.category) {
                    Menu(tr("worker."+line.rawValue)) {
                        Toggle(tr("pack.enabled"),isOn:Binding(get:{ !box.mutedEvents.contains(line.category) },set:{ enabled in
                            if enabled { box.mutedEvents.remove(line.category) }
                            else { box.mutedEvents.insert(line.category) }
                            defaults.set(Array(box.mutedEvents),forKey:"mutedEvents")
                        }))
                        Button(tr("worker.preview")) { box.voice(line,true,nil) }
                    }
                }
            }
            Divider()
            Button(tr("pack.remove")) {
                do {
                    try box.removePack(pack.identifier)
                } catch { packError(error) }
            }
        }
    }
    // A local library can supply translated menu titles without changing
    // the original author, identifier, or license in the pack manifest.
    private func themeName(_ choice:Inbox.SoundChoice) -> String {
        let key:String, fallback:String
        switch choice {
        case .ring(let seconds): return seconds == 0 ? tr("tone.system") : tr("seconds",seconds)
        case .synth(let theme): return tr(theme.rawValue + ".synth")
        case .recording:
            key = "recording"
            fallback = tr("worker")
        case .pack(let id):
            key = "pack."+id
            let item = box.library?.entry(id)
            fallback = item?.preset.map { tr($0.titleKey) } ?? item?.name ?? tr("pack.short")
        }
        return box.themeNames[key]?[box.language.resolved().rawValue] ?? fallback
    }
    private func appSoundRow(_ source:Source) -> some View {
        let name = box.overrideChoice(for:source).map(themeName) ?? tr("sound.follow")
        return HStack(spacing:7) {
            if let icon = box.icons[source] {
                Image(nsImage:icon).resizable().frame(width:20,height:20)
            }
            Text(source.app).font(.system(size:12,weight:.medium)).fixedSize()
            Spacer(minLength:0)
            Menu {
                Picker(source.app,selection:Binding(get:{box.overrideChoice(for:source)},set:{box.setOverride($0,for:source)})) {
                    Text(tr("sound.follow")).tag(nil as Inbox.SoundChoice?)
                    ForEach(box.choices,id:\.self) { choice in
                        Text(verbatim:themeName(choice)).tag(Optional(choice))
                    }
                }.pickerStyle(.inline)
            } label: {
                Text(verbatim:name).font(.system(size:12)).lineLimit(1)
                    .frame(maxWidth:.infinity,alignment:.trailing)
            }.menuStyle(.borderlessButton).help(name).accessibilityLabel(source.app + " · " + name)
            Button {
                let pack = box.soundPack(for:box.soundChoice(for:source))
                let line = [WorkerLine.done,.request,.start,.failed].first { pack?.supports($0.category) ?? true }
                box.voice(line ?? .done,true,source)
            } label: {
                Image(systemName:"play.circle").font(.system(size:16)).frame(width:24,height:26)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(teal).help(tr("worker.preview"))
                .accessibilityLabel(tr("worker.preview") + " " + source.app)
        }.frame(height:30).disabled(!box.sound)
    }
    private var soundRow:some View {
        let title = themeName(box.soundChoice)
        return Toggle(tr("sound"),isOn:Binding(get:{box.sound},set:{box.sound=$0; defaults.set($0,forKey:"sound"); box.update()}))
            .overlay(alignment:.trailing) {
                Menu {
                    Picker(tr("sound"),selection:Binding(get:{box.soundChoice},set:box.selectSound)) {
                        ForEach(box.choices,id:\.self) { choice in
                            Text(verbatim:themeName(choice)).tag(choice)
                        }
                    }.pickerStyle(.inline)
                    Divider()
                    Menu(tr("preset.menu")) {
                        ForEach(VoicePreset.allCases,id:\.self) { preset in
                            Button(tr(preset.titleKey) + "…") { importPack(preset) }
                        }
                    }
                    Button(tr("pack.import")) { importPack() }
                    if let pack = box.activePack {
                        packMenu(pack)
                    } else if case .synth = box.soundChoice {
                        Menu(tr("peon.preview")) {
                            ForEach(WorkerLine.allCases,id:\.self) { line in
                                Button(tr("worker."+line.rawValue)) { box.voice(line,true,nil) }
                            }
                        }
                    } else if box.worker {
                        Divider()
                        let notice = WorkerLine.directory.appendingPathComponent("ATTRIBUTION.txt")
                        if FileManager.default.fileExists(atPath:notice.path) {
                            Button(tr("pack.about")) {
                                NSWorkspace.shared.activateFileViewerSelecting([notice])
                            }
                        }
                        ForEach(WorkerLine.allCases,id:\.self) { line in
                            Menu(tr("worker."+line.rawValue)) {
                                Button(tr("worker.preview")) { box.voice(line,true,nil) }
                                Button(tr("worker.import")) { importRecording(line) }
                                if FileManager.default.fileExists(atPath:line.file().path) {
                                    Button(tr("worker.restore")) {
                                        do {
                                            try FileManager.default.removeItem(at:line.file())
                                            box.error = ""
                                            box.voice(line,true,nil)
                                        } catch { box.error = tr("worker.resetError") }
                                    }
                                }
                            }
                        }
                    }
                } label: { Text(verbatim:title).font(.system(size:12)).monospacedDigit().lineLimit(1).frame(maxWidth:115,alignment:.trailing) }
                .menuStyle(.borderlessButton).fixedSize().padding(.trailing,47)
                .disabled(!box.sound).accessibilityLabel(tr("sound"))
            }
    }
    private var flashRow:some View {
        Toggle(tr("flash"),isOn:Binding(get:{box.flash},set:{
            box.flash = $0
            defaults.set($0,forKey:"flash")
            box.update()
        })).overlay(alignment:.trailing) {
            HStack(spacing:9) {
                Menu {
                    Picker(tr("flash.displays"),selection:Binding(get:{box.allDisplays},set:{ value in
                        box.allDisplays = value
                        defaults.set(value,forKey:"allDisplays")
                        box.update()
                    })) {
                        Text(tr("flash.all")).tag(true)
                        Text(tr("flash.primary")).tag(false)
                    }.pickerStyle(.inline)
                } label: {
                    Text(tr(box.allDisplays ? "flash.all" : "flash.primary")).font(.system(size:12))
                }.accessibilityLabel(tr("flash.displays")).help(tr("flash.displays"))
                Menu {
                    Picker(tr("flash.duration"),selection:Binding(get:{box.hoverSeconds},set:{ value in
                        box.hoverSeconds = value
                        defaults.set(value,forKey:"hoverSeconds")
                    })) {
                        ForEach(Inbox.hoverOptions,id:\.self) { n in Text(tr("seconds",n)).tag(n) }
                    }.pickerStyle(.inline)
                } label: {
                    Text(tr("flash.shortTime",box.hoverSeconds)).font(.system(size:12)).monospacedDigit()
                }.accessibilityLabel(tr("flash.duration"))
            }.menuStyle(.borderlessButton).fixedSize().padding(.trailing,47).disabled(!box.flash)
        }
    }
    private var runningCountsRow:some View {
        HStack {
            Text(tr("runningCounts"))
            Spacer(minLength:4)
            Menu {
                Picker(tr("runningCounts"),selection:Binding(get:{box.runningCounts},set:box.selectRunningCounts)) {
                    ForEach(RunningCounts.allCases,id:\.self) { mode in Text(mode.title).tag(mode) }
                }.pickerStyle(.inline)
            } label: {
                Text(box.runningCounts.title).font(.system(size:12))
            }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel(tr("runningCounts"))
        }.frame(height:21).disabled(!box.showProgress).help(tr("runningCounts.help"))
    }
    private var configuration: some View {
        VStack(spacing:7) {
            HStack(spacing:2) {
                ForEach(Inbox.SettingsTab.allCases,id:\.self) { tab in
                    Button {
                        box.tab = tab
                        box.error = ""
                    } label: {
                        Text(tr(tab.rawValue))
                            .font(.system(size:12,weight:.medium))
                            .foregroundStyle(box.tab == tab ? Color.primary : .secondary)
                            .frame(maxWidth:.infinity).frame(height:24)
                            .background(RoundedRectangle(cornerRadius:6).fill(box.tab == tab ? Color(nsColor:.controlBackgroundColor) : .clear))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(box.tab == tab ? .isSelected : [])
                }
            }.padding(3).background(RoundedRectangle(cornerRadius:9).fill(Color.secondary.opacity(0.11)))
            if box.tab == .sounds {
                VStack(spacing:3) {
                    soundRow
                    Divider().padding(.vertical,2)
                    ForEach(Source.apps,id:\.self) { source in appSoundRow(source) }
                }.padding(.horizontal,3)
            } else if box.tab == .display {
                VStack(spacing:4) {
                    Toggle(tr("progress"),isOn:Binding(get:{box.showProgress},set:{box.showProgress=$0; defaults.set($0,forKey:"showProgress"); box.update()}))
                    runningCountsRow
                    Toggle(tr("names"),isOn:Binding(get:{!box.compact},set:{box.compact = !$0; defaults.set(!$0,forKey:"compact"); box.update()}))
                    Divider()
                    flashRow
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
        if let n = box.visibleWaiting[source] {
            if source == .gravity { return waitingLabel(n,source:source) }
            return n == 1 ? tr("reply") : waitingLabel(n)
        }
        if let n = box.pinCounts[source] {
            let recent = box.unread[source,default:0] - n
            return tr("unread.chats",n) + (recent > 0 ? tr("also.done",recent) : "")
        }
        if box.failures.contains(source) { return tr("read.failed") }
        if let count = box.unread[source], count > 0 {
            return tr("done.tasks",count)
        }
        if let jobs = box.visibleRunning[source] {
            let current = box.showProgress && box.runningCounts.showsApps && jobs > 1
                ? tr("runningCounts.busy",jobs) : tr("working")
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
                        box.tab = .apps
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
                else if box.settings && box.tab == .apps {
                    Button { box.matchApps() } label: {
                        Label(box.matching ? tr("matching") : tr("match"),systemImage:"arrow.clockwise")
                    }.buttonStyle(.plain).foregroundStyle(teal).disabled(box.matching || box.disabled.count == Source.apps.count)
                    Spacer()
                    Text(box.disabled.count == Source.apps.count ? tr("paused.all") : (box.didMatch ? tr("matched.count",box.matches.values.filter(\.matched).count,Source.apps.count-box.disabled.count) : tr("local")))
                        .font(.system(size:11)).foregroundStyle(.secondary)
                } else if box.settings && box.tab != .apps {
                    if !standalone && box.disabled.count < Source.apps.count && !box.demo {
                        Button(tr("test")) { box.preview() }.buttonStyle(.plain).foregroundStyle(teal)
                    } else {
                        Text(tr("pins")).foregroundStyle(.secondary)
                    }
                } else if box.waitingTotal > 0 {
                    Image(systemName:"questionmark.circle.fill").foregroundStyle(.orange)
                    Text(box.statusLine.requestTitle).foregroundStyle(.secondary)
                } else if !box.pinned.isEmpty {
                    Circle().fill(Color.blue).frame(width:8,height:8)
                    Text(tr("read")).foregroundStyle(.secondary)
                } else if box.demo {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(teal)
                    Text(tr("test.running")).foregroundStyle(teal)
                } else {
                    Circle().fill(box.disabled.count == Source.apps.count ? Color.secondary : teal).frame(width:6,height:6)
                    Text(box.total > 0 ? tr("timer",Int(box.completionLifetime)) : (!box.visibleRunning.isEmpty ? tr("busy") : (box.disabled.count == Source.apps.count ? tr("paused") : tr("monitoring")))).foregroundStyle(.secondary)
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
                Button(tr("test")) { box.preview() }.controlSize(.small).disabled(box.disabled.count == Source.apps.count || box.demo)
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
    private let presenter = AlertPresenter()
    private var spinTimer: Timer?
    private var spinFrames: [NSImage] = []
    private var phase = 0
    private var frameKey = ""
    private func animate(_ line: StatusLine, button: NSStatusBarButton) {
        let animate = line.spinning && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let key = line.countMode.rawValue + "/" + line.details + (animate ? "/spin" : "/still")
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
        box.themeNames = defaults.dictionary(forKey:"themeNames") as? [String:[String:String]] ?? [:]
        box.restoreThemes(SoundLibrary(),selected:defaults.string(forKey:"selectedPackID"),enabled:defaults.bool(forKey:"usePack"))
        box.stopSound = { [weak self] in self?.presenter.silence() }
        box.voice = { [weak self] line,preview,source in
            guard let self else { return }
            self.presenter.speak(line,box:self.box,preview:preview,source:source)
        }
        box.notify = { [weak self] batch in
            guard let self else { return }
            self.presenter.present(batch,box:self.box) { [weak self] in self?.showPanel() }
        }
        NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,
                                               object:nil,queue:.main) { [weak self] _ in
            guard let self else { return }
            self.presenter.refreshDisplays(self.box)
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
        presenter.sync(box)
        let line = box.statusLine
        let busy = !line.entries.isEmpty
        let showIcons = box.compact && busy
        let titleText = showIcons ? line.compactTitle : line.text
        let title = (box.demo ? (titleText.isEmpty ? tr("demo") : tr("demo") + " · ") : "") + titleText
        if showIcons || line.spinning || line.waitingTotal > 0 || !box.pinned.isEmpty {
            animate(line,button:button)
        } else {
            animate(StatusLine([:]),button:button)
            if busy {
                let config = NSImage.SymbolConfiguration(pointSize:16,weight:.semibold)
                    .applying(.init(paletteColors:[.systemGreen]))
                let check = NSImage(systemSymbolName:"checkmark.circle.fill",accessibilityDescription:"DoneBar")?.withSymbolConfiguration(config)
                check?.isTemplate = false
                button.image = check ?? MenuMark.idle
            } else if box.disabled.count == Source.apps.count {
                button.image = NSImage(systemSymbolName:"pause.circle",accessibilityDescription:"DoneBar")?
                    .withSymbolConfiguration(.init(pointSize:15,weight:.medium))
            } else {
                button.image = MenuMark.idle
            }
        }
        button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        button.title = title.isEmpty ? "" : " " + title
        button.font = .systemFont(ofSize:12,weight:.medium)
        let description = busy ? line.details : tr("idle.help")
        button.toolTip = box.demo ? tr("test") : description + (box.clickTarget() == nil ? "" : "\n" + tr("click.help"))
        button.setAccessibilityLabel(busy ? "DoneBar · " + description : description)
    }
    @objc func toggle() {
        guard let button = item.button else { return }
        let event = NSApp.currentEvent
        let panelRequested = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        var iconX: CGFloat?
        if let event, event.type == .leftMouseUp, let cell = button.cell, let image = button.image {
            let rect = cell.imageRect(forBounds:button.bounds)
            let x = button.convert(event.locationInWindow,from:nil).x
            if rect.width > 0 && x >= rect.minX && x < rect.maxX {
                iconX = (x - rect.minX) * image.size.width / rect.width
            }
        }
        box.error = ""
        if let target = box.clickTarget(iconX:iconX,panelRequested:panelRequested) {
            presenter.opened(target,box:box)
            box.open(target) { [weak self] in self?.showPanel() }
            return
        }
        if popover.isShown { popover.performClose(nil); return }
        showPanel()
    }
    private func showPanel() {
        guard let button = item.button else { return }
        if dashboard?.isVisible == true { dashboard?.orderOut(nil) }
        box.settings = false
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
        let sandbox = "DoneBarAudioTests." + UUID().uuidString
        let prefs = UserDefaults(suiteName:sandbox)!
        defer { prefs.removePersistentDomain(forName:sandbox) }
        let box = Inbox(audioPreferences:prefs)
        box.disabled = []
        precondition(box.sound && box.soundChoice == .synth(.peon))
        do {
            let primary = NSRect(x:0,y:0,width:1400,height:850)
            let above = NSRect(x:-200,y:900,width:1920,height:1050)
            let side = NSRect(x:-1280,y:-120,width:1280,height:900)
            let frames = [primary,above,side,primary]
            precondition(box.allDisplays && AlertPresenter.targets(frames,all:box.allDisplays) == [primary,above,side])
            prefs.set(false,forKey:"allDisplays")
            let restored = Inbox(audioPreferences:prefs)
            precondition(!restored.allDisplays && AlertPresenter.targets(frames,all:restored.allDisplays) == [primary])
            precondition(AlertPresenter.targets([],all:true).isEmpty)
            precondition(AlertPresenter.targets([side],all:false) == [side])
            print("PASS all displays by default, saved primary-only, mirrored, unplugged and offset screens")
        }
        do {
            var lines = [WorkerLine]()
            box.voice = { line,_,_ in lines.append(line) }
            box.receive([],counts:[:],failures:[])
            box.receive([],counts:[:],failures:[],active:[.codex:1])
            precondition(lines == [.start] && lines[0].peonText == "Work, work.")
            let alternate = Inbox(audioPreferences:prefs)
            alternate.selectSound(.recording)
            precondition(alternate.soundChoice == .recording)
            alternate.selectSound(.synth(.peon))
            precondition(alternate.soundChoice == .synth(.peon))
            prefs.set(false,forKey:"sound")
            prefs.set(5,forKey:"ringSeconds")
            let muted = Inbox(audioPreferences:prefs)
            precondition(!muted.sound && muted.soundChoice == .ring(5))
            prefs.set(true,forKey:"workerVoice")
            prefs.set(true,forKey:"sound")
            let recorded = Inbox(audioPreferences:prefs)
            precondition(recorded.sound && recorded.soundChoice == .recording)
            prefs.set(true,forKey:"syntheticPeon")
            precondition(Inbox(audioPreferences:prefs).soundChoice == .synth(.peon))
            prefs.set(false,forKey:"workerVoice")
            precondition(Inbox(audioPreferences:prefs).soundChoice == .ring(5))
            print("PASS new install Peon speech, first task, manual switch, existing voice, mute and chime preferences")
        }
        do {
            let route = Inbox(audioPreferences:prefs)
            route.selectSound(.ring(3))
            route.setOverride(.synth(.peon),for:.codex)
            route.setOverride(.synth(.peasant),for:.code)
            route.setOverride(.synth(.brewmaster),for:.gravity)
            let restored = Inbox(audioPreferences:prefs)
            restored.disabled = []
            restored.sound = true
            precondition(restored.soundChoice(for:.cowork) == .synth(.peasant))
            var heard = [Inbox.SoundChoice]()
            restored.voice = { _,_,source in heard.append(restored.soundChoice(for:source!)) }
            restored.notify = { heard += $0.map { restored.soundChoice(for:$0.source) } }
            restored.receive([],counts:[:],failures:[])
            restored.receive([],counts:[:],failures:[],active:[.cowork:1])
            restored.receive([],counts:[:],failures:[],waiting:[.gravity:1])
            restored.receive([.codex],counts:[:],failures:[])
            restored.receive([],counts:[:],failures:[],codex:CodexNotices(failedTasks:[.cowork]))
            precondition(heard == [.synth(.peasant),.synth(.brewmaster),.synth(.peon),.synth(.peasant)])
            restored.setOverride(nil,for:.cowork)
            restored.selectSound(.ring(2))
            precondition(restored.soundChoice(for:.code) == .ring(2))
            restored.setOverride(.ring(8),for:.codex)
            precondition(restored.soundChoice(for:.codex) == .ring(8))
            restored.sound = false
            restored.flash = false
            restored.receive([.gravity],counts:[:],failures:[])
            precondition(heard.count == 4)
            for line in WorkerLine.allCases {
                precondition(Set(VoicePreset.allCases.map { line.phrase($0) }).count == 3)
            }
            prefs.removeObject(forKey:"appSounds")
            print("PASS per-app voices after restart, Cowork grouping, approvals, failures, completion, follow and mute")
        }
        box.voice = { _,_,_ in }
        box.receive([],counts:[:],failures:[])
        precondition(AppLanguage.system.resolved(["zh-Hans-CN"]) == .chinese)
        precondition(AppLanguage.system.resolved(["fr-FR","en-US"]) == .english)
        precondition(AppLanguage.system.resolved(["de-DE"]) == .english)
        precondition(AppLanguage.english.resolved(["zh-CN"]) == .english)
        box.selectRunningCounts(.off)
        box.sound = false
        box.hoverSeconds = 5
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
        do {
            let clicks = Inbox()
            clicks.disabled = []
            clicks.sound = false
            clicks.showProgress = true
            let allBusy: [Source:Int] = [.codex:3,.gravity:1,.code:1]
            let time = Date()
            let blue = DesktopThread(host:"claude-chat",id:"blue")
            let notice = CodexNotices(unread:[blue])
            precondition(clicks.clickTarget() == nil)
            clicks.receive([],counts:[:],failures:[],active:allBusy)
            precondition(clicks.clickTarget(iconX:35) == nil && clicks.statusLine.spinning)
            clicks.receive([],counts:[:],failures:[],active:allBusy,codex:notice,now:time)
            precondition(clicks.clickTarget(iconX:5) == .code && clicks.clickTarget() == .code)
            clicks.receive([.codex],counts:[:],failures:[],active:allBusy,codex:notice,now:time.addingTimeInterval(1))
            precondition(clicks.clickTarget() == .codex && clicks.clickTarget(iconX:33) == .code)
            clicks.receive([],counts:[:],failures:[],active:allBusy,waiting:[.gravity:1],codex:notice,now:time.addingTimeInterval(2))
            precondition(!clicks.statusLine.spinning && clicks.statusLine.requestTitle == "待授权")
            precondition(clicks.clickTarget(iconX:6) == .codex && clicks.clickTarget(iconX:31) == .code)
            precondition(clicks.clickTarget(iconX:61) == .gravity && clicks.clickTarget() == .gravity)
            precondition(clicks.clickTarget(iconX:61,panelRequested:true) == nil && clicks.total == 2)
            clicks.clear(.gravity)
            clicks.showProgress = false
            precondition(clicks.clickTarget() == .gravity && clicks.pinned == [blue])
            clicks.receive([],counts:[:],failures:[],active:allBusy,codex:notice,now:time.addingTimeInterval(10))
            clicks.expire(at:time.addingTimeInterval(10))
            precondition(clicks.clickTarget() == .code)
            clicks.receive([],counts:[:],failures:[],active:allBusy)
            clicks.showProgress = true
            precondition(clicks.clickTarget() == nil && clicks.statusLine.spinning)
            clicks.demo = true
            precondition(clicks.clickTarget() == nil)
            print("PASS approval priority, targeted menu clicks, retained blue dot and panel access")
        }
        do {
            let events = Inbox(audioPreferences:prefs)
            events.disabled = []
            events.sound = true
            events.flash = true
            var cues = [AlertCue]()
            events.notify = { cues.append(contentsOf:$0) }
            let old = DesktopThread(host:"local",id:"old")
            let new = DesktopThread(host:"local",id:"new")
            let busy: [Source:Int] = [.codex:1,.code:1]
            let baseline = CodexNotices(unread:[old])
            events.receive([],counts:[:],failures:[],active:busy,codex:baseline)
            events.receive([],counts:[:],failures:[],active:busy,codex:baseline)
            precondition(cues.isEmpty && events.pinned.contains(old))
            let incoming = CodexNotices(unread:[new])
            events.receive([],counts:[:],failures:[],active:busy,codex:incoming)
            events.receive([],counts:[:],failures:[],active:busy,codex:incoming)
            precondition(cues == [AlertCue(source:.codex,kind:.reply,thread:new)])
            events.receive([.code],counts:[:],failures:[],waiting:[.gravity:1],codex:incoming)
            events.receive([],counts:[:],failures:[],waiting:[.gravity:1],codex:incoming)
            precondition(cues.count == 3 && cues[1] == AlertCue(source:.gravity,kind:.request) && cues[2] == AlertCue(source:.code,kind:.done))
            events.receive([],counts:[:],failures:[],active:busy)
            let thread = DesktopThread(host:"local",id:"timed")
            events.receive([],counts:[:],failures:[],codex:CodexNotices(completed:[thread]))
            events.receive([],counts:[:],failures:[],codex:CodexNotices(unread:[thread]))
            precondition(cues.count == 4 && cues.last == AlertCue(source:.codex,kind:.done,thread:thread))
            events.sound = false
            events.receive([.cowork],counts:[:],failures:[])
            precondition(cues.last == AlertCue(source:.code,kind:.done))
            events.flash = false
            events.receive([],counts:[:],failures:[],waiting:[.codex:1])
            precondition(cues.count == 5 && events.clickTarget() == .codex)
            events.sound = true
            events.preview()
            precondition(cues.last?.kind == .test && !events.demo && events.clickTarget() == .codex)
            print("PASS alert priority, startup silence, reply replacement, no repeated chimes and independent switches")
        }
        do {
            let id = UUID().uuidString.lowercased()
            let other = UUID().uuidString.lowercased()
            let local = DesktopThread(host:"local",id:id)
            let remote = DesktopThread(host:"remote-ssh-work",id:other)
            precondition(local.deepLink?.absoluteString == "codex://threads/" + id)
            precondition(remote.deepLink?.absoluteString == "codex://threads/" + other + "?hostId=remote-ssh-work")
            precondition(DesktopThread(host:"claude-chat",id:id).deepLink?.absoluteString == "claude://claude.ai/chat/" + id)
            precondition(DesktopThread(host:"claude-cowork",id:"local_"+id).deepLink?.absoluteString == "claude://claude.ai/cowork/local_" + id)
            precondition(DesktopThread(host:"claude-code",id:"local_"+id).deepLink?.absoluteString == "claude://code/continue?session=local_" + id)
            precondition(DesktopThread(host:"antigravity",id:id).deepLink == nil)
            precondition(DesktopThread(host:"local",id:"new?prompt=test").deepLink == nil)
            precondition(DesktopThread(host:"claude-code",id:"local_1&source=test").deepLink == nil)
            precondition(DesktopThread(host:"other",id:id).deepLink == nil)
            let clicks = Inbox()
            clicks.disabled = []
            clicks.sound = false
            clicks.flash = true
            clicks.hoverSeconds = 30
            var cues = [AlertCue]()
            clicks.notify = { cues.append(contentsOf:$0) }
            let now = Date()
            func show(_ data:CodexNotices, _ elapsed:Double) {
                clicks.receive([],counts:[:],failures:[],waiting:data.requests.isEmpty ? [:] : [.codex:data.requests.count],codex:data,now:now.addingTimeInterval(elapsed))
            }
            show(CodexNotices(),0)
            show(CodexNotices(unread:[remote]),1)
            show(CodexNotices(unread:[remote,local]),2)
            precondition(cues.count == 2 && cues[0].thread == remote && cues[1].thread == local)
            precondition(clicks.sessionTarget(.codex) == local && clicks.stillActive(cues[0]))
            show(CodexNotices(unread:[local,remote],requests:[remote]),3)
            precondition(clicks.sessionTarget(.codex) == remote && cues.last?.thread == remote)
            show(CodexNotices(unread:[remote,local],requests:[local]),4)
            precondition(clicks.sessionTarget(.codex) == local && cues.last?.thread == local)
            precondition(!clicks.stillActive(cues[2]))
            show(CodexNotices(unread:[remote]),5)
            precondition(clicks.sessionTarget(.codex) == remote && !clicks.stillActive(cues[1]))
            show(CodexNotices(),6)
            precondition(clicks.sessionTarget(.codex) == nil)
            let code = DesktopThread(host:"claude-code",id:"local_"+id)
            show(CodexNotices(completed:[code]),7)
            clicks.expire(at:now.addingTimeInterval(36))
            precondition(clicks.sessionTarget(.code) == code && clicks.stillActive(cues.last!))
            clicks.expire(at:now.addingTimeInterval(38))
            precondition(clicks.sessionTarget(.code) == nil && !clicks.stillActive(cues.last!))
            let before = cues.count
            show(CodexNotices(completed:[local]),40)
            show(CodexNotices(started:[local]),42)
            precondition(clicks.sessionTarget(.codex) == nil)
            show(CodexNotices(completed:[local]),44)
            show(CodexNotices(completed:[local],started:[local]),47)
            show(CodexNotices(completed:[code]),49)
            show(CodexNotices(completed:[code]),52)
            show(CodexNotices(),53)
            precondition(cues.count == before + 5 && clicks.total == 2)
            print("PASS successive turns during a long banner, without duplicate badges")
            for urgent in [true,false] {
                for length in Inbox.ringOptions where length > 0 {
                    let sound = NSSound(data:Chime.wave(seconds:length,urgent:urgent))
                    precondition(abs((sound?.duration ?? -1) - Double(length)) < 0.02)
                }
            }
            print("PASS session links, alert ownership, next unread, approval priority, 30s hover and single chime lengths")
        }
        do {
            let events = Inbox(audioPreferences:prefs)
            events.disabled = []
            events.sound = true
            events.worker = true
            events.flash = false
            var spoken = [WorkerLine]()
            var cues = [AlertCue.Kind]()
            events.voice = { line,_,_ in spoken.append(line) }
            events.notify = { cues.append(contentsOf:$0.map(\.kind)) }
            func tick(_ tasks:Int, failed:Bool = false, waiting:Bool = false) {
                events.receive([],counts:[:],failures:[.code],active:tasks > 0 ? [.codex:tasks] : [:],
                               waiting:waiting ? [.codex:1] : [:],codex:CodexNotices(failedTasks:failed ? [.codex] : []))
            }
            tick(1)
            tick(0)
            tick(1)
            tick(2)
            tick(1,waiting:true)
            tick(1)
            tick(0,failed:true)
            tick(0)
            precondition(spoken == [.start,.failed] && cues == [.request] && events.total == 0)
            events.sound = false
            tick(1)
            tick(0,failed:true)
            events.sound = true
            events.worker = false
            tick(1)
            tick(0,failed:true)
            precondition(spoken.count == 2)
            print("PASS worker voice startup silence, grouped starts, approval priority, failure, mute and classic mode")
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            defer { try? FileManager.default.removeItem(at:folder) }
            let input = folder.appendingPathComponent("sample.wav")
            let wav = Chime.wave(seconds:2,urgent:false)
            try! wav.write(to:input)
            try! WorkerLine.start.install(input,in:folder)
            try! Data("invalid".utf8).write(to:input)
            do {
                try WorkerLine.start.install(input,in:folder)
                preconditionFailure("invalid audio overwrote the working clip")
            } catch {}
            let imported = try! Data(contentsOf:WorkerLine.start.file(in:folder))
            precondition(NSSound(data:imported) != nil && imported == wav)
            precondition(!FileManager.default.fileExists(atPath:WorkerLine.done.file(in:folder).path))
            print("PASS user audio survives deletion or corrupt replacement and is scoped to one event")
        }
        do {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let sounds = root.appendingPathComponent("sounds")
            try! FileManager.default.createDirectory(at:sounds,withIntermediateDirectories:true)
            defer { try? FileManager.default.removeItem(at:root) }
            let file = root.appendingPathComponent("openpeon.json")
            let cache = root.appendingPathComponent("saved.plist")
            let a = Chime.wave(seconds:2,urgent:false)
            let b = Chime.wave(seconds:2,urgent:true)
            try! a.write(to:sounds.appendingPathComponent("a.wav"))
            try! b.write(to:sounds.appendingPathComponent("b.wav"))
            let manifest = #"{"cesp_version":"1.0","name":"local","display_name":"Local","version":"1.0.0","author":{"name":"Alice"},"license":"CC0-1.0","categories":{"task.complete":{"sounds":[{"file":"sounds/a.wav","label":"A"},{"file":"sounds/b.wav","label":"B"}]}}}"#
            try! Data(manifest.utf8).write(to:file)
            try! SoundPack(selection:root).save(to:cache)
            let pack = SoundPack.load(from:cache)!
            precondition(pack.author == "Alice" && pack.license == "CC0-1.0" && pack.count == 2)
            var history = [String:String]()
            let first = pack.pick(WorkerLine.done.category,last:&history)
            let second = pack.pick(WorkerLine.done.category,last:&history)
            precondition((first == a && second == b) || (first == b && second == a))
            precondition(pack.pick(WorkerLine.start.category,last:&history) == nil)
            print("PASS OpenPeon folder, credits, restart, random clips without repeats, quiet missing events")
            try! a.write(to:root.appendingPathComponent("outside.wav"))
            try! FileManager.default.createSymbolicLink(at:sounds.appendingPathComponent("link.wav"),withDestinationURL:root.appendingPathComponent("outside.wav"))
            try! Data("bad".utf8).write(to:sounds.appendingPathComponent("fake.wav"))
            for invalid in ["sounds/link.wav","sounds/../outside.wav","sounds/fake.wav","sounds/missing.wav","https://example.invalid/audio.mp3"] {
                try! Data(manifest.replacingOccurrences(of:"sounds/a.wav",with:invalid).utf8).write(to:file)
                precondition((try? SoundPack(selection:file)) == nil)
            }
            let bad = manifest.replacingOccurrences(of:#""label":"A""#,with:#""label":"A","sha256":"wrong""#)
            try! Data(bad.utf8).write(to:file)
            do {
                try SoundPack(selection:file).save(to:cache)
                preconditionFailure("bad checksum accepted")
            } catch SoundPack.Issue.digest {} catch { preconditionFailure("unexpected error") }
            precondition(SoundPack.load(from:cache)?.manifest == Data(manifest.utf8))
            print("PASS invalid paths, missing or fake audio, wrong checksum and prior pack retained")
            let secondRoot = root.appendingPathComponent("Library")
            let legacy = secondRoot.appendingPathComponent("ImportedPack.plist")
            try! pack.save(to:legacy)
            var library = SoundLibrary(root:secondRoot)
            let themes = Inbox(audioPreferences:prefs)
            themes.worker = true
            themes.restoreThemes(library,selected:nil,enabled:true)
            precondition(themes.soundChoice == .pack("local"))
            for name in ["two","three"] {
                let next = manifest.replacingOccurrences(of:"local",with:name)
                try! Data(next.utf8).write(to:file)
                try! library.install(SoundPack(selection:file))
            }
            let reloaded = SoundLibrary(root:secondRoot)
            themes.restoreThemes(reloaded,selected:"three",enabled:true)
            precondition(themes.activePack?.identifier == "three" && reloaded.entries.count == 3)
            themes.selectSound(.pack("two"))
            precondition(themes.activePack?.identifier == "two")
            themes.selectSound(.pack("missing"))
            precondition(themes.activePack?.identifier == "two")
            themes.selectSound(.ring(5))
            precondition(themes.activePack == nil && !themes.worker)
            themes.selectSound(.recording)
            precondition(themes.activePack == nil && themes.worker)
            try! library.install(pack)
            let scoped = Inbox(audioPreferences:prefs)
            scoped.restoreThemes(library,selected:nil,enabled:false)
            scoped.selectSound(.recording)
            scoped.setOverride(.pack("two"),for:.code)
            scoped.setOverride(.pack("three"),for:.gravity)
            let reopened = Inbox(audioPreferences:prefs)
            reopened.restoreThemes(library,selected:nil,enabled:false)
            reopened.selectSound(.recording)
            precondition(reopened.soundChoice(for:.cowork) == .pack("two"))
            precondition(reopened.soundPack(for:reopened.soundChoice(for:.gravity))?.identifier == "three")
            try! reopened.removePack("two")
            precondition(reopened.soundChoice(for:.code) == .recording)
            precondition(reopened.soundChoice(for:.gravity) == .pack("three"))
            let persisted = prefs.dictionary(forKey:"appSounds") as? [String:String]
            precondition(persisted == ["gravity":"pack:three"])
            prefs.removeObject(forKey:"appSounds")
            print("PASS per-app local packs, stored choices and fallback after deletion")
            let remaining = SoundLibrary(root:secondRoot)
            precondition(remaining.entries.count == 2 && remaining.load("local") != nil && remaining.load("three") != nil)
            print("PASS theme switching, previous selection, legacy pack, failed switch, update and scoped removal")
            do {
                // Synthetic audio only. The source category can differ from
                // the desired event, but every clip must still be declared.
                let paths = ["PeasantYes4","PeasantJobDone","PeasantWhat1","PeasantYesAttack4"]
                let clips = paths.map { ["file":"sounds/" + $0 + ".wav","label":$0] }
                let source:[String:Any] = ["name":"peasant","version":"1.0.0","display_name":"Example",
                    "cesp_version":"1.0","license":"CC0-1.0","author":["name":"Tester"],
                    "categories":["session.start":["sounds":clips]]]
                let bytes = try! JSONSerialization.data(withJSONObject:source)
                try! bytes.write(to:file)
                for (i,clip) in clips.enumerated() {
                    try! (i == 1 ? b : a).write(to:root.appendingPathComponent(clip["file"]!))
                }
                let preset = try! SoundPack(selection:root,preset:.peasant)
                let saved = root.appendingPathComponent("preset.plist")
                try! preset.save(to:saved)
                let restored = SoundPack.load(from:saved)!
                precondition(restored.preset == .peasant && restored.manifest == bytes && restored.count == 4)
                precondition(restored.pick("task.complete",last:&history) == b)
                precondition(restored.pick("input.required",last:&history) == a)
                precondition((try? SoundPack(selection:file,preset:.peon)) == nil)
                let partial = String(decoding:bytes,as:UTF8.self).replacingOccurrences(of:"PeasantJobDone",with:"Other")
                try! Data(partial.utf8).write(to:file)
                precondition((try? SoundPack(selection:file,preset:.peasant)) == nil)
                precondition(SoundPack.load(from:saved)?.count == 4)
                for item in VoicePreset.allCases {
                    precondition(Set(item.assignments.keys) == Set(SoundPack.categories) && Set(item.assignments.values).count == 4)
                }
                print("PASS local presets, cross-category mapping, attribution, restart, mismatch and missing clip")
            }
        }
        do {
            let inbox = Inbox(audioPreferences:prefs)
            inbox.disabled = []
            inbox.sound = false
            inbox.flash = true
            inbox.hoverSeconds = 30
            inbox.showProgress = true
            var batches = [[AlertCue]]()
            inbox.notify = { batches.append($0) }
            let chat = DesktopThread(host:"claude-chat",id:"chat")
            let another = DesktopThread(host:"claude-chat",id:"other")
            let local = DesktopThread(host:"local",id:"local")
            let now = Date()
            func push(_ elapsed:Double,_ data:CodexNotices, active:[Source:Int] = [:]) {
                inbox.receive([],counts:[:],failures:[],active:active,codex:data,now:now.addingTimeInterval(elapsed))
            }
            push(0,CodexNotices(unread:[chat,another]))
            push(1,CodexNotices())
            push(2,CodexNotices(started:[chat]),active:[.code:1])
            push(4,CodexNotices(completed:[chat,another]))
            precondition(batches == [[AlertCue(source:.code,kind:.done,thread:chat)]])
            precondition(inbox.total == 1 && inbox.sessionTarget(.code) == chat)
            push(5,CodexNotices(started:[chat]),active:[.code:1])
            precondition(inbox.statusLine.spinning && inbox.total == 0)
            push(6,CodexNotices(unread:[chat,local]),active:[.gravity:3])
            precondition(batches.count == 2 && batches[1].map(\.thread) == [local,chat])
            precondition(inbox.statusLine.entries.filter(\.active).map(\.source) == [.gravity])
            precondition(inbox.clickTarget(iconX:7) == .codex && inbox.clickTarget(iconX:34) == .code)
            push(7,CodexNotices(unread:[chat,local],completed:[local,chat]))
            precondition(batches.count == 2 && inbox.total == 2)
            push(8,CodexNotices(unread:[local],completed:[chat],started:[chat]))
            precondition(batches.count == 3 && batches[2].first?.thread == chat)
            precondition(inbox.pinned == [local])
            print("PASS quick Claude follow-up, delayed duplicate in another chat, combined replies and independent spinner")
            let urgent = AlertCue(source:.gravity,kind:.request)
            let rows = AlertCue.grouped([urgent,batches[2][0]],keeping:batches[1])
            precondition(rows.map(\.source) == [.gravity,.codex,.code] && rows.last?.kind == .reply)
            let card = FlashCard(cues:batches[1],icons:inbox.icons,reducedMotion:true,open:{ _ in })
            let renderer = ImageRenderer(content:card)
            renderer.scale = 2
            let image = NSBitmapImageRep(cgImage:renderer.cgImage!)
            try! image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"work/combined.png"))
            print("PASS one row per app, approvals first, combined banner rendering")
        }
        let matchTest = Inbox()
        matchTest.disabled = []
        var rescans = 0
        matchTest.rescan = { rescans += 1 }
        matchTest.matchApps()
        let timeout = Date().addingTimeInterval(5)
        while matchTest.matching && Date() < timeout { RunLoop.current.run(until:Date().addingTimeInterval(0.05)) }
        precondition(matchTest.didMatch && rescans == 1 && matchTest.matches.count == 3)
        print("PASS missing installation, fresh profile, manual match callback")
        for mode in ["empty","unread","busy","settings","preferences","sounds"] {
            if mode == "unread" { box.receive([],counts:box.counts,failures:[],codex:CodexNotices(unread:[DesktopThread(host:"claude-chat",id:"demo"),DesktopThread(host:"antigravity",id:"demo")])) }
            if mode == "busy" { box.receive([.codex,.codex,.gravity],counts:box.counts,failures:[]) }
            box.settings = ["settings","preferences","sounds"].contains(mode)
            box.tab = mode == "sounds" ? .sounds : mode == "preferences" ? .display : .apps
            if mode == "sounds" {
                box.setOverride(.synth(.peon),for:.codex)
                box.setOverride(.synth(.peasant),for:.code)
                box.setOverride(.synth(.brewmaster),for:.gravity)
            }
            if mode == "preferences" { box.selectRunningCounts(.both) }
            let originalPins = box.pinned
            box.sound = box.tab == .sounds
            box.worker = box.tab == .sounds
            box.ringSeconds = 5
            box.hoverSeconds = box.tab == .display ? 30 : 5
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
        box.selectRunningCounts(.off)
        box.sound = false
        box.hoverSeconds = 5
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
        precondition(priority.entries.map(\.source) == [.codex,.gravity] && priority.entries.filter(\.active).map(\.source) == [.gravity])
        precondition(priority.details.contains("已完成") && priority.details.contains("处理中"))
        precondition(sample.entries.filter(\.active).map(\.source) == [.gravity] && sample.entries.count == 3)
        box.receive([.code],counts:box.counts,failures:[],active:[.codex:2])
        box.receive([],counts:box.counts,failures:[],active:[.gravity:1])
        precondition(box.statusLine.spinning && box.statusLine.entries.map(\.source) == [.code,.gravity])
        box.clear()
        precondition(box.statusLine.spinning && box.statusLine.entries.first?.source == .gravity)
        box.receive([.codex],counts:box.counts,failures:[],active:[.codex:2])
        box.receive([],counts:box.counts,failures:[],active:[:])
        box.expire(at:Date().addingTimeInterval(9))
        precondition(box.statusLine.entries.isEmpty)
        print("PASS each app retains its own spinner while other apps complete")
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
        do {
            let busy:[Source:Int] = [.codex:3,.code:2]
            let plain = StatusLine([:],active:busy)
            let perApp = StatusLine([:],active:busy,countMode:.perApp)
            let sum = StatusLine([:],active:busy,countMode:.total)
            let both = StatusLine([:],active:busy,countMode:.both)
            precondition(plain.totalLabel == nil && !plain.entries.contains(where:\.showBadge))
            precondition(perApp.entries.filter(\.showBadge).map(\.jobs) == [3,2] && perApp.totalLabel == nil)
            precondition(!sum.entries.contains(where:\.showBadge) && sum.compactTitle == "5")
            precondition(both.entries.allSatisfy(\.showBadge) && both.compactTitle == "5" && both.text.hasSuffix("5"))
            precondition(both.details.contains("Codex · 运行中 3") && both.details.contains("Claude · 运行中 2"))
            let oneApp = StatusLine([:],active:[.codex:3],countMode:.both)
            precondition(oneApp.totalLabel == nil && oneApp.entries.first?.showBadge == true)
            let twoSingles = StatusLine([:],active:[.code:1,.gravity:1],countMode:.both)
            precondition(twoSingles.compactTitle == "2" && !twoSingles.entries.contains(where:\.showBadge))
            for mode in RunningCounts.allCases {
                let one = StatusLine([:],active:[.code:1],countMode:mode)
                precondition(!one.entries[0].showBadge && one.totalLabel == nil)
            }
            let notice = StatusLine([.code:1],active:[.codex:12,.code:2],waiting:[.gravity:1],pins:[.code:1],countMode:.both)
            precondition(notice.runningTotal == 14 && notice.entries.filter(\.showBadge).map(\.source) == [.codex])
            precondition(notice.compactTitle == "待授权 · 14")
            let originalLanguage = AppLanguage.current
            AppLanguage.current = .english
            precondition(sum.compactTitle == "5" && both.compactTitle == "5")
            precondition(both.text.hasSuffix(" · 5") && both.details.hasSuffix("5 total"))
            precondition(notice.compactTitle.hasSuffix(" · 14") && notice.text.hasSuffix(" · 14"))
            AppLanguage.current = originalLanguage
            print("PASS numeric menu totals in English and Chinese, including mixed alerts")
            precondition(notice.iconTarget(at:32) == nil && notice.iconTarget(at:38) == .code && notice.iconTarget(at:66) == .gravity)
            precondition(plain.icons(box.icons).size == sum.icons(box.icons).size)
            precondition(both.icons(box.icons).size.width > plain.icons(box.icons).size.width)
            let sameWidth = StatusLine([:],active:[.codex:2,.code:3],countMode:.both)
            precondition(sameWidth.details != both.details && sameWidth.icons(box.icons).tiffRepresentation != both.icons(box.icons).tiffRepresentation)
            print("PASS off, per-app, total, both, single jobs, equal totals, mixed alerts and click geometry")
            let settings = Inbox(audioPreferences:prefs)
            settings.selectRunningCounts(.both)
            let check = Inbox(audioPreferences:prefs)
            check.disabled = [.gravity]
            check.sound = false
            check.flash = false
            check.showProgress = true
            check.receive([],counts:[:],failures:[],active:[.code:1,.cowork:2,.codex:2,.gravity:7])
            precondition(check.statusLine.compactTitle == "5" && check.statusLine.entries.map(\.jobs) == [2,3])
            check.showProgress = false
            precondition(check.statusLine.runningTotal == 0 && check.statusLine.compactTitle.isEmpty)
            check.showProgress = true
            check.receive([],counts:[:],failures:[],active:[.codex:1])
            precondition(check.statusLine.totalLabel == nil && !check.statusLine.entries[0].showBadge)
            settings.selectRunningCounts(.off)
            print("PASS saved count mode, Claude grouping, disabled apps, progress toggle and counts shrinking")
            let preview = VStack(alignment:.leading,spacing:9) {
                ForEach([perApp,sum,both,notice].indices,id:\.self) { i in
                    let line = [perApp,sum,both,notice][i]
                    HStack(spacing:6) {
                        Text(line.countMode.title).foregroundStyle(.secondary).frame(width:82,alignment:.leading)
                        Image(nsImage:line.icons(box.icons,frame:2))
                        if !line.compactTitle.isEmpty { Text(line.compactTitle) }
                    }
                }
            }.font(.system(size:12,weight:.medium)).padding(12).background(Color(white:0.15))
            let render = ImageRenderer(content:preview.environment(\.colorScheme,.dark))
            render.scale = 2
            let result = NSBitmapImageRep(cgImage:render.cgImage!)
            try! result.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"work/counts.png"))
        }
        let motion = StatusLine([:],active:[.codex:2,.gravity:1])
        box.receive([.code,.codex],counts:box.counts,failures:[],active:[.codex:2,.gravity:1],waiting:[.codex:1])
        precondition(box.statusLine.entries.filter(\.active).map(\.source) == [.gravity] && box.statusLine.entries.count == 3)
        precondition(box.ordered.first == .codex)
        box.expire(at:Date().addingTimeInterval(10))
        box.clear()
        precondition(box.statusLine.compactTitle == "待回复" && box.statusLine.spinning)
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
        do {
            let mark = MenuMark.idle
            precondition(mark.isTemplate)
            let finished = StatusLine([.codex:1,.code:3,.gravity:12])
            let combined = StatusLine([.code:2],pins:[.code:1])
            let badgeWidth = finished.entries[0].iconWidth
            precondition(finished.iconTarget(at:badgeWidth-1) == .codex)
            precondition(finished.iconTarget(at:badgeWidth+1) == nil)
            precondition(finished.iconTarget(at:badgeWidth+5) == .code)
            precondition(finished.iconTarget(at:finished.icons(box.icons).size.width-1) == .gravity)
            for scale in [1,2] {
                let row = VStack(spacing:0) {
                    ForEach([false,true],id:\.self) { dark in
                        HStack(spacing:13) {
                            Image(nsImage:mark).renderingMode(.template).foregroundStyle(dark ? Color.white : Color.black)
                            Divider().frame(height:16)
                            Image(nsImage:finished.icons(box.icons))
                            Divider().frame(height:16)
                            Image(nsImage:combined.icons(box.icons))
                        }.padding(.horizontal,14).frame(height:32).background(Color(white:dark ? 0.13 : 0.95))
                    }
                }.fixedSize()
                let renderer = ImageRenderer(content:row)
                renderer.scale = CGFloat(scale)
                let bitmap = NSBitmapImageRep(cgImage:renderer.cgImage!)
                // Both eyes must contrast with the visor in either appearance.
                for row in [0,32] {
                    func brightness(_ x:Int,_ y:Int) -> CGFloat {
                        bitmap.colorAt(x:(14+x)*scale,y:(row+6+y)*scale)!.usingColorSpace(.deviceRGB)!.redComponent
                    }
                    let visor = brightness(10,11)
                    for x in [7,13] { precondition(abs(brightness(x,11)-visor) > 0.45) }
                }
                let bytes = bitmap.representation(using:.png,properties:[:])!
                try! bytes.write(to:URL(fileURLWithPath:"work/marks-\(scale).png"))
            }
            print("PASS idle robot and completion badges at 1x and 2x, including enlarged click targets")
        }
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
            precondition(box.total == 1 && box.statusLine.entries.filter(\.active).map(\.source) == [.code])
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
