// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import CoreServices
import SQLite3

enum Source: String, CaseIterable, Codable {
    case codex, code, cowork, gravity
    static let apps: [Source] = [.codex,.code,.gravity]
    var display: Source { self == .cowork ? .code : self }
    static func grouped(_ values: [Source:Int]) -> [Source:Int] {
        values.reduce(into:[:]) { $0[$1.key.display,default:0] += $1.value }
    }
    var app: String {
        switch self {
        case .codex: return "Codex"
        case .code, .cowork: return "Claude"
        case .gravity: return "Antigravity"
        }
    }
    var label: String { app }
    var bundleIDs: [String] {
        switch self {
        case .codex: return ["com.openai.codex"]
        case .code, .cowork: return ["com.anthropic.claudefordesktop"]
        case .gravity: return ["com.google.antigravity"]
        }
    }
    var path: String {
        switch self {
        case .codex: return ".codex/sessions"
        case .code: return "Library/Logs/Claude"
        case .cowork: return "Library/Application Support/Claude/local-agent-mode-sessions"
        case .gravity: return ".gemini/antigravity/brain"
        }
    }
}

struct Hit {
    let source: Source
    let key: String
    let session: String
}

typealias Row = [String: Any]

func json(_ bytes: Data) -> Row? {
    (try? JSONSerialization.jsonObject(with: bytes)) as? Row
}

func primaryCodex(_ row: Row) -> Bool {
    guard row["type"] as? String == "session_meta", let info = row["payload"] as? Row,
          info["parent_thread_id"] as? String == nil,
          !(info["source"] is Row && (info["source"] as? Row)?["subagent"] != nil),
          ["user", ""].contains(info["thread_source"] as? String ?? "") else { return false }
    let origin = (info["originator"] as? String ?? "").lowercased()
    return origin.contains("codex desktop") || origin == "codex_desktop" ||
           (origin.isEmpty && info["source"] as? String == "vscode")
}

func decode(_ bytes: Data, source: Source, session: String) -> Hit? {
    if source == .code {
        guard bytes.count < 1024,
              let text = String(data: bytes, encoding: .utf8),
              let range = text.range(of: "[Stop hook] Query completed for session "),
              range.lowerBound.utf16Offset(in: text) < 64,
              let id = text[range.upperBound...].split(whereSeparator: { $0.isWhitespace }).first,
              id.hasPrefix("local_") else { return nil }
        return Hit(source: source, key: text, session: String(id))
    }
    let marker: String
    switch source {
    case .codex: marker = "\"task_complete\""
    case .cowork: marker = "\"result\""
    default: marker = "\"PLANNER_RESPONSE\""
    }
    guard bytes.range(of: Data(marker.utf8)) != nil, let row = json(bytes) else { return nil }
    let id: String
    switch source {
    case .codex:
        guard row["type"] as? String == "event_msg", let p = row["payload"] as? Row,
              p["type"] as? String == "task_complete",
              let turn = p["turn_id"] as? String, !turn.isEmpty,
              (p["root_turn_id"] as? String ?? turn) == turn else { return nil }
        id = turn
    case .cowork:
        guard row["type"] as? String == "result", row["subtype"] as? String == "success",
              row["is_error"] as? Bool != true, row["parent_tool_use_id"] as? String == nil else { return nil }
        id = row["uuid"] as? String ?? row["timestamp"] as? String ?? String(bytes.hashValue)
    case .gravity:
        guard row["type"] as? String == "PLANNER_RESPONSE",
              row["status"] as? String == "DONE",
              (row["tool_calls"] as? [Any] ?? []).isEmpty,
              let answer = row["content"] as? String, !answer.isEmpty,
              let index = row["step_index"] as? Int else { return nil }
        id = "\(index)-\(row["created_at"] as? String ?? "")"
    case .code: return nil
    }
    return Hit(source: source, key: source.rawValue + session + id, session: session)
}

// Each desktop conversation can have one active top-level turn. A delayed end
// from a previous turn must not stop a newer one in the same conversation.
private struct Running {
    var turn: String?
    var lastSeen: Date
    // Call ID -> unanswered question indices. Never retain prompts or answers.
    var questions: [String:Set<Int>] = [:]
    mutating func applyReply(_ text:String) {
        let open = "<send_user_message_question_reply>", close = "</send_user_message_question_reply>"
        let text = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard text.hasPrefix(open), text.hasSuffix(close),
              let items = try? JSONSerialization.jsonObject(with:Data(text.dropFirst(open.count).dropLast(close.count).utf8)) as? [Row] else { return }
        for item in items {
            guard let key = item["questionItemId"] as? String,
                  let parts = try? JSONSerialization.jsonObject(with:Data(key.utf8)) as? [Any],
                  parts.count == 3, parts[0] as? String == "request_user_input_async",
                  let id = parts[1] as? String, let index = parts[2] as? Int else { continue }
            questions[id]?.remove(index)
            if questions[id]?.isEmpty == true { questions[id] = nil }
        }
    }
}

private struct Activity {
    static let silenceLimit: TimeInterval = 1800
    var sessions: [Source:[String:Running]] = [:]
    var failedTasks = Set<Source>()
    var waiting: [Source:Int] {
        let n = sessions[.codex]?.values.filter { !$0.questions.isEmpty }.count ?? 0
        return n > 0 ? [.codex:n] : [:]
    }
    mutating func expire(at now: Date) {
        for source in Source.allCases {
            // A laptop can wake with a question still on screen. Silence while
            // waiting for the person is expected, unlike a stale activity spinner.
            sessions[source] = sessions[source]?.filter {
                !$0.value.questions.isEmpty || now.timeIntervalSince($0.value.lastSeen) < Self.silenceLimit
            }
        }
    }
    mutating func start(_ s:Source, _ session:String, _ turn:String?, _ now:Date) {
        // The history lookup can confirm a turn already replayed from the log.
        if s == .codex, let current = sessions[s]?[session], current.turn == nil || current.turn == turn {
            sessions[s]?[session]?.turn = turn
            sessions[s]?[session]?.lastSeen = now
            return
        }
        sessions[s,default:[:]][session] = Running(turn:turn,lastSeen:now)
    }
    private mutating func observeQuestion(_ bytes:Data, session:String, date:Date) {
        let pending = sessions[.codex]?[session]?.questions.isEmpty == false
        guard bytes.prefix(512).range(of:Data("\"request_user_input_async\"".utf8)) != nil ||
                (pending && (bytes.range(of:Data("<send_user_message_question_reply>".utf8)) != nil ||
                             bytes.prefix(256).range(of:Data("\"function_call_output\"".utf8)) != nil)),
              let row = json(bytes), row["type"] as? String == "response_item",
              let p = row["payload"] as? Row else { return }
        switch p["type"] as? String {
        case "function_call":
            guard p["name"] as? String == "request_user_input_async",
                  let id = p["call_id"] as? String, !id.isEmpty,
                  let args = p["arguments"] as? String,
                  let questions = json(Data(args.utf8))?["questions"] as? [Row], !questions.isEmpty else { return }
            if sessions[.codex]?[session] == nil { start(.codex,session,nil,date) }
            sessions[.codex]?[session]?.questions[id] = Set(questions.indices)
        case "function_call_output":
            guard let id = p["call_id"] as? String, sessions[.codex]?[session]?.questions[id] != nil,
                  let output = p["output"] as? String else { return }
            // An acknowledgement only means the question was delivered.
            if json(Data(output.utf8))?["accepted"] as? Bool != true {
                sessions[.codex]?[session]?.questions[id] = nil
            }
        case "message":
            guard p["role"] as? String == "user", let content = p["content"] as? [Row] else { return }
            for item in content where item["type"] as? String == "input_text" {
                if let text = item["text"] as? String { sessions[.codex]?[session]?.applyReply(text) }
            }
        default: return
        }
        sessions[.codex]?[session]?.lastSeen = date
    }
    mutating func stop(_ s:Source, _ session:String, _ turn:String? = nil) {
        if let turn, let current = sessions[s]?[session]?.turn, turn != current { return }
        sessions[s]?[session] = nil
    }
    mutating func observe(_ bytes:Data, source:Source, session:String, date:Date, boot:Bool) {
        if source == .code {
            guard bytes.count < 2048, let line = String(data:bytes,encoding:.utf8),
                  let info = line.range(of:"[info] "), info.lowerBound.utf16Offset(in:line) < 40 else {return}
            let message = line[info.upperBound...]
            if message.hasPrefix("[keep-awake] code session hold released (idle") {
                sessions[.code] = nil
                return
            }
            guard let name = message.split(separator:" ").first(where: { $0.hasPrefix("local_") }) else { return }
            let id = String(name)
            if message.hasPrefix("Mapping internal session ") && message.contains(" to CLI session ") {
                if boot {
                    guard let time = Self.claudeClock.date(from:String(line.prefix(19))),
                          abs(date.timeIntervalSince(time)) < Self.silenceLimit else { return }
                    start(.code,id,nil,time)
                } else { start(.code,id,nil,date) }
            } else if message.hasPrefix("[Stop hook] Query completed for session ") ||
                        message.hasPrefix("Stopping session ") || message.contains("query iterator completed") {
                stop(.code,id)
            }
            return
        }
        if source == .codex && bytes.prefix(200).range(of:Data("\"event_msg\"".utf8)) == nil {
            observeQuestion(bytes,session:session,date:date)
            return
        }
        guard let row = json(bytes), let type = row["type"] as? String else { return }
        switch source {
        case .codex:
            guard type == "event_msg", let p = row["payload"] as? Row,
                  let kind = p["type"] as? String else { return }
            let turn = p["turn_id"] as? String
            if let root = p["root_turn_id"] as? String, let turn, root != turn { return }
            if kind == "task_started" {
                start(source,session,turn,date)
            } else if ["task_complete","turn_aborted","turn_interrupted","task_aborted","task_failed","turn_failed","shutdown_complete"].contains(kind) {
                if !boot, kind == "task_failed" || kind == "turn_failed",
                   let task = sessions[source]?[session], task.turn == nil || task.turn == turn {
                    failedTasks.insert(source)
                }
                stop(source,session,turn)
            } else if !boot && sessions[source]?[session] != nil {
                sessions[source]?[session]?.lastSeen = date
            }
        case .cowork:
            if row["parent_tool_use_id"] as? String != nil { return }
            if !boot, type == "result", row["is_error"] as? Bool == true,
               (row["subtype"] as? String ?? "").hasPrefix("error"), sessions[source]?[session] != nil {
                failedTasks.insert(source)
            }
            if type == "result" || type == "error" || type == "interrupt" {
                stop(source,session)
            } else if type == "user" || type == "assistant" || (type == "system" && row["subtype"] as? String == "init") {
                start(source,session,nil,date)
            }
        case .gravity:
            let state = row["status"] as? String ?? ""
            if !boot, sessions[source]?[session] != nil,
               type == "ERROR_MESSAGE" || (type == "PLANNER_RESPONSE" && ["ERROR","FAILED"].contains(state)) {
                failedTasks.insert(source)
            }
            if ["ERROR_MESSAGE","CANCELED","CANCELLED","INTERRUPTED"].contains(type) ||
                ["ERROR","FAILED","CANCELLED","CANCELED","INTERRUPTED"].contains(state) {
                stop(source,session)
            } else if type == "PLANNER_RESPONSE" && state == "DONE" &&
                        (row["tool_calls"] as? [Any] ?? []).isEmpty && !(row["content"] as? String ?? "").isEmpty {
                stop(source,session)
            } else if type == "USER_INPUT" || type == "PLANNER_RESPONSE" {
                start(source,session,nil,date)
            } else if sessions[source]?[session] != nil {
                sessions[source]?[session]?.lastSeen = date
            }
        case .code: break
        }
    }
    private static let claudeClock: DateFormatter = {
        let d = DateFormatter()
        d.locale = Locale(identifier:"en_US_POSIX")
        d.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return d
    }()
}

