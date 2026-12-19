// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import CryptoKit

// Local file mappings only. A preset can reference a clip declared in any
// category of the user's manifest. DoneBar never fetches the recordings.
enum VoicePreset:String, CaseIterable, Codable {
    case peon, peasant, brewmaster = "wc3_brewmaster"

    var titleKey:String { "preset." + rawValue }

    var assignments:[String:String] {
        switch self {
        case .peon:
            return ["task.acknowledge":"PeonYes3","task.complete":"PeonWorkComplete",
                    "input.required":"PeonWhat4","task.error":"PeonAngry4"]
        case .peasant:
            return ["task.acknowledge":"PeasantYes4","task.complete":"PeasantJobDone",
                    "input.required":"PeasantWhat1","task.error":"PeasantYesAttack4"]
        case .brewmaster:
            return ["task.acknowledge":"PandarenBrewmasterYes2","task.complete":"PandarenBrewmasterYes3",
                    "input.required":"PandarenBrewmasterWhat4","task.error":"PandarenBrewmasterAngry2"]
        }
    }
}

// Import the four CESP 1.0 categories that DoneBar can observe. Only the
// selected local folder is read. Retain its manifest for attribution.
struct SoundPack: Codable {
    enum Issue: Error { case manifest, path, audio, digest, size, empty, preset }
    private struct Manifest: Decodable {
        struct Author: Decodable { let name:String; let github:String? }
        struct Clip: Decodable { let file:String; let sha256:String? }
        struct Category: Decodable { let sounds:[Clip] }
        let name, display_name, version, cesp_version:String
        let author:Author?
        let license:String?
        let categories:[String:Category]
    }

    static let storage = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("DoneBar/ImportedPack.plist")
    static let categories = ["task.acknowledge","task.complete","input.required","task.error"]
    let name, version, identifier:String
    let author, license:String?
    let preset:VoicePreset?
    let manifest:Data
    private let files:[String:Data]
    private let choices:[String:[String]]

    // Do not resolve untrusted paths, symlinks or Finder aliases outside the pack.
    private static func read(_ root:URL, _ path:String, limit:Int) throws -> Data {
        let parts = path.components(separatedBy:"/")
        guard parts.count <= 12 else { throw Issue.path }
        var url = root
        for part in parts {
            guard !part.isEmpty, part != ".", part != "..",
                  part.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                      (97...122).contains($0) || [45,46,95].contains($0) }) else { throw Issue.path }
            url.appendPathComponent(part)
            let props = try url.resourceValues(forKeys:[.isSymbolicLinkKey,.isAliasFileKey])
            guard props.isSymbolicLink != true, props.isAliasFile != true else { throw Issue.path }
        }
        let info = try url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
        guard info.isRegularFile == true, let size = info.fileSize, size <= limit else { throw Issue.size }
        let data = try Data(contentsOf:url)
        guard data.count <= limit else { throw Issue.size }
        return data
    }

    private static func validAudio(_ data:Data, file:String) -> Bool {
        guard data.count >= 12 else { return false }
        switch (file as NSString).pathExtension.lowercased() {
        case "wav":
            guard data.starts(with:"RIFF".utf8), data.dropFirst(8).starts(with:"WAVE".utf8) else { return false }
        case "mp3":
            guard data.starts(with:"ID3".utf8) || (data[0] == 0xff && data[1] & 0xe0 == 0xe0) else { return false }
        case "ogg":
            guard data.starts(with:"OggS".utf8) else { return false }
        default: return false
        }
        guard let clip = NSSound(data:data) else { return false }
        return clip.duration > 0 && clip.duration <= 8
    }

    init(selection:URL, preset:VoicePreset? = nil) throws {
        guard selection.isFileURL else { throw Issue.path }
        let isFolder = try selection.resourceValues(forKeys:[.isDirectoryKey]).isDirectory == true
        guard isFolder || selection.lastPathComponent == "openpeon.json" else { throw Issue.manifest }
        let root = isFolder ? selection : selection.deletingLastPathComponent()
        let data = try Self.read(root,"openpeon.json",limit:1_048_576)
        guard let pack = try? JSONDecoder().decode(Manifest.self,from:data), pack.cesp_version == "1.0",
              !pack.name.isEmpty, !pack.version.isEmpty, !pack.display_name.isEmpty else { throw Issue.manifest }
        func label(_ text:String) -> String {
            String(text.components(separatedBy:.controlCharacters).joined(separator:" ").prefix(120))
        }
        self.preset = preset
        var categories = pack.categories
        if let preset {
            guard pack.name == preset.rawValue else { throw Issue.preset }
            let declared = pack.categories.values.flatMap { $0.sounds }
            categories = try preset.assignments.mapValues { stem in
                let paths = declared.filter { $0.file == "sounds/" + stem + ".wav" }
                guard let clip = paths.first, paths.allSatisfy({ $0.sha256 == clip.sha256 }) else {
                    throw Issue.preset
                }
                return Manifest.Category(sounds:[clip])
            }
        }
        manifest = data
        name = label(pack.display_name)
        identifier = label(pack.name)
        version = label(pack.version)
        author = pack.author.map { label($0.name) + ($0.github.map { " (@" + label($0) + ")" } ?? "") }
        license = pack.license.map(label)
        var audio = [String:Data](), groups = [String:[String]]()
        var digests = [String:String]()
        var remaining = 50 * 1_048_576
        for key in Self.categories {
            for clip in categories[key]?.sounds ?? [] {
                guard clip.file.hasPrefix("sounds/") else { throw Issue.path }
                if audio[clip.file] == nil {
                    let bytes = try Self.read(root,clip.file,limit:min(remaining,1_048_576))
                    guard Self.validAudio(bytes,file:clip.file) else { throw Issue.audio }
                    remaining -= bytes.count
                    audio[clip.file] = bytes
                }
                if let expected = clip.sha256, let bytes = audio[clip.file] {
                    let digest = digests[clip.file] ?? SHA256.hash(data:bytes).map { String(format:"%02x",$0) }.joined()
                    digests[clip.file] = digest
                    guard digest == expected.lowercased() else { throw Issue.digest }
                }
                if groups[key]?.contains(clip.file) != true { groups[key,default:[]].append(clip.file) }
            }
        }
        guard !groups.isEmpty else { throw Issue.empty }
        files = audio
        choices = groups
    }

    var count:Int { files.count }
    func supports(_ key:String) -> Bool { choices[key]?.isEmpty == false }
    func pick(_ key:String, last:inout [String:String]) -> Data? {
        guard let paths = choices[key] else { return nil }
        let candidates = paths.count > 1 ? paths.filter { $0 != last[key] } : paths
        guard let path = candidates.randomElement() else { return nil }
        last[key] = path
        return files[path]
    }

    // Keep each self-contained, atomically replaced copy separate from individual recordings.
    func save(to url:URL = Self.storage) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let bytes = try encoder.encode(self)
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try bytes.write(to:url,options:.atomic)
    }
    static func load(from url:URL = storage) -> Self? {
        guard let data = try? Data(contentsOf:url,options:.mappedIfSafe) else { return nil }
        return try? PropertyListDecoder().decode(Self.self,from:data)
    }
}