// Read only the latest state. A missing or locked history database is harmless:
// the incremental session log is the normal source of lifecycle events.
private func latestTurn(base:URL, thread:String) -> (id:String,status:String)? {
    let path = base.appendingPathComponent("thread_history_1.sqlite").path
    var db: OpaquePointer?
    defer { if let db { sqlite3_close(db) } }
    guard sqlite3_open_v2(path,&db,SQLITE_OPEN_READONLY|SQLITE_OPEN_NOMUTEX,nil) == SQLITE_OK else {return nil}
    var stmt: OpaquePointer?
    defer { sqlite3_finalize(stmt) }
    let sql = "SELECT turn_id,status FROM thread_turns WHERE thread_id=? AND (root_turn_id IS NULL OR root_turn_id=turn_id) ORDER BY started_at DESC, rollout_ordinal DESC LIMIT 1"
    guard sqlite3_prepare_v2(db,sql,-1,&stmt,nil) == SQLITE_OK else { return nil }
    return thread.withCString { ptr in
        guard sqlite3_bind_text(stmt,1,ptr,-1,nil) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_ROW,
              let turn = sqlite3_column_text(stmt,0), let status = sqlite3_column_text(stmt,1) else { return nil }
        return (String(cString:turn), String(cString:status))
    }
}

// Track file positions only. Never persist transcripts, prompts or completion text.
// Desktop metadata is local even when the thread's rollout lives on an SSH host.
// Read only timestamps and unread IDs, never the prompt history or host credentials.
struct DesktopThread: Hashable {
    let host: String
    let id: String
    var source: Source {
        switch host {
        case "antigravity": return .gravity
        case "claude-chat","claude-code","claude-cowork": return .code
        default: return .codex
        }
    }
    // External log data can supply identifiers only, never a scheme, path or prompt.
    var deepLink: URL? {
        var url = URLComponents()
        if host == "claude-code" || host == "claude-cowork" {
            guard id.range(of:#"^local_[A-Za-z0-9-]{1,64}\z"#,options:.regularExpression) != nil else { return nil }
            url.scheme = "claude"
            if host == "claude-code" {
                url.host = "code"
                url.path = "/continue"
                url.queryItems = [URLQueryItem(name:"session",value:id)]
            } else {
                url.host = "claude.ai"
                url.path = "/cowork/" + id
            }
        } else {
            guard UUID(uuidString:id) != nil else { return nil }
            if host == "claude-chat" {
                url.scheme = "claude"
                url.host = "claude.ai"
                url.path = "/chat/" + id
            } else {
                guard host == "local" || remote else { return nil }
                url.scheme = "codex"
                url.host = "threads"
                url.path = "/" + id
                if remote {
                    guard host.utf8.count <= 512, host != "remote-ssh-",
                          host.rangeOfCharacter(from:.controlCharacters) == nil else { return nil }
                    url.queryItems = [URLQueryItem(name:"hostId",value:host)]
                }
            }
        }
        return url.url
    }
    var remote: Bool { host.hasPrefix("remote-ssh-") }
    var identity: String { host + "/" + id }
}

struct DesktopState {
    var activity: [DesktopThread:Int64] = [:]
    var unread = Set<DesktopThread>()
    static func load(_ file: URL) -> Self? {
        var handle: OpaquePointer?
        defer { if let handle { sqlite3_close(handle) } }
        guard sqlite3_open_v2(file.path,&handle,SQLITE_OPEN_READONLY|SQLITE_OPEN_NOMUTEX,nil) == SQLITE_OK else {return nil}
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let query = """
        SELECT key,value FROM settings
        WHERE (key='thread-user-activity-times-v1' AND scope LIKE 'electron-owner%')
           OR (scope='global' AND key='electron-thread-read-state-v1')
        """
        guard sqlite3_prepare_v2(handle,query,-1,&statement,nil) == SQLITE_OK else {return nil}
        var result = Self()
        var buckets: [String:Set<String>] = [:]
        var read = false
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            defer { status = sqlite3_step(statement) }
            guard let key = sqlite3_column_text(statement,0),let raw = sqlite3_column_text(statement,1),
                  let data = json(Data(bytes:raw,count:Int(sqlite3_column_bytes(statement,1)))) else { continue }
            if String(cString:key) == "thread-user-activity-times-v1" {
                read = true
                for (k,v) in data {
                    guard let pair = (try? JSONSerialization.jsonObject(with:Data(k.utf8))) as? [String],
                          pair.count == 2, UUID(uuidString:pair[1]) != nil,
                          let time = v as? NSNumber else {continue}
                    let thread = DesktopThread(host:pair[0],id:pair[1])
                    if thread.host == "local" || thread.remote {
                        result.activity[thread] = max(result.activity[thread,default:0],time.int64Value)
                    }
                }
            } else if let identities = data["unreadByIdentity"] as? Row {
                for case let groups as Row in identities.values {
                    for (host,list) in groups {
                        guard host.hasPrefix("remote-ssh-") || host.hasPrefix("local:"),
                              let ids = list as? [String] else {continue}
                        buckets[host,default:[]].formUnion(ids)
                    }
                }
            }
        }
        guard status == SQLITE_DONE, read else {return nil}
        for thread in result.activity.keys {
            if buckets.contains(where: { $0.key.hasPrefix(thread.host+":") && $0.value.contains(thread.id) }) {
                result.unread.insert(thread)
            }
        }
        return result
    }
}

// Merge events by timestamp, independent of log rotation and enumeration order.
struct RemoteSignal {
    var start:Date?
    var time = Date.distantPast
    var stopped = false
}

struct DesktopTracker {
    private(set) var previous: DesktopState?
    private(set) var visibleUnread = Set<DesktopThread>()
    private(set) var pending = [DesktopThread:Int64]()
    private(set) var unconfirmed = [DesktopThread:Int64]()
    private(set) var newLocalTurn = false
    private var expires = [DesktopThread:Date]()
    private var lastSignal = [DesktopThread:Date]()
    static let longSilence:TimeInterval = 3 * 3600
    private mutating func stop(_ thread:DesktopThread,at time:Date) {
        pending[thread] = nil
        unconfirmed[thread] = nil
        expires[thread] = nil
        lastSignal[thread] = time
    }
    mutating func accept(_ state:DesktopState, now:Date) -> [Hit] {
        defer { previous = state }
        newLocalTurn = false
        // Both local and SSH read states are already restricted to known
        // activity IDs. Restore dots without replaying completion events.
        visibleUnread = state.unread
        guard let previous else {
            // A recent send is not proof that the remote turn is still running.
            unconfirmed = state.activity.filter { thread, stamp in
                thread.remote && !state.unread.contains(thread) &&
                    abs(now.timeIntervalSince1970 - Double(stamp)/1000) < 1800
            }
            return []
        }
        unconfirmed = unconfirmed.filter { state.activity[$0.key] == $0.value }
        for thread in previous.unread.subtracting(state.unread) where thread.remote {
            lastSignal[thread] = now
        }
        for thread in pending.keys where state.activity[thread] == nil { stop(thread,at:now) }
        lastSignal = lastSignal.filter { state.activity[$0.key] != nil }
        var hits = [Hit]()
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        for (thread,stamp) in state.activity {
            guard stamp > previous.activity[thread,default:0],
                  abs(Double(nowMs)-Double(stamp)) < 120_000 else {continue}
            if thread.remote {
                pending[thread] = stamp
                expires[thread] = now.addingTimeInterval(1800)
                lastSignal[thread] = Date(timeIntervalSince1970:Double(stamp)/1000)
            }
            else { newLocalTurn = true }
        }
        for (thread,stamp) in pending.merging(unconfirmed,uniquingKeysWith:max) {
            if state.unread.contains(thread) && !previous.unread.contains(thread) {
                hits.append(Hit(source:.codex,key:"remote/\(thread.identity)/\(stamp)",session:thread.identity))
                visibleUnread.insert(thread)
                stop(thread,at:now)
            }
        }
        return hits
    }
    mutating func prune(_ now:Date) {
        for (thread,deadline) in expires where deadline <= now { stop(thread,at:deadline) }
        unconfirmed = unconfirmed.filter { now.timeIntervalSince1970 - Double($0.value)/1000 < 1800 }
    }

    // A send alone cannot restore a spinner. On restart require a matching
    // start/steer and subsequent work. During monitoring, new progress suffices.
    mutating func observe(_ signal:RemoteSignal, for thread:DesktopThread, since launch:Date, now:Date) {
        guard let stamp = previous?.activity[thread], !visibleUnread.contains(thread),
              signal.time > lastSignal[thread,default:.distantPast] else { return }
        let sent = Date(timeIntervalSince1970:Double(stamp)/1000)
        guard signal.time >= sent else { return }
        if signal.stopped {
            stop(thread,at:signal.time)
            return
        }
        let sustained = signal.time.timeIntervalSince(sent) >= 300
        if signal.time < launch {
            guard let start = signal.start, start >= sent.addingTimeInterval(-10),
                  start <= signal.time, sustained || now.timeIntervalSince(signal.time) < 120 else { return }
        }
        let deadline = signal.time.addingTimeInterval(sustained ? Self.longSilence : 1800)
        guard deadline > now else { return }
        lastSignal[thread] = signal.time
        expires[thread] = deadline
        pending[thread] = stamp
        unconfirmed[thread] = nil
    }
    mutating func clear() {
        pending.removeAll()
        unconfirmed.removeAll()
        expires.removeAll()
        lastSignal.removeAll()
    }
}

struct CodexNotices {
    var unread = Set<DesktopThread>()
    var completed = Set<DesktopThread>()
    var started = Set<DesktopThread>()
    var requests = Set<DesktopThread>()
    var activityTimes = [DesktopThread:Date]()
    var failedTasks = Set<Source>()
}

private struct Cursor {
    var inode: UInt64
    var end: UInt64
    var modified: Date
    var eligible: Bool?
    var thread: String?
    var fragment = Data()
    var skipping = false
    var anchor = Data()
}

// Claude Desktop Chat uses a different event stream from native Code hooks.
// Read the desktop's own LevelDB journals as files. Never open a database for
// writing, retain prompts, or access a browser profile.
// Claude Desktop stores its sidebar snapshot in a Chromium IndexedDB blob.
// Decode only locally, then retain just conversation IDs and status timestamps.
struct ClaudeSidebar {
    let root: URL
    private var previous: (URL,Date,Int)?
    private(set) var unread = Set<DesktopThread>()
    init(home:URL) {
        root = home.appendingPathComponent("Library/Application Support/Claude/IndexedDB/https_claude.ai_0.indexeddb.blob")
    }

    // Chromium's compressed serialized value starts with FF 11 02 and a raw
    // Snappy stream. Bound every read and the expanded size, including copies.
    static func unpack(_ input:Data) -> Data? {
        guard input.starts(with:[255,17,2]) else { return input }
        let src = [UInt8](input)
        var pos = 3
        func number(_ bytes:Int) -> Int? {
            guard pos+bytes <= src.count else { return nil }
            var x = 0
            for i in 0..<bytes { x |= Int(src[pos+i]) << (8*i) }
            pos += bytes
            return x
        }
        var size = 0, shift = 0
        while true {
            guard shift <= 28, let byte = number(1) else { return nil }
            size |= (byte & 127) << shift
            if byte < 128 { break }
            shift += 7
        }
        guard size > 0, size <= 16*1024*1024 else { return nil }
        var out = [UInt8]()
        out.reserveCapacity(size)
        while pos < src.count {
            guard let code = number(1) else { return nil }
            let tag = code & 3
            if tag == 0 {
                let k = code >> 2
                guard let n = k < 60 ? Optional(k) : number(k-59),
                      pos+n+1 <= src.count, out.count+n+1 <= size else { return nil }
                out.append(contentsOf:src[pos..<(pos+n+1)])
                pos += n+1
            } else {
                let n = tag == 1 ? 4+((code >> 2)&7) : 1+(code >> 2)
                guard let low = number(tag == 1 ? 1 : tag == 2 ? 2 : 4) else { return nil }
                let distance = low + (tag == 1 ? (code & 224)<<3 : 0)
                guard distance > 0, distance <= out.count, out.count+n <= size else { return nil }
                for _ in 0..<n { out.append(out[out.count-distance]) }
            }
        }
        return out.count == size ? Data(out) : nil
    }

    struct Status {
        var read = Date.distantPast
        var settled = Date.distantPast
        var started = Date.distantPast
        var archived = false
        var pending:Bool { !archived && settled > read }
    }
    static func parse(_ packed:Data) -> [DesktopThread:Status]? {
        guard let bytes = unpack(packed), bytes.prefix(48).range(of:Data("timestampN".utf8)) != nil else { return nil }
        let read = Data("\"\u{0c}last_read_at".utf8)
        let settled = Data("\"\u{0f}last_settled_at".utf8)
        let uuid = Data("\"\u{04}uuid\"$".utf8)
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        func date(_ i:inout Int) -> Date? {
            // V8 serializes a missing read or settled time as null on a new chat.
            if i < bytes.count, bytes[i] == 48 { i += 1; return .distantPast }
            guard i+2 <= bytes.count, bytes[i] == 34 else { return nil }
            let n = Int(bytes[i+1])
            i += 2
            guard n >= 20, n <= 40, i+n <= bytes.count else { return nil }
            let value = String(decoding:bytes[i..<i+n],as:UTF8.self)
            i += n
            return plain.date(from:value) ?? fractional.date(from:value)
        }
        let running = Data("\"\u{0b}live_status\"\u{07}running".utf8)
        let started = Data("\"\u{16}live_status_started_at".utf8)
        var states = [DesktopThread:Status]()
        var cursor = 0
        while cursor < bytes.count, let field = bytes.range(of:read,in:cursor..<bytes.count) {
            cursor = field.upperBound
            let flags = bytes[max(0,field.lowerBound-140)..<field.lowerBound]
            let isArchived = flags.range(of:Data("is_archivedT".utf8)) != nil
            guard isArchived || flags.range(of:Data("is_archivedF".utf8)) != nil else { continue }
            var pos = cursor
            guard let r = date(&pos), bytes[pos...].starts(with:settled) else { continue }
            pos += settled.count
            guard let s = date(&pos) else { continue }
            let end = min(pos+16384,bytes.count)
            guard let token = bytes.range(of:uuid,in:pos..<end), token.upperBound+36 <= end,
                  bytes.range(of:read,in:pos..<token.lowerBound) == nil else { continue }
            let id = String(decoding:bytes[token.upperBound..<(token.upperBound+36)],as:UTF8.self)
            guard UUID(uuidString:id) != nil else { continue }
            let thread = DesktopThread(host:"claude-chat",id:id)
            var state = states[thread] ?? Status()
            state.archived = state.archived || isArchived
            state.read = max(state.read,r)
            state.settled = max(state.settled,s)
            // Only accept an explicit running flag and its timestamp from this
            // conversation. An edit to updated_at alone is not a new turn.
            if let flag = bytes.range(of:running,in:pos..<token.lowerBound),
               bytes[flag.upperBound..<token.lowerBound].starts(with:started) {
                var index = flag.upperBound + started.count
                if let time = date(&index), index <= token.lowerBound { state.started = max(state.started,time) }
            }
            states[thread] = state
        }
        return states.isEmpty ? nil : states
    }