// Only the selected pack needs to keep its audio in memory. Filenames come
// from DoneBar, never from the identifier supplied by a manifest.
struct SoundLibrary {
    struct Entry: Identifiable {
        let id, name:String
        let preset:VoicePreset?
        let url:URL
    }
    private let root:URL
    private(set) var entries = [Entry]()

    init(root:URL = SoundPack.storage.deletingLastPathComponent()) {
        self.root = root
        let directory = root.appendingPathComponent("SoundPacks")
        let files = (try? FileManager.default.contentsOfDirectory(at:directory,
            includingPropertiesForKeys:nil, options:.skipsHiddenFiles)) ?? []
        // Keep 1.22's single imported pack in place, including its selection.
        let legacy = root.appendingPathComponent("ImportedPack.plist")
        for url in [legacy] + files.sorted(by:{ $0.path < $1.path }) where url.pathExtension == "plist" {
            guard let pack = SoundPack.load(from:url), entry(pack.identifier) == nil else { continue }
            entries.append(Entry(id:pack.identifier,name:pack.name,preset:pack.preset,url:url))
        }
        sortEntries()
    }
    private mutating func sortEntries() {
        entries.sort { $0.id < $1.id }
    }
    func entry(_ id:String) -> Entry? { entries.first { $0.id == id } }
    func load(_ id:String) -> SoundPack? {
        guard let item = entry(id), let pack = SoundPack.load(from:item.url),
              pack.identifier == id else { return nil }
        return pack
    }
    var legacyID:String? {
        entries.first { $0.url == root.appendingPathComponent("ImportedPack.plist") }?.id
    }
    mutating func install(_ pack:SoundPack) throws {
        let url = entry(pack.identifier)?.url ?? root.appendingPathComponent("SoundPacks")
            .appendingPathComponent(UUID().uuidString + ".plist")
        try pack.save(to:url)
        entries.removeAll { $0.id == pack.identifier }
        entries.append(Entry(id:pack.identifier,name:pack.name,preset:pack.preset,url:url))
        sortEntries()
    }
    mutating func remove(_ id:String) throws {
        guard let item = entry(id) else { return }
        try FileManager.default.removeItem(at:item.url)
        entries.removeAll { $0.id == id }
    }
}