    static func shards(_ root:URL) -> [URL] {
        let fm = FileManager.default
        let stores = (try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)) ?? []
        return stores.filter { $0.hasDirectoryPath && Int($0.lastPathComponent) != nil }.flatMap { store in
            ((try? fm.contentsOfDirectory(at:store,includingPropertiesForKeys:nil)) ?? []).filter { $0.hasDirectoryPath }
        }
    }
    mutating func refresh() -> [DesktopThread:Status] {
        let fm = FileManager.default
        let dirs = Self.shards(root)
        var candidates = [(URL,Date,Int)]()
        for dir in dirs where dir.hasDirectoryPath {
            for path in (try? fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil)) ?? [] {
                guard let attr = try? fm.attributesOfItem(atPath:path.path),
                      attr[.type] as? FileAttributeType == .typeRegular,
                      let stamp = attr[.modificationDate] as? Date, let size = attr[.size] as? Int,
                      size > 0, size <= 8*1024*1024 else { continue }
                candidates.append((path,stamp,size))
            }
        }
        for item in candidates.sorted(by:{ $0.1 > $1.1 }) {
            if let previous, item == previous { break }
            guard let data = try? Data(contentsOf:item.0,options:.mappedIfSafe),
                  let next = Self.parse(data) else { continue }
            // A partial sidebar snapshot says nothing about omitted conversations.
            for (thread,state) in next {
                if state.pending { unread.insert(thread) } else { unread.remove(thread) }
            }
            previous = item
            return next
        }
        return [:]
    }
}

private struct ClaudeChat {
    private let storage: URL
    let roots: [URL]
    private var cursors: [URL:(inode:UInt64,end:Int,modified:Date)] = [:]
    private var baseline: Date?
    private var drafts = [String:Date]()
    private var provisional = [String:Date]()
    private var active = [String:Date]()
    private var sidebarActive = [String:Date]()
    private var ended = [String:Date]()
    private var snapshots = [String:(count:Int, updated:Date)]()
    private var inferred = [String:Date]()
    private var starts = Set<String>()
    mutating func takeStarts() -> Set<DesktopThread> {
        defer { starts.removeAll() }
        return Set(starts.map { DesktopThread(host:"claude-chat",id:$0) })
    }
    // Multiple channels can confirm one send. Clear the previous turn's
    // duplicate window only for this conversation, even for a batched reply.
    private mutating func beginTurn(_ id:String) {
        starts.insert(id)
        inferred[id] = nil
    }
    private var latest = [String:Date]()
    private var seen = [String:Date]()
    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        return f
    }()
    init(home:URL) {
        let base = home.appendingPathComponent("Library/Application Support/Claude")
        storage = base.appendingPathComponent("Local Storage/leveldb")
        roots = [base.appendingPathComponent("IndexedDB/https_claude.ai_0.indexeddb.leveldb"),storage]
    }
    var running: Int { Set(active.keys).union(provisional.keys).union(sidebarActive.keys).count }
    mutating func clear() {
        active.removeAll(); provisional.removeAll(); drafts.removeAll(); snapshots.removeAll()
        sidebarActive.removeAll(); starts.removeAll()
    }

    // The event queue can rotate while a long answer is streaming. Restore
    // explicit sidebar activity on launch without replaying any old alerts.
    mutating func reconcile(_ updates:[DesktopThread:ClaudeSidebar.Status], now:Date) {
        sidebarActive = sidebarActive.filter { now.timeIntervalSince($0.value) < Activity.silenceLimit }
        ended = ended.filter { now.timeIntervalSince($0.value) < Activity.silenceLimit }
        for (thread,state) in updates {
            let id = thread.id
            if state.archived {
                sidebarActive[id] = nil
                active[id] = nil
                provisional[id] = nil
                continue
            }
            let last = max(state.settled,ended[id] ?? .distantPast)
            if let time = active[id], time <= last { active[id] = nil }
            if let time = provisional[id], time <= last { provisional[id] = nil }
            if let time = sidebarActive[id], time <= last { sidebarActive[id] = nil }
            guard state.started > last, state.started <= now.addingTimeInterval(2),
                  now.timeIntervalSince(state.started) < Activity.silenceLimit else { continue }
            if state.started > (sidebarActive[id] ?? .distantPast),
               active[id] == nil && provisional[id] == nil { beginTurn(id) }
            sidebarActive[id] = state.started
        }
    }

    // A short response can be batched with its send event. An existing chat
    // invalidates BOTH the draft and the cached conversation when submitting.
    // A draft edit or deletion alone is never enough to indicate a send.
    private mutating func observeChatKeys(_ data:Data, after:Int, now:Date) {
        let draft = Data([0,0x70,0,6,1,1,1,0x35]) + "store:chat-draft:".data(using:.utf16BigEndian)!
        let invalidate = Data([0,0x4e,0,1,2,1,1,0x24])
        for key in [draft,invalidate] {
            var pos = max(0,after-128)
            while pos < data.count, let range = data.range(of:key,in:pos..<data.count) {
                pos = range.upperBound
                guard pos+72 <= data.count, pos+72 > after,
                      let id = String(data:data[pos..<pos+72],encoding:.utf16BigEndian),
                      UUID(uuidString:id) != nil else { continue }
                if key == draft { drafts[id] = now }
                else if drafts.removeValue(forKey:id) != nil && active[id] == nil {
                    beginTurn(id)
                    provisional[id] = now
                }
            }
        }
    }

    // LevelDB records may span multiple 32 KiB blocks and may be partially
    // written. Only decode the specific Claude event queue in complete records.
    private static func batches(_ bytes:Data, after:Int) -> [Data] {
        let block = 32768
        var pos = 0, chunks: Data?
        var result = [Data]()
        let queue = Data([1,39]) + Data("_https://claude.ai\u{0}\u{1}antalytics_queue_v1".utf8)
        while pos+7 <= bytes.count {
            let remaining = block-pos%block
            if remaining < 7 { pos += remaining; continue }
            let n = Int(bytes[pos+4]) + (Int(bytes[pos+5])<<8)
            let tag = bytes[pos+6]
            if tag == 0 || n+7 > remaining { pos += remaining; continue }
            let end = pos+7+n
            guard end <= bytes.count else { break }
            let payload = bytes[(pos+7)..<end]
            pos = end
            if tag == 1 || tag == 2 { chunks = Data(payload) }
            else if tag == 3 || tag == 4 { chunks?.append(payload) }
            else { chunks = nil }
            guard tag == 1 || tag == 4, let batch = chunks else { continue }
            chunks = nil
            guard end > after, let field = batch.range(of:queue) else { continue }
            var index = field.upperBound, length = 0, shift = 0
            while index < batch.count && shift <= 28 {
                let part = Int(batch[index]); index += 1
                length |= (part & 127) << shift
                if part < 128 { break }
                shift += 7
            }
            guard length > 1, index+length <= batch.count else { continue }
            let value = batch[(index+1)..<(index+length)]
            if batch[index] == 1 { result.append(Data(value)) }
            else if batch[index] == 0, let s = String(data:value,encoding:.utf16LittleEndian) {
                result.append(Data(s.utf8))
            }
        }
        return result
    }

    private struct Event {
        let name: String, id: String, session: String, time: Date, reason: String
    }
    // Desktop Chat saves a compact metadata row when the finished conversation
    // is cached again. Only accept growth after a send for that exact chat.
    private mutating func metadata(_ data:Data, after:Int, now:Date) -> [Event] {
        guard !active.isEmpty || !provisional.isEmpty || !sidebarActive.isEmpty else { return [] }
        let marker = Data("\"\u{0c}messageCountI".utf8)
        let updated = Data("\"\u{15}conversationUpdatedAtN".utf8)
        let key = Data("\"\u{10}conversationUuid\"$".utf8)
        var pos = max(0,after-128)
        var rows = [Event]()
        while pos < data.count, let found = data.range(of:marker,in:pos..<data.count) {
            pos = found.upperBound
            var raw = 0, shift = 0
            while pos < data.count && shift < 32 {
                let b = Int(data[pos]); pos += 1
                raw |= (b & 127) << shift
                if b < 128 { break }
                shift += 7
            }
            guard raw & 1 == 0, data[pos...].starts(with:updated) else { continue }
            let offset = pos + updated.count, start = offset + 8 + key.count
            guard start+36 <= data.count, start+36 > after,
                  data[(offset+8)...].starts(with:key),
                  let id = String(data:data[start..<start+36],encoding:.utf8),
                  let since = provisional[id] ?? active[id] ?? sidebarActive[id] else { continue }
            let ms = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset:offset,as:Double.self) }
            guard ms.isFinite && ms > 0 && ms <= (now.timeIntervalSince1970+2)*1000 else { continue }
            let time = Date(timeIntervalSince1970:ms/1000)
            let count = raw >> 1
            guard let before = snapshots[id] else {
                snapshots[id] = (count,time)
                continue
            }
            guard count >= before.count+2, time > before.updated, time >= since.addingTimeInterval(-3) else { continue }
            rows.append(Event(name:"cache",id:"cache/\(id)/\(ms)",session:id,time:time,reason:"end_turn"))
        }
        return rows
    }
    private func events(_ data:Data, after:Int) -> [Event] {
        var results = [Event]()
        for batch in Self.batches(data,after:after) {
            guard batch.range(of:Data("claudeai.message.".utf8)) != nil,
                  let rows = try? JSONSerialization.jsonObject(with:batch) as? [Row] else { continue }
            for row in rows {
                guard let name = row["eventName"] as? String,
                      ["claudeai.message.sent","claudeai.message.first_text","claudeai.message.perceived_ttft","claudeai.message.perceived_ttlt"].contains(name),
                      let id = row["eventId"] as? String, UUID(uuidString:id) != nil,
                      let stamp = row["eventTimestamp"] as? String, let time = iso.date(from:stamp),
                      let props = row["properties"] as? Row,
                      let session = props["conversation_uuid"] as? String, UUID(uuidString:session) != nil else { continue }
                results.append(Event(name:name,id:id,session:session,time:time,reason:props["stop_reason"] as? String ?? ""))
            }
        }
        return results
    }
    mutating func scan(now:Date) -> [Hit] {
        let fm = FileManager.default
        drafts = drafts.filter { now.timeIntervalSince($0.value) < 6 }
        provisional = provisional.filter { now.timeIntervalSince($0.value) < 45 }
        active = active.filter { now.timeIntervalSince($0.value) < 1800 }
        inferred = inferred.filter { now.timeIntervalSince($0.value) < 180 }
        snapshots = snapshots.filter { active[$0.key] != nil || provisional[$0.key] != nil || sidebarActive[$0.key] != nil }
        latest = latest.filter { now.timeIntervalSince($0.value) < 1800 }
        seen = seen.filter { now.timeIntervalSince($0.value) < 1800 }
        var rows = [Event]()
        for root in roots {
            let files = (try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)) ?? []
            for path in files where path.pathExtension == "log" && path.deletingPathExtension().lastPathComponent.allSatisfy({ $0.isNumber }) {
                guard let attrs = try? fm.attributesOfItem(atPath:path.path),
                      attrs[.type] as? FileAttributeType == .typeRegular,
                      let size = attrs[.size] as? Int, let inode = attrs[.systemFileNumber] as? UInt64,
                      let modified = attrs[.modificationDate] as? Date else { continue }
                var offset = 0
                if let old = cursors[path], old.inode == inode, old.end <= size {
                    if old.modified == modified && old.end == size { continue }
                    if old.end < size { offset = old.end }
                }
                let isQueue = root == storage
                if baseline == nil && !isQueue { cursors[path] = (inode,size,modified); continue }
                // Include preceding blocks so a split queue can be reassembled.
                let start = isQueue ? max(0,(offset/32768-8)*32768) : max(0,offset-128)
                let lower = max(start,max(0,(size/32768-64)*32768))
                guard let handle = try? FileHandle(forReadingFrom:path) else { continue }
                defer { try? handle.close() }
                do {
                    try handle.seek(toOffset:UInt64(lower))
                    let data = try handle.read(upToCount:size-lower) ?? Data()
                    if isQueue { rows += events(data,after:max(0,offset-lower)) }
                    else {
                        let after = max(0,offset-lower)
                        observeChatKeys(data,after:after,now:now)
                        rows += metadata(data,after:after,now:now)
                    }
                    cursors[path] = (inode,lower+data.count,modified)
                } catch { continue }
            }
        }
        return consume(rows,now:now)
    }
    private mutating func consume(_ rows:[Event], now:Date) -> [Hit] {
        var hits = [Hit]()
        for event in rows.sorted(by:{ $0.time < $1.time }) {
            let id = event.session
            guard seen[event.id] == nil, event.time >= latest[id,default:.distantPast],
                  now.timeIntervalSince(event.time) < 1800, event.time <= now.addingTimeInterval(2) else { continue }
            seen[event.id] = event.time
            if let time = inferred[id], event.name.hasSuffix(".perceived_ttlt"),
               abs(time.timeIntervalSince(event.time)) < 3 { continue }
            latest[id] = event.time
            if let since = provisional[id], event.time >= since.addingTimeInterval(-2) { provisional[id] = nil }
            if event.name == "cache" || event.name.hasSuffix(".perceived_ttlt") {
                if event.name == "cache" {
                    guard snapshots[id] != nil else { continue }
                    inferred[id] = event.time
                    provisional[id] = nil
                }
                snapshots[id] = nil
                ended[id] = event.time
                if let time = sidebarActive[id], time <= event.time { sidebarActive[id] = nil }
                active[id] = nil
                if let baseline, event.time >= baseline, now.timeIntervalSince(event.time) < 120,
                   ["end_turn","max_tokens","stop_sequence"].contains(event.reason) {
                    hits.append(Hit(source:.code,key:"chat/"+event.id,session:id))
                }
            } else if event.time >= (baseline ?? now).addingTimeInterval(-45) {
                if let baseline, event.time >= baseline,
                   event.name.hasSuffix(".sent") || (active[id] == nil && sidebarActive[id] == nil) {
                    beginTurn(id)
                }
                active[id] = event.time
            }
        }
        baseline = baseline ?? now
        if cursors.count > 16 { cursors = cursors.filter { FileManager.default.fileExists(atPath:$0.key.path) } }
        return hits
    }
}

// The reply timestamp inside the JSON is its start. Use the write time of
// the final response and compare it with the view time of this conversation.
// The standalone app can remain RUNNING throughout a permission prompt.
// Read only the waiting-step flags from its local summary. A tool call alone
// (including one requesting wider permissions) does not imply a prompt.
private struct GravityApprovals {
    private(set) var waiting = Set<String>()
    private var stamps = [Date]()
    private var failedAt: Date?
    private var retryAt = Date.distantPast

    // CascadeTrajectorySummary.waiting_steps (8) -> step (1) -> status (4).
    // Walk field boundaries so a matching byte sequence in tool data is ignored.
    private static func hasWait(_ data: Data, depth: Int = 0) -> Bool {
        var i = data.startIndex
        func varint() -> Int? {
            var value = 0
            for shift in stride(from:0, through:63, by:7) {
                guard i < data.endIndex else { return nil }
                let byte = data[i]
                i += 1
                if shift == 63 && byte > 1 { return nil }
                value |= Int(byte & 127) << shift
                if byte < 128 { return value }
            }
            return nil
        }
        while i < data.endIndex {
            guard let key = varint(), key >= 8 else { return false }
            let field = key >> 3
            switch key & 7 {
            case 0:
                guard let value = varint() else { return false }
                if depth == 2 && field == 4 && value == 9 { return true } // CORTEX_STEP_STATUS_WAITING
            case 1, 5:
                i += key & 7 == 1 ? 8 : 4
            case 2:
                guard let size = varint(), size >= 0, size <= data.endIndex - i else { return false }
                if ((depth == 0 && field == 8) || (depth == 1 && field == 1)),
                   hasWait(data[i..<(i+size)],depth:depth+1) { return true }
                i += size
            default: return false
            }
        }
        return false
    }
    private static func load(_ path:String) -> (running:Set<String>, waiting:Set<String>)? {
        var db: OpaquePointer?
        defer { if let db { sqlite3_close(db) } }
        guard sqlite3_open_v2(path,&db,SQLITE_OPEN_READONLY|SQLITE_OPEN_NOMUTEX,nil) == SQLITE_OK else { return nil }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = """
            SELECT conversation_id, raw_summary FROM conversation_summaries
            WHERE status = 'CASCADE_RUN_STATUS_RUNNING' AND killed = 0
            """
        guard sqlite3_prepare_v2(db,sql,-1,&stmt,nil) == SQLITE_OK else { return nil }
        var running = Set<String>(), waiting = Set<String>()
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_DONE: return (running,waiting)
            case SQLITE_ROW:
                guard let id = sqlite3_column_text(stmt,0) else { continue }
                let session = String(cString:id)
                running.insert(session)
                let n = Int(sqlite3_column_bytes(stmt,1))
                guard n > 0, n <= 8*1024*1024, let bytes = sqlite3_column_blob(stmt,1) else { continue }
                if hasWait(Data(bytes:bytes,count:n)) { waiting.insert(session) }
            default: return nil
            }
        }
    }
    mutating func clear() { waiting.removeAll() }

    mutating func refresh(_ path:String, now:Date, activity:inout Activity) -> Bool {
        let dates = [path,path+"-wal"].map {
            (try? FileManager.default.attributesOfItem(atPath:$0)[.modificationDate] as? Date) ?? .distantPast
        }
        guard stamps != dates || (failedAt != nil && now >= retryAt) else { return false }
        stamps = dates
        let old = waiting
        guard dates[0] != .distantPast, let state = Self.load(path) else {
            // Keep an existing alert across a short write lock, retry even if
            // unlocking the database does not change either file timestamp.
            let since = failedAt ?? now
            if now.timeIntervalSince(since) >= 10 { clear() }
            failedAt = dates[0] == .distantPast && waiting.isEmpty ? nil : since
            retryAt = now.addingTimeInterval(waiting.isEmpty ? 3 : 0.35)
            return old != waiting
        }
        failedAt = nil
        waiting = state.waiting
        for id in old.subtracting(waiting) {
            if state.running.contains(id) { activity.start(.gravity,id,nil,now) }
            else { activity.stop(.gravity,id) }
        }
        return waiting != old
    }
}

private struct GravityInbox {
    private static let viewed = try! NSRegularExpression(pattern:
        #"last_user_view_time\s*:\s*\{\s*seconds\s*:\s*(\d+)(?:\s+nanos\s*:\s*(\d+))?\s*\}"#)
    private var replies = [String:(key:String, end:Date)]()
    private(set) var unread = Set<DesktopThread>()

    mutating func observe(_ row:Data, hit:Hit?, session:String, modified:Date, live:Bool) {
        let thread = DesktopThread(host:"antigravity",id:session)
        if let hit {
            guard replies[session]?.key != hit.key else { return }
            replies[session] = (hit.key,modified)
            if live { unread.insert(thread) }
        } else if let type = json(row)?["type"] as? String,
                  ["USER_INPUT","PLANNER_RESPONSE","ERROR_MESSAGE","CANCELLED","CANCELED","INTERRUPTED"].contains(type) {
            replies[session] = nil
            unread.remove(thread)
        }
    }

    mutating func refresh(_ root:URL) {
        for (id,reply) in replies {
            let file = root.appendingPathComponent(id + ".pbtxt")
            guard let text = try? String(contentsOf:file,encoding:.utf8) else { continue }
            let thread = DesktopThread(host:"antigravity",id:id)
            // Missing or partially rewritten annotations are not a read receipt.
            if text.range(of:#"(?:^|\s)archived\s*:\s*true\b"#,options:.regularExpression) != nil {
                unread.remove(thread)
                continue
            }
            guard let match = Self.viewed.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)),
                  let r = Range(match.range(at:1),in:text), let seconds = Double(text[r]) else { continue }
            let nanos = Range(match.range(at:2),in:text).flatMap { Double(text[$0]) } ?? 0
            if seconds + nanos / 1e9 < reply.end.timeIntervalSince1970 { unread.insert(thread) }
            else { unread.remove(thread) }
        }
    }
}

final class Scanner {
    private var gravity = GravityInbox()
    private var freshStarts = Set<DesktopThread>()
    var annotationRoot: URL { root(.gravity).deletingLastPathComponent().appendingPathComponent("annotations") }
    private var chat: ClaudeChat
    private var sidebar: ClaudeSidebar
    var chatRoots: [URL] { chat.roots + [sidebar.root] }
    private let home: URL
    private let fm = FileManager.default
    private var cursors: [String: Cursor] = [:]
    private var recent: [String: Date] = [:]
    private var claude: [String: (Source, Date)] = [:]
    private var started: Date?
    private var activity = Activity()
    private var desktop = DesktopTracker()
    private var fingerprint: [Date] = []
    private var approvals = GravityApprovals()
    var waiting: [Source:Int] {
        var result = activity.waiting
        if !approvals.waiting.isEmpty { result[.gravity] = approvals.waiting.count }
        return result
    }
    @discardableResult func pollGravity() -> Bool {
        guard !paused.contains(.gravity) else { return false }
        let file = root(.gravity).deletingLastPathComponent().appendingPathComponent("conversation_summaries.db")
        return approvals.refresh(file.path,now:clock(),activity:&activity)
    }
    func notices(_ hits:[Hit]) -> (feed:[Source], codex:CodexNotices) {
        var feed = [Source]()
        var codex = CodexNotices(unread:desktop.visibleUnread.union(sidebar.unread).union(gravity.unread))
        for (session,task) in activity.sessions[.codex] ?? [:] where !task.questions.isEmpty {
            if let id = threads[session] {
                let thread = DesktopThread(host:"local",id:id)
                codex.requests.insert(thread)
                codex.activityTimes[thread] = task.lastSeen
            }
        }
        for id in approvals.waiting { codex.requests.insert(DesktopThread(host:"antigravity",id:id)) }
        for thread in codex.unread {
            if let time = desktop.previous?.activity[thread] {
                codex.activityTimes[thread] = Date(timeIntervalSince1970:Double(time)/1000)
            }
        }
        codex.failedTasks = activity.failedTasks
        activity.failedTasks.removeAll()
        codex.started = freshStarts.union(chat.takeStarts())
        freshStarts.removeAll()
        for hit in hits {
            if hit.source == .gravity {
                // A view may have arrived in the same scan. Never start an 8s timer.
                let thread = DesktopThread(host:"antigravity",id:hit.session)
                if gravity.unread.contains(thread) { codex.completed.insert(thread) }
            } else if hit.source == .code && hit.key.hasPrefix("chat/") {
                codex.completed.insert(DesktopThread(host:"claude-chat",id:hit.session))
            } else if hit.source == .code || hit.source == .cowork {
                let host = hit.source == .code ? "claude-code" : "claude-cowork"
                codex.completed.insert(DesktopThread(host:host,id:hit.session))
            } else if hit.source == .codex, let id = threads[hit.session] {
                codex.completed.insert(DesktopThread(host:"local",id:id))
            } else if hit.source == .codex, let remote = desktop.visibleUnread.first(where: { $0.identity == hit.session }) {
                codex.completed.insert(remote)
            } else {
                feed.append(hit.source)
            }
        }
        return (feed,codex)
    }
    var running: [Source:Int] {
        // Count conversations doing work. A prompt may coexist with other
        // busy conversations, or arrive without a matching activity record.
        let sessions = activity.sessions
        let local = sessions[.codex] ?? [:]
        let waiting = Set(local.compactMap { key, task in
            task.questions.isEmpty ? nil : (threads[key] ?? key)
        })
        let localCount = Set(local.keys.map { threads[$0] ?? $0 }).subtracting(waiting).count
        // Cowork can be reported by both its audit log and the Code hook.
        let cowork = sessions[.cowork] ?? [:]
        let code = (sessions[.code] ?? [:]).keys.filter { cowork[$0] == nil }.count
        let gravity = (sessions[.gravity] ?? [:]).keys.filter { !approvals.waiting.contains($0) }.count
        let counts:[Source:Int] = [.codex:localCount + desktop.pending.count,
                                   .code:code + chat.running, .cowork:cowork.count, .gravity:gravity]
        return counts.filter { $0.value > 0 }
    }
    private var globalFile: URL { codexDirectory.appendingPathComponent(".codex-global-state.sqlite") }
    func pollDesktop(force:Bool = false) -> (hits:[Hit],local:Bool)? {
        let now = clock()
        guard !paused.contains(.codex) else { return nil }
        let before = desktop.pending.count
        desktop.prune(now)
        let times = [globalFile.path,globalFile.path+"-wal"].map {
            (try? fm.attributesOfItem(atPath:$0)[.modificationDate] as? Date) ?? .distantPast
        }
        guard force || times != fingerprint else { return before == desktop.pending.count ? nil : ([],false) }
        guard times[0] != .distantPast, let latest = DesktopState.load(globalFile) else {return nil}
        fingerprint = times
        let hits = desktop.accept(latest,now:now)
        return (hits,desktop.newLocalTurn)
    }
    private var threads: [String:String] = [:]
    private var lastCheck = Date.distantPast
    private var progressBaseline:Date?
    private var lastProgressCheck = Date.distantPast
    private var logVersions = [URL:Date]()
    // A bounded history scan restores long SSH turns, then only changed tails
    // are inspected. Keep timestamps and known thread IDs, never message text.
    private func recoverRemoteProgress(_ now:Date) {
        guard let state = desktop.previous, now.timeIntervalSince(lastProgressCheck) >= 1 else { return }
        let initial = progressBaseline == nil
        let baseline = progressBaseline ?? now
        progressBaseline = baseline
        lastProgressCheck = now
        let remote = state.activity.keys.filter { $0.remote && !state.unread.contains($0) }
        guard !remote.isEmpty else { return }
        let byID = Dictionary(grouping:remote,by: \.id)
        let base = home.appendingPathComponent("Library/Logs/com.openai.codex")
        let date = DateFormatter()
        date.locale = Locale(identifier:"en_US_POSIX")
        date.dateFormat = "yyyy/MM/dd"
        let stamp = ISO8601DateFormatter()
        stamp.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        let marker = Data(" info [host-app-server-manager] Reasoning summary item completed ".utf8)
        let routed = Data(" info [AppServerConnection] response_routed ".utf8)
        let key = Data(" threadId=".utf8)
        let conversation = Data(" conversationId=".utf8)
        let success = Data(" errorCode=null ".utf8)
        let starts = ["turn/start","turn/steer"].map { Data(" method=\($0) ".utf8) }
        let stops = ["turn/interrupt","thread/readState/update"].map { Data(" method=\($0) ".utf8) }
        let cutoff = initial ? now.addingTimeInterval(-86400) : baseline
        let days = Set([date.string(from:now),date.string(from:now.addingTimeInterval(-86400))])
        var signals = [DesktopThread:RemoteSignal]()
        var budget = initial ? 16 * 1024 * 1024 : 1024 * 1024
        var files = [(URL,Date)]()
        for day in days {
            for file in children(base.appendingPathComponent(day)) where file.lastPathComponent.hasPrefix("codex-desktop-") && file.pathExtension == "log" {
                guard let modified = try? file.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate,
                      modified >= cutoff, logVersions[file] != modified else { continue }
                files.append((file,modified))
            }
        }
        for (file,modified) in files.sorted(by:{ $0.1 > $1.1 }) {
            guard budget > 0, let handle = try? FileHandle(forReadingFrom:file) else { continue }
            defer { try? handle.close() }
            do {
                let end = try handle.seekToEnd()
                let limit = min(budget,initial ? 8 * 1024 * 1024 : 128 * 1024)
                try handle.seek(toOffset:end > limit ? end-UInt64(limit) : 0)
                let data = try handle.read(upToCount:limit) ?? Data()
                budget -= data.count
                logVersions[file] = modified
                for line in data.split(separator:10) {
                    let event = line.dropFirst(24)
                    let progress = event.starts(with:marker)
                    guard progress || (event.starts(with:routed) && line.range(of:success) != nil),
                          let field = line.range(of:progress ? key : conversation,options:.backwards) else { continue }
                    let id = String(decoding:line[field.upperBound...].prefix(36),as:UTF8.self)
                    guard let candidates = byID[id], candidates.count == 1, let thread = candidates.first,
                          let when = stamp.date(from:String(decoding:line.prefix(24),as:UTF8.self)),
                          when >= cutoff, when <= now else { continue }
                    if !progress && starts.contains(where:{ line.range(of:$0) != nil }) {
                        signals[thread,default:RemoteSignal()].start = max(signals[thread]?.start ?? .distantPast,when)
                    } else if progress || stops.contains(where:{ line.range(of:$0) != nil }) {
                        var signal = signals[thread] ?? RemoteSignal()
                        if when > signal.time || (when == signal.time && !progress) {
                            signal.time = when
                            signal.stopped = !progress
                            signals[thread] = signal
                        }
                    }
                }
            } catch { continue }
        }
        for (thread,signal) in signals {
            desktop.observe(signal,for:thread,since:baseline,now:now)
        }
    }
    private let clock: () -> Date
    private let maxRow = 16 * 1024 * 1024
    private(set) var counts = [Source: Int]()
    private(set) var failures = Set<Source>()
    private let codexDirectory: URL
    init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
         environment:[String:String]? = nil, clock: @escaping () -> Date = Date.init) {
        self.home = home
        self.clock = clock
        chat = ClaudeChat(home:home)
        sidebar = ClaudeSidebar(home:home)
        let env = environment ?? (home == FileManager.default.homeDirectoryForCurrentUser ? ProcessInfo.processInfo.environment : [:])
        if let custom = env["CODEX_HOME"], custom.hasPrefix("/") && custom != "/" {
            codexDirectory = URL(fileURLWithPath:custom,isDirectory:true).standardizedFileURL
        } else { codexDirectory = home.appendingPathComponent(".codex") }
    }
    func root(_ s: Source) -> URL {
        s == .codex ? codexDirectory.appendingPathComponent("sessions") : home.appendingPathComponent(s.path)
    }
    // Inspect only the same locations the watcher can actually read.
    func matchFiles(_ app:Source) -> [URL] {
        var candidates:[URL]
        switch app.display {
        case .codex: candidates = [globalFile] + paths(.codex)
        case .code,.cowork:
            candidates = paths(.code) + paths(.cowork)
            candidates += chat.roots.flatMap(children).filter { $0.pathExtension == "log" }
            candidates += ClaudeSidebar.shards(sidebar.root).flatMap(children)
        case .gravity: candidates = paths(.gravity)
        }
        return candidates.filter { file in
            guard let attr = try? fm.attributesOfItem(atPath:file.path),
                  attr[.type] as? FileAttributeType == .typeRegular, (attr[.size] as? Int ?? 0) > 0 else { return false }
            return true
        }
    }
    private func children(_ base: URL) -> [URL] {
        (try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: [.isDirectoryKey],
                                     options: [.skipsHiddenFiles])) ?? []
    }
    private func dirs(_ base: URL) -> [URL] {
        children(base).filter { $0.hasDirectoryPath }
    }
    private func paths(_ source: Source) -> [URL] {
        let base = root(source)
        switch source {
        case .code: return [base.appendingPathComponent("main.log")]
        case .cowork:
            return dirs(base).filter { $0.lastPathComponent != "skills-plugin" }.flatMap(dirs).flatMap(dirs)
                .filter { $0.lastPathComponent.hasPrefix("local_") }.map { $0.appendingPathComponent("audit.jsonl") }
        case .gravity:
            return dirs(base).map { $0.appendingPathComponent(".system_generated/logs/transcript_full.jsonl") }
        case .codex:
            return dirs(base).flatMap(dirs).flatMap(dirs).flatMap(children)
                .filter { $0.pathExtension == "jsonl" && $0.lastPathComponent.hasPrefix("rollout-") }
        }
    }

    private var paused = Set<Source>()
    private var restore = Set<Source>()
    var enabledSources:Set<Source> { Set(Source.allCases).subtracting(paused) }
    var watchPaths:[String] {
        var paths = enabledSources.map { root($0).path }
        if !paused.contains(.code) { paths += chatRoots.map { $0.path } }
        if !paused.contains(.gravity) { paths.append(annotationRoot.path) }
        return paths
    }

    // Called only on the scanner queue. Drop per-app cursors when disabled so
    // resuming starts from a snapshot instead of replaying a backlog of events.
    func setPaused(_ apps:Set<Source>) {
        let next = Set(Source.allCases.filter { apps.contains($0.display) })
        let newlyPaused = next.subtracting(paused)
        restore.formUnion(paused.subtracting(next))
        paused = next
        clearActivity(Array(newlyPaused))
        for source in newlyPaused {
            let prefix = root(source).path + "/"
            cursors = cursors.filter { !$0.key.hasPrefix(prefix) }
            counts[source] = nil
            failures.remove(source)
        }
        if newlyPaused.contains(.codex) {
            desktop = DesktopTracker()
            fingerprint = []
            threads.removeAll()
            freshStarts.removeAll()
            logVersions.removeAll()
            progressBaseline = nil
            lastProgressCheck = .distantPast
        }
        if newlyPaused.contains(.code) {
            chat = ClaudeChat(home:home)
            sidebar = ClaudeSidebar(home:home)
            claude.removeAll()
        }
        if newlyPaused.contains(.gravity) { gravity = GravityInbox(); approvals = GravityApprovals() }
    }

    func clearActivity(_ sources:[Source]) {
        activity.failedTasks.subtract(sources)
        for s in sources { activity.sessions[s] = nil }
        if sources.contains(.codex) {
            desktop.clear()
            progressBaseline = clock()
        }
        if sources.contains(.code) { chat.clear() }
        if sources.contains(.gravity) { approvals.clear() }
    }
    func scan(_ sources: Set<Source> = Set(Source.allCases)) -> [Hit] {
        let sources = sources.subtracting(paused)
        guard !sources.isEmpty else { return [] }
        defer { restore.subtract(sources) }
        let now = clock()
        if sources.contains(.codex) { recoverRemoteProgress(now) }
        activity.expire(at:now)
        recent = recent.filter { now.timeIntervalSince($0.value) < 3600 }
        claude = claude.filter { now.timeIntervalSince($0.value.1) < 12 }
        var hits = [Hit]()
        // Prefer the more specific audit record when both logs are updated at once.
        for source in [Source.cowork, .code, .codex, .gravity] where sources.contains(source) {
            failures.remove(source)
            counts[source] = 0
            let base = root(source)
            if fm.fileExists(atPath: base.path) && !fm.isReadableFile(atPath: base.path) { failures.insert(source) }
            for path in paths(source) {
                guard let attrs = try? fm.attributesOfItem(atPath: path.path),
                      attrs[.type] as? FileAttributeType == .typeRegular,
                      let size = attrs[.size] as? UInt64, let inode = attrs[.systemFileNumber] as? UInt64,
                      let modified = attrs[.modificationDate] as? Date else { continue }
                counts[source, default: 0] += 1
                let old = cursors[path.path]
                if old?.end == size && old?.modified == modified && old?.inode == inode { continue }
                var cursor = old ?? Cursor(inode: inode, end: 0, modified: modified)
                let first = started == nil || restore.contains(source) || (old == nil && modified < started!)
                let session: String
                switch source {
                case .gravity: session = path.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
                case .cowork: session = path.deletingLastPathComponent().lastPathComponent
                default: session = path.lastPathComponent
                }
                do {
                    let handle = try FileHandle(forReadingFrom: path)
                    defer { try? handle.close() }
                    let antigravity = source == .gravity
                    var rewritten = cursor.inode != inode || size < cursor.end
                    if !rewritten && !cursor.anchor.isEmpty {
                        try handle.seek(toOffset: cursor.end - UInt64(cursor.anchor.count))
                        rewritten = try handle.read(upToCount: cursor.anchor.count) != cursor.anchor
                    }
                    if rewritten { cursor = Cursor(inode: inode, end: 0, modified: modified) }
                    if source == .codex && cursor.eligible == nil && size > 0 {
                        try handle.seek(toOffset: 0)
                        let head = try handle.read(upToCount: 1024 * 1024) ?? Data()
                        if let eol = head.firstIndex(of: 10), let meta = json(head[..<eol]) {
                            cursor.eligible = primaryCodex(meta)
                            cursor.thread = (meta["payload"] as? Row)?["id"] as? String
                            if cursor.eligible == true { threads[session] = cursor.thread }
                        }
                    }
                    // Restore recent live tasks without emitting an old completion.
                    let age = now.timeIntervalSince(modified)
                    let recentActivity = age < Activity.silenceLimit
                    let checkQuestions = source == .codex && age < 86400
                    if first && cursor.eligible != false && size > 0 && (antigravity || recentActivity || checkQuestions) {
                        let offset = size > 1024*1024 ? size - 1024*1024 : 0
                        try handle.seek(toOffset: offset)
                        let tail = try handle.read(upToCount:Int(size-offset)) ?? Data()
                        let rows = tail.split(separator:10).dropFirst(offset == 0 ? 0 : 1)
                        if antigravity {
                            // Auxiliary rows can follow a reply without starting another turn.
                            for row in rows.reversed() {
                                guard let type = json(row)?["type"] as? String,
                                      ["USER_INPUT","PLANNER_RESPONSE","ERROR_MESSAGE","CANCELLED","CANCELED","INTERRUPTED"].contains(type) else { continue }
                                gravity.observe(row,hit:decode(row,source:source,session:session),session:session,modified:modified,live:false)
                                break
                            }
                        }
                        if recentActivity || (checkQuestions && tail.range(of:Data("request_user_input_async".utf8)) != nil) {
                            for row in rows { activity.observe(row,source:source,session:session,date:modified,boot:true) }
                        }
                        if !recentActivity && activity.sessions[.codex]?[session]?.questions.isEmpty != false {
                            if source == .codex { activity.stop(.codex,session) }
                        } else if source == .codex, let thread = cursor.thread, let latest = latestTurn(base:codexDirectory, thread:thread) {
                            if latest.status == "inProgress" {
                                activity.start(.codex,session,latest.id,modified)
                            } else { activity.stop(.codex,session,latest.id) }
                        }
                    }
                    // Startup records existing sizes silently. Rewritten transcripts are
                    // checked at the last record only to avoid replaying previous turns.
                    if first || cursor.eligible == false { cursor.end = size }
                    if (rewritten || (old == nil && antigravity)) && !first && cursor.eligible != false {
                        cursor.end = size > UInt64(maxRow) ? size - UInt64(maxRow) : 0
                        try handle.seek(toOffset: cursor.end)
                        let tail = try handle.read(upToCount: Int(size - cursor.end)) ?? Data()
                        let stripped = tail.last == 10 ? tail.dropLast() : tail[...]
                        if let ix = stripped.lastIndex(of: 10) { cursor.end += UInt64(ix + 1) }
                    }
                    try handle.seek(toOffset: cursor.end)
                    func process(_ row:Data) {
                        let priorTurn = source == .codex ? activity.sessions[.codex]?[session]?.turn : nil
                        activity.observe(row,source:source,session:session,date:now,boot:false)
                        if source == .codex, let turn = activity.sessions[.codex]?[session]?.turn,
                           turn != priorTurn, let id = cursor.thread {
                            freshStarts.insert(DesktopThread(host:"local",id:id))
                        }
                        let hit = decode(row,source:source,session:session)
                        if antigravity { gravity.observe(row,hit:hit,session:session,modified:modified,live:true) }
                        if let hit { hits.append(hit) }
                    }
                    while cursor.end < size {
                        let data = try handle.read(upToCount: Int(min(256 * 1024, size - cursor.end))) ?? Data()
                        if data.isEmpty { break }
                        cursor.end += UInt64(data.count)
                        var from = data.startIndex
                        while from < data.endIndex {
                            let newline = data[from...].firstIndex(of: 10)
                            let to = newline ?? data.endIndex
                            if cursor.fragment.count + to - from > maxRow { cursor.skipping = true }
                            if !cursor.skipping { cursor.fragment.append(data[from..<to]) }
                            guard newline != nil else { break }
                            if !cursor.skipping, (source != .codex || cursor.eligible == true) {
                                process(cursor.fragment)
                            }
                            cursor.fragment = Data()
                            cursor.skipping = false
                            from = to + 1
                        }
                    }
                    // Some Antigravity builds omit the last newline.
                    if antigravity, !cursor.fragment.isEmpty, !cursor.skipping, json(cursor.fragment) != nil {
                        process(cursor.fragment)
                        cursor.fragment = Data()
                    }
                    cursor.modified = modified
                    let n = Int(min(96, cursor.end))
                    try handle.seek(toOffset: cursor.end - UInt64(n))
                    cursor.anchor = n > 0 ? (try handle.read(upToCount: n) ?? Data()) : Data()
                    cursors[path.path] = cursor
                } catch { failures.insert(source) }
            }
        }
        if sources.contains(.gravity) { pollGravity(); gravity.refresh(annotationRoot) }
        if sources.contains(.code) {
            let updates = sidebar.refresh()
            hits += chat.scan(now:now)
            chat.reconcile(updates,now:now)
        }
        if now.timeIntervalSince(lastCheck) >= 12 {
            lastCheck = now
            for (session, task) in activity.sessions[.codex] ?? [:] {
                guard let thread = threads[session], let turn = task.turn,
                      let last = latestTurn(base:codexDirectory,thread:thread), last.id == turn else { continue }
                if ["failed","completed","interrupted","cancelled"].contains(last.status) {
                    activity.stop(.codex,session,turn)
                } else if last.status == "inProgress" && !task.questions.isEmpty {
                    activity.sessions[.codex]?[session]?.lastSeen = now
                }
            }
        }
        started = started ?? now
        return hits.filter { hit in
            if recent[hit.key] != nil { return false }
            recent[hit.key] = now
            if hit.source == .cowork || hit.source == .code {
                if let other = claude[hit.session], other.0 != hit.source { return false }
                claude[hit.session] = (hit.source, now)
            }
            return true
        }
    }
}

// Coalesce filesystem changes on a background queue. A slow rescan covers dropped
// events and directories created after launch. No network, notification or AX API.
final class Watcher {
    let scanner: Scanner
    private let queue = DispatchQueue(label: "local.donebar.io", qos: .utility)
    private var stream: FSEventStreamRef?
    private var timer: DispatchSourceTimer?
    private var desktopTimer: DispatchSourceTimer?
    typealias Delivery = ([Source], [Source:Int], Set<Source>, [Source:Int], [Source:Int], CodexNotices) -> Void
    private let deliver: Delivery
    init(scanner: Scanner = Scanner(), deliver: @escaping Delivery) {
        self.scanner = scanner
        self.deliver = deliver
    }
    func start(paused:Set<Source> = []) {
        queue.async { [self] in
            scanner.setPaused(paused)
            _ = self.scanner.pollDesktop(force:true)
            self.refresh(Set(Source.allCases))
            let desktopTimer = DispatchSource.makeTimerSource(queue:self.queue)
            desktopTimer.schedule(deadline:.now()+0.2,repeating:0.35,leeway:.milliseconds(40))
            desktopTimer.setEventHandler { [weak self] in
                guard let self else { return }
                // Authorization changes can be WAL-only and independent of Codex.
                let gravityChanged = self.scanner.pollGravity()
                guard let delta = self.scanner.pollDesktop() else {
                    if gravityChanged { self.publish([]) }
                    return
                }
                if delta.local {
                    self.refresh([.codex])
                    self.queue.asyncAfter(deadline:.now()+0.35) { self.refresh([.codex]) }
                }
                self.publish(delta.hits)
            }
            self.desktopTimer = desktopTimer
            desktopTimer.resume()
            resetStream()
        }
    }
    func setPaused(_ apps:Set<Source>) {
        queue.async { [self] in
            let watchCodex = scanner.enabledSources.contains(.codex)
            scanner.setPaused(apps)
            resetStream()
            if !watchCodex { _ = scanner.pollDesktop(force:true) }
            refresh(scanner.enabledSources)
        }
    }
    private func resetStream() {
        timer?.cancel()
        timer = nil
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, pointer, count, paths, flags, _ in
            guard let pointer else { return }
            let watcher = Unmanaged<Watcher>.fromOpaque(pointer).takeUnretainedValue()
            let list = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
            var changed = Set<Source>()
            for i in 0..<count {
                if flags[i] & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0 {
                    changed = Set(Source.allCases)
                    break
                }
                let path = String(cString: list[i])
                if path.hasPrefix(watcher.scanner.annotationRoot.path) { changed.insert(.gravity) }
                if watcher.scanner.chatRoots.contains(where:{ path.hasPrefix($0.path) }) { changed.insert(.code) }
                for s in Source.allCases where path.hasPrefix(watcher.scanner.root(s).path) {
                    changed.insert(s)
                }
            }
            if !changed.isEmpty { watcher.refresh(changed) }
        }
        let roots = scanner.watchPaths
        guard !roots.isEmpty else { return }
        self.stream = FSEventStreamCreate(nil, callback, &context, roots as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.12,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents))
        var live = false
        if let stream = self.stream {
            FSEventStreamSetDispatchQueue(stream, self.queue)
            live = FSEventStreamStart(stream)
        }
        let timer = DispatchSource.makeTimerSource(queue: self.queue)
        timer.schedule(deadline: .now() + 1, repeating: live ? 3 : 1, leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in self?.refresh(Set(Source.allCases)) }
        self.timer = timer
        timer.resume()
    }
    func rescan() { queue.async { self.refresh(Set(Source.allCases)) } }
    func ended(_ sources:[Source]) {
        queue.async {
            self.scanner.clearActivity(sources)
            self.publish([])
        }
    }
    private func refresh(_ sources: Set<Source>) {
        publish(scanner.scan(sources))
    }
    private func publish(_ hits:[Hit]) {
        let batch = scanner.notices(hits)
        deliver(batch.feed, scanner.counts, scanner.failures, scanner.running, scanner.waiting, batch.codex)
    }
}
