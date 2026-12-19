// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import SQLite3

@main struct Tests {
    static func claudeDesktop(_ home:URL) throws {
        let fm = FileManager.default
        var now = Date()
        let scanner = Scanner(home:home,clock:{now})
        for root in scanner.chatRoots { try fm.createDirectory(at:root,withIntermediateDirectories:true) }
        let keys = scanner.chatRoots[0].appendingPathComponent("000018.log")
        let queue = scanner.chatRoots[1].appendingPathComponent("001147.log")
        let id = UUID().uuidString.lowercased(), other = UUID().uuidString.lowercased()
        func append(_ url:URL,_ data:Data) throws {
            if !fm.fileExists(atPath:url.path) { fm.createFile(atPath:url.path,contents:nil) }
            let handle = try FileHandle(forWritingTo:url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf:data)
        }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        func event(_ name:String,_ thread:String,_ reason:String = "", padding:Int = 0) -> Row {
            let props:Row = ["conversation_uuid":thread,"stop_reason":reason,"filler":String(repeating:"a",count:padding)]
            return ["eventName":"claudeai.message."+name,"eventTimestamp":iso.string(from:now),
                    "eventId":UUID().uuidString,"properties":props]
        }
        func record(_ rows:[Row],at offset:Int = 0) throws -> Data {
            var batch = Data(repeating:0,count:12)
            batch[8] = 1
            batch += Data("\u{1}'_https://claude.ai\u{0}\u{1}antalytics_queue_v1".utf8)
            let value = try JSONSerialization.data(withJSONObject:rows)
            var length = value.count+1
            while length >= 128 { batch.append(UInt8(length%128+128)); length >>= 7 }
            batch.append(UInt8(length)); batch.append(1); batch += value
            var output = Data()
            var i = 0
            while i < batch.count {
                let room = 32768-(output.count+offset)%32768
                if room < 7 { output += Data(repeating:0,count:room); continue }
                let n = min(room-7,batch.count-i)
                let last = i+n == batch.count
                let tag:UInt8 = i == 0 ? (last ? 1:2) : (last ? 4:3)
                output += Data([0,0,0,0,UInt8(n%256),UInt8(n/256),tag])
                output += batch[i..<i+n]
                i += n
            }
            return output
        }
        let history = try record([event("perceived_ttlt",id,"end_turn")])
        try append(queue,history)
        precondition(scanner.scan().isEmpty && scanner.running.isEmpty)
        now.addTimeInterval(2)
        let draft = Data([0,112,0,6,1,1,1,53]) + ("store:chat-draft:"+id).data(using:.utf16BigEndian)!
        let remove = Data([0,78,0,1,2,1,1,36]) + id.data(using:.utf16BigEndian)!
        try append(keys,draft)
        precondition(scanner.scan().isEmpty && scanner.running.isEmpty)
        try append(keys,remove)
        precondition(scanner.scan().isEmpty && scanner.running == [.code:1])
        let send = event("sent",id)
        now.addTimeInterval(5)
        let done = event("perceived_ttlt",id,"end_turn",padding:38000)
        let delayed = try record([send,done],at:history.count)
        try append(queue,delayed.dropLast(50))
        precondition(scanner.scan().isEmpty && scanner.running == [.code:1])
        try append(queue,delayed.suffix(50))
        precondition(scanner.scan().map(\.source) == [.code] && scanner.running.isEmpty)
        let rotated = queue.deletingLastPathComponent().appendingPathComponent("001149.log")
        try append(rotated,record([send,done]))
        precondition(scanner.scan().isEmpty && scanner.running.isEmpty)
        now.addTimeInterval(1)
        let streams = try record([event("perceived_ttft",id),event("sent",other)])
        try streams.write(to:queue,options:.atomic)
        precondition(scanner.scan().isEmpty && scanner.running == [.code:2])
        now.addTimeInterval(2)
        try append(queue,record([event("perceived_ttlt",id,"cancelled"),event("perceived_ttlt",other,"end_turn")],at:streams.count))
        precondition(scanner.scan().map(\.session) == [other] && scanner.running.isEmpty)
        print("PASS Claude Chat fast start, delayed completion, partial blocks, rotation, cancellation and parallel chats")
        func cacheRow(_ thread:String,_ count:UInt8,_ date:Date) -> Data {
            var bytes = Data("\"\u{0c}messageCountI".utf8)
            bytes.append(count * 2)
            bytes += Data("\"\u{15}conversationUpdatedAtN".utf8)
            let ms = (date.timeIntervalSince1970*1000).bitPattern.littleEndian
            bytes += withUnsafeBytes(of:ms) { Data($0) }
            bytes += Data("\"\u{10}conversationUuid\"$\(thread)".utf8)
            return bytes
        }
        now.addTimeInterval(10)
        try append(keys,draft+remove+cacheRow(id,32,now.addingTimeInterval(-300)))
        precondition(scanner.scan().isEmpty && scanner.running == [.code:1])
        let early = event("sent",id)
        now.addTimeInterval(5)
        try append(keys,cacheRow(other,38,now)+cacheRow(id,33,now))
        precondition(scanner.scan().isEmpty && scanner.running == [.code:1])
        try append(keys,cacheRow(id,38,now))
        let final = event("perceived_ttlt",id,"end_turn")
        now.addTimeInterval(2)
        precondition(scanner.scan().map(\.session) == [id] && scanner.running.isEmpty)
        now.addTimeInterval(17)
        try record([early,final]).write(to:rotated,options:.atomic)
        precondition(scanner.scan().isEmpty && scanner.running.isEmpty)
        print("PASS Claude metadata updates only the matching turn, delayed events do not re-alert")
        do {
            _ = scanner.notices([])
            let target = DesktopThread(host:"claude-chat",id:id)
            now.addTimeInterval(1)
            try append(keys,draft+remove)
            precondition(scanner.scan().isEmpty && scanner.notices([]).codex.started == [target])
            precondition(scanner.notices([]).codex.started.isEmpty)
            now.addTimeInterval(1)
            let follow = try record([event("sent",id),event("perceived_ttlt",id,"end_turn")])
            try follow.write(to:queue,options:.atomic)
            let reply = scanner.notices(scanner.scan()).codex
            precondition(reply.started == [target] && reply.completed == [target])
            try follow.write(to:queue,options:.atomic)
            let replay = scanner.notices(scanner.scan()).codex
            precondition(replay.started.isEmpty && replay.completed.isEmpty)
            print("PASS Claude follow-up, matching draft, batched send plus reply and queue replay")
        }
        let sidebar = ClaudeSidebar(home:home).root.appendingPathComponent("17/04")
        try fm.createDirectory(at:sidebar,withIntermediateDirectories:true)
        let cache = sidebar.appendingPathComponent("42f")
        let header = Data("timestampN".utf8)
        func chatRow(_ thread:String,read:Bool) -> Data {
            let date = read ? "2026-12-15T10:10:33Z" : "2026-12-15T10:08:57Z"
            return Data("is_archivedF\"\u{0c}last_read_at\"\u{14}\(date)\"\u{0f}last_settled_at\"\u{14}2026-12-15T10:10:33Z\"\u{04}uuid\"$\(thread)".utf8)
        }
        let pending = chatRow(id,read:false)
        let opened = chatRow(id,read:true)
        let finished = chatRow(other,read:true)
        try (header+pending+pending+finished).write(to:cache)
        let restoredChat = Scanner(home:home)
        _ = restoredChat.scan()
        let reminder = DesktopThread(host:"claude-chat",id:id)
        precondition(restoredChat.notices([]).codex.unread == [reminder])
        try (header+finished).write(to:cache,options:.atomic)
        _ = restoredChat.scan()
        precondition(restoredChat.notices([]).codex.unread == [reminder])
        try Data([255,17,2,20,1,8]).write(to:cache,options:.atomic)
        _ = restoredChat.scan()
        precondition(restoredChat.notices([]).codex.unread == [reminder])
        let archived = Data(String(decoding:pending,as:UTF8.self).replacingOccurrences(of:"is_archivedF",with:"is_archivedT").utf8)
        try (header+archived).write(to:cache,options:.atomic)
        _ = restoredChat.scan()
        precondition(restoredChat.notices([]).codex.unread.isEmpty)
        try (header+pending+finished).write(to:cache,options:.atomic)
        _ = restoredChat.scan()
        precondition(restoredChat.notices([]).codex.unread == [reminder])
        try (header+pending+opened+finished).write(to:cache,options:.atomic)
        _ = restoredChat.scan()
        precondition(restoredChat.notices([]).codex.unread.isEmpty)
        print("PASS Claude sidebar startup, duplicate entries, incomplete update and read transition")
        do {
            let start = now.addingTimeInterval(-300)
            func status(_ thread:String, _ begin:Date?, _ end:Date, unread:Bool = false) -> Data {
                func stamp(_ time:Date) -> Data {
                    let value = Data(iso.string(from:time).utf8)
                    return Data([34,UInt8(value.count)]) + value
                }
                var row = Data("is_archivedF\"\u{0c}last_read_at".utf8)
                row += stamp(unread ? end.addingTimeInterval(-10) : end)
                row += Data("\"\u{0f}last_settled_at".utf8) + stamp(end)
                if let begin {
                    row += Data("\"\u{0b}live_status\"\u{07}running\"\u{16}live_status_started_at".utf8) + stamp(begin)
                }
                row += Data("\"\u{04}uuid\"$\(thread)".utf8)
                return row
            }
            let running = status(id,start,start.addingTimeInterval(-100))
            let stale = status(other,start.addingTimeInterval(-3600),start.addingTimeInterval(-7200))
            try (header+running+running+stale).write(to:cache,options:.atomic)
            let live = Scanner(home:home,clock:{now})
            // Test a restart after the local message queue has rotated away.
            try fm.removeItem(at:queue)
            try fm.removeItem(at:rotated)
            precondition(live.scan().isEmpty && live.running == [.code:1])
            precondition(live.notices([]).codex.started == [reminder])
            now.addTimeInterval(70)
            try (header+stale).write(to:cache,options:.atomic)
            precondition(live.scan().isEmpty && live.running == [.code:1])
            try (header+running+status(id,nil,now,unread:true)).write(to:cache,options:.atomic)
            precondition(live.scan().isEmpty && live.running.isEmpty && live.notices([]).codex.unread == [reminder])
            now.addTimeInterval(3)
            let next = status(id,now,now.addingTimeInterval(-3))
            try (header+next).write(to:cache,options:.atomic)
            try record([event("sent",id)]).write(to:queue,options:.atomic)
            precondition(live.scan().isEmpty && live.running == [.code:1] && live.notices([]).codex.unread.isEmpty)
            now.addTimeInterval(4)
            try record([event("perceived_ttlt",id,"end_turn")]).write(to:queue,options:.atomic)
            precondition(live.scan().count == 1 && live.running.isEmpty)
            try (header+next+stale).write(to:cache,options:.atomic)
            precondition(live.scan().isEmpty && live.running.isEmpty)
            try (header+opened).write(to:cache,options:.atomic)
            try fm.removeItem(at:queue)
            print("PASS Claude long Chat restored from sidebar, stale and partial snapshots, completion and duplicate events")
        }
        if CommandLine.arguments.contains("--claude-watch") {
            let timing = Scanner(home:home)
            var started = false
            let watch = Watcher(scanner:timing) { feed,_,_,active,_,notices in
                if active[.code] == 1 && !started { started = true; print("Claude Chat processing") }
                if feed.isEmpty && notices.completed.contains(DesktopThread(host:"claude-chat",id:id)) && active[.code] == nil {
                    precondition(started)
                    print("PASS Claude Chat live file events")
                    exit(0)
                }
            }
            watch.start()
            DispatchQueue.main.asyncAfter(deadline:.now()+1) { try! append(keys,draft+remove) }
            DispatchQueue.main.asyncAfter(deadline:.now()+2.5) {
                now = Date()
                try! record([event("perceived_ttlt",id,"end_turn")]).write(to:rotated,options:.atomic)
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+7) { exit(1) }
            withExtendedLifetime(watch) { dispatchMain() }
        }
    }

    static func gravityApprovals(_ home:URL) throws {
        var now = Date()
        let scanner = Scanner(home:home,clock:{now})
        let base = scanner.root(.gravity).deletingLastPathComponent()
        let log = scanner.root(.gravity).appendingPathComponent("alpha/.system_generated/logs/transcript_full.jsonl")
        try FileManager.default.createDirectory(at:log.deletingLastPathComponent(),withIntermediateDirectories:true)
        let plan = #"{"type":"PLANNER_RESPONSE","status":"DONE","step_index":67,"tool_calls":[{"name":"run_command","args":{"BypassSandbox":true}}]}"#
        try Data(plan.utf8).write(to:log)
        _ = scanner.scan([.gravity])
        precondition(scanner.waiting.isEmpty && scanner.running[.gravity] == 1)
        var db: OpaquePointer?
        let path = base.appendingPathComponent("conversation_summaries.db").path
        precondition(sqlite3_open(path,&db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        func sql(_ query:String) {
            precondition(sqlite3_exec(db,query,nil,nil,nil) == SQLITE_OK)
            Thread.sleep(forTimeInterval:0.01)
        }
        sql("PRAGMA journal_mode=WAL; CREATE TABLE conversation_summaries(conversation_id TEXT PRIMARY KEY, status TEXT, killed INTEGER, raw_summary BLOB)")
        // A sanitized waiting step with index 68, unrelated metadata and an
        // ordinary non-waiting step. No command text, paths or real IDs.
        let approval = "42090a0508840120091044"
        let busy = "42090a0508840120021044"
        let prefix = "0a0361626310452802"
        func set(_ id:String,_ blob:String,_ state:String = "RUNNING",killed:Int = 0) {
            sql("INSERT OR REPLACE INTO conversation_summaries VALUES ('\(id)','CASCADE_RUN_STATUS_\(state)',\(killed),x'\(prefix)\(blob)')")
        }
        set("alpha",busy+"7a0b"+approval)
        set("broken","42ffffffffffffffffff01")
        set("old",approval,"IDLE")
        set("killed",approval,killed:1)
        _ = scanner.pollGravity()
        precondition(scanner.waiting.isEmpty)
        set("alpha",busy+approval+approval)
        precondition(scanner.pollGravity() && scanner.waiting == [.gravity:1])
        precondition(scanner.notices([]).codex.requests == [DesktopThread(host:"antigravity",id:"alpha")])
        let restarted = Scanner(home:home)
        _ = restarted.scan([.gravity])
        precondition(restarted.waiting == [.gravity:1] && restarted.running[.gravity] == nil)
        precondition(scanner.running[.gravity] == nil)
        now.addTimeInterval(4000)
        _ = scanner.scan([.gravity])
        precondition(scanner.waiting == [.gravity:1])
        set("beta",approval)
        precondition(scanner.pollGravity() && scanner.waiting == [.gravity:2])
        set("alpha","")
        precondition(scanner.pollGravity() && scanner.waiting == [.gravity:1] && scanner.running[.gravity] == 1)
        set("beta","","IDLE")
        precondition(scanner.pollGravity() && scanner.waiting.isEmpty && scanner.running[.gravity] == 1)
        set("alpha",approval)
        _ = scanner.pollGravity()
        scanner.setPaused([.gravity])
        precondition(scanner.waiting.isEmpty && !scanner.pollGravity())
        scanner.setPaused([])
        _ = scanner.scan([.gravity])
        precondition(scanner.waiting == [.gravity:1])
        set("alpha","","IDLE")
        precondition(scanner.pollGravity() && scanner.waiting.isEmpty && scanner.running.isEmpty)
        print("PASS Antigravity WAL approvals, parallel sessions, resume, idle, pause, restart and malformed data")
        if CommandLine.arguments.contains("--gravity-wait") {
            set("alpha","")
            let watch = Watcher(scanner:Scanner(home:home)) { _,_,_,active,waiting,_ in
                if waiting[.gravity] == 1 {
                    print("PASS Antigravity approval delivered with unchanged transcript and Codex paused")
                    exit(0)
                }
            }
            watch.start(paused:[.codex,.code])
            DispatchQueue.main.asyncAfter(deadline:.now()+0.5) { set("alpha",approval) }
            DispatchQueue.main.asyncAfter(deadline:.now()+2.0) { exit(1) }
            withExtendedLifetime(watch) { dispatchMain() }
        }
    }

    static func main() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("DoneBar-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: base) }
        try gravityApprovals(base.appendingPathComponent("gravity-approval"))
        try claudeDesktop(base.appendingPathComponent("claude-desktop"))
        let scanner = Scanner(home: base)
        let cx = scanner.root(.codex).appendingPathComponent("2026/12/20/rollout-a.jsonl")
        let child = cx.deletingLastPathComponent().appendingPathComponent("rollout-b.jsonl")
        let code = scanner.root(.code).appendingPathComponent("main.log")
        let cowork = scanner.root(.cowork).appendingPathComponent("account/org/local_222/audit.jsonl")
        let ag = scanner.root(.gravity).appendingPathComponent("test/.system_generated/logs/transcript_full.jsonl")
        let secondAG = scanner.root(.gravity).appendingPathComponent("session/.system_generated/logs/transcript_full.jsonl")
        func append(_ url: URL, _ text: String, newline: Bool = true) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            try file.seekToEnd()
            try file.write(contentsOf: Data((text + (newline ? "\n" : "")).utf8))
        }
        let header = #"{"type":"session_meta","payload":{"originator":"Codex Desktop","thread_source":"user","source":"vscode"}}"#
        let done = #"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"1"}}"#
        let reply = #"{"step_index":2,"type":"PLANNER_RESPONSE","status":"DONE","content":"OK"}"#
        let stop = "2026-12-02 12:33:07 [info] [Stop hook] Query completed for session local_111"
        try append(cx,header)
        try append(cx,done)
        try append(child,header.replacingOccurrences(of:"user",with:"guardian_review"))
        try append(ag,reply)
        try append(code,"[info] service ready")
        func check(_ expected: [Source], _ name: String) {
            let got = scanner.scan().map(\.source)
            precondition(got == expected, "\(name) got \(got), wanted \(expected)")
            print("PASS",name)
        }
        check([], "ignore history")
        try append(child, done)
        try append(cx,#"{"type":"event_msg","payload":{"type":"task_started"}}"#)
        try append(ag,#"{"step_index":3,"type":"PLANNER_RESPONSE","status":"DONE","content":"working","tool_calls":[{}]}"#)
        try append(cowork,#"{"type":"result","subtype":"error","is_error":true}"#)
        check([], "subagent, progress, tools and errors")
        try append(cx, String(done.dropLast(3)),newline:false)
        check([], "partial write")
        try append(cx, String(done.suffix(3)))
        try append(ag,reply.replacingOccurrences(of:":2",with:":4"))
        try append(secondAG,reply,newline:false)
        try append(code,stop)
        try append(cowork,#"{"type":"result","subtype":"success","uuid":"ok"}"#)
        check([.cowork,.code,.codex,.gravity,.gravity],"simultaneous completions across four streams")
        try append(code,stop.replacingOccurrences(of:"local_111",with:"local_222"))
        try append(cx,done)
        try append(cowork,#"{"type":"result","subtype":"success","uuid":"ok"}"#)
        check([], "repeat and cross-log deduplication")
        try Data((reply + "\n" + reply.replacingOccurrences(of:":2",with:":6") + "\n").utf8).write(to: ag,options:.atomic)
        check([.gravity],"atomic rewrite")
        check([], "steady state")
        let firstThread = DesktopThread(host:"antigravity",id:"test")
        let secondThread = DesktopThread(host:"antigravity",id:"session")
        func annotate(_ id:String,_ line:String) throws {
            try fm.createDirectory(at:scanner.annotationRoot,withIntermediateDirectories:true)
            try Data(line.utf8).write(to:scanner.annotationRoot.appendingPathComponent(id+".pbtxt"),options:.atomic)
        }
        try annotate("test","last_user_view_time:{seconds:100  nanos:123000000}")
        try annotate("session","last_user_view_time:{seconds:101}")
        try append(ag,#"{"type":"GENERIC","status":"DONE"}"#)
        let restarted = Scanner(home:base)
        _ = restarted.scan()
        precondition(restarted.notices([]).codex.unread == [firstThread,secondThread])
        try annotate("session","last_user_view_time:{seconds:3000000000}")
        try annotate("test","last_user_view_time:{seconds:")
        _ = restarted.scan([.gravity])
        precondition(restarted.notices([]).codex.unread == [firstThread])
        try annotate("test","last_user_view_time:{seconds:3000000000}")
        _ = restarted.scan([.gravity])
        precondition(restarted.notices([]).codex.unread.isEmpty)
        try annotate("test","archived:true  last_user_view_time:{seconds:100}")
        _ = restarted.scan([.gravity])
        precondition(restarted.notices([]).codex.unread.isEmpty)
        print("PASS Antigravity restart, independent view times, partial annotation and archive")
        let other = cx.deletingLastPathComponent().appendingPathComponent("rollout-c.jsonl")
        let begin = #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"2"}}"#
        let abort = #"{"type":"event_msg","payload":{"type":"turn_aborted","turn_id":"2"}}"#
        try append(cx,begin)
        try append(child,begin)
        try append(other,header)
        try append(other,begin)
        try append(code,"2026-12-12 12:32:00 [info] Mapping internal session local_111 to CLI session example")
        try append(cowork,#"{"type":"user"}"#)
        try append(ag,#"{"step_index":7,"type":"USER_INPUT","status":"DONE"}"#)
        try append(secondAG,"")
        try append(secondAG,#"{"step_index":7,"type":"USER_INPUT","status":"DONE"}"#)
        check([],"start without completion alerts")
        precondition(scanner.running == [.codex:2,.code:1,.cowork:1,.gravity:2],"bad startup \(scanner.running)")
        let restored = Scanner(home:base)
        precondition(restored.scan().isEmpty && restored.running[.codex] == 2 && restored.running[.gravity] == 2)
        let ask = #"{"type":"response_item","payload":{"type":"function_call","name":"request_user_input_async","call_id":"call_a","arguments":"{\"questions\":[{\"title\":\"A\"},{\"title\":\"B\"}]}"}}"#
        let ack = #"{"type":"response_item","payload":{"type":"function_call_output","call_id":"call_a","output":"{\"accepted\":true}"}}"#
        func answer(_ index:Int) throws -> String {
            func encode(_ value:Any) throws -> String {
                String(decoding:try JSONSerialization.data(withJSONObject:value),as:UTF8.self)
            }
            let id = try encode(["request_user_input_async","call_a",index] as [Any])
            let body = try encode([["questionItemId":id,"answer":"ok"]])
            let text = "<send_user_message_question_reply>\n\(body)\n</send_user_message_question_reply>"
            let payload:Row = ["type":"message","role":"user","content":[["type":"input_text","text":text]]]
            return try encode(["type":"response_item","payload":payload] as Row)
        }
        let separate = base.appendingPathComponent("fresh-account")
        let custom = separate.appendingPathComponent("custom-data")
        let env = ["CODEX_HOME":custom.path]
        var sleepTime = Date()
        let sleeper = Scanner(home:separate,environment:env,clock:{sleepTime})
        let sleepLog = custom.appendingPathComponent("sessions/2026/11/01/rollout-test.jsonl")
        try append(sleepLog,header)
        try append(sleepLog,begin)
        try append(sleepLog,ask)
        let found = sleeper.matchFiles(.codex).map { $0.resolvingSymlinksInPath().path }
        precondition(found == [sleepLog.resolvingSymlinksInPath().path],"found \(found), expected \(sleepLog.path)")
        precondition(sleeper.matchFiles(.code).isEmpty && sleeper.matchFiles(.gravity).isEmpty)
        _ = sleeper.scan()
        precondition(sleeper.waiting[.codex] == 1)
        sleepTime.addTimeInterval(4000)
        _ = sleeper.scan()
        precondition(sleeper.waiting[.codex] == 1)
        let relaunch = Scanner(home:separate,environment:env,clock:{sleepTime})
        _ = relaunch.scan()
        precondition(relaunch.waiting[.codex] == 1)
        try append(sleepLog,try answer(0))
        try append(sleepLog,try answer(1))
        _ = relaunch.scan()
        precondition(relaunch.waiting.isEmpty)
        print("PASS alternate CODEX_HOME, pending input across sleep/restart, scoped response")
        let isolated = base.appendingPathComponent("privacy")
        let privateScan = Scanner(home:isolated)
        let audit = privateScan.root(.cowork).appendingPathComponent("a/b/local_test/audit.jsonl")
        let main = privateScan.root(.code).appendingPathComponent("main.log")
        let concurrent = privateScan.root(.codex).appendingPathComponent("2026/12/15/rollout-test.jsonl")
        try append(concurrent,header)
        try append(main,"[info] started")
        try append(audit,#"{"type":"user"}"#)
        _ = privateScan.scan()
        precondition(privateScan.running[.cowork] == 1)
        privateScan.setPaused([.code])
        precondition(privateScan.running[.cowork] == nil && !privateScan.watchPaths.contains(where:{$0.contains("Claude")}))
        try append(audit,#"{"type":"result","subtype":"success","uuid":"muted"}"#)
        try append(main,stop)
        try append(concurrent,done)
        precondition(privateScan.scan().map(\.source) == [.codex])
        precondition(privateScan.counts[.code] == nil && privateScan.counts[.cowork] == nil)
        privateScan.setPaused(Set(Source.apps))
        precondition(privateScan.watchPaths.isEmpty && privateScan.pollDesktop(force:true) == nil)
        try append(concurrent,begin)
        privateScan.setPaused([])
        precondition(privateScan.scan().isEmpty && privateScan.running[.codex] == 1)
        try append(audit,#"{"type":"result","subtype":"success","uuid":"new"}"#)
        precondition(privateScan.scan().map(\.source) == [.cowork])
        print("PASS pause all Claude streams, independent Codex alerts, resume current tasks without replay")
        do {
            let isolated = Scanner(home:base.appendingPathComponent("counts"),clock:{ Date() })
            let hook = isolated.root(.code).appendingPathComponent("main.log")
            let audit = isolated.root(.cowork).appendingPathComponent("account/org/local_123/audit.jsonl")
            let log = isolated.root(.codex).appendingPathComponent("2026/12/15/rollout-first.jsonl")
            let duplicate = log.deletingLastPathComponent().appendingPathComponent("rollout-copy.jsonl")
            let sameID = UUID().uuidString.lowercased()
            let meta = header.replacingOccurrences(of:"\"originator\"",with:"\"id\":\"\(sameID)\",\"originator\"")
            _ = isolated.scan()
            try append(hook,"2026-12-12 12:32:00 [info] Mapping internal session local_123 to CLI session example")
            try append(audit,#"{"type":"user"}"#)
            for file in [log,duplicate] { try append(file,meta); try append(file,begin) }
            _ = isolated.scan()
            precondition(Source.grouped(isolated.running) == [.code:1,.codex:1])
            try append(hook,"2026-12-12 12:32:02 [info] Mapping internal session local_777 to CLI session other")
            try append(log,ask)
            _ = isolated.scan()
            precondition(Source.grouped(isolated.running) == [.code:2] && isolated.waiting == [.codex:1])
            print("PASS one count per local Codex conversation or shared Claude session, excluding pending input")
        }
        for path in [cx,child,other] { try append(path,ask); try append(path,ack) }
        check([],"requests and acknowledgements are not completions")
        precondition(scanner.waiting == [.codex:2])
        try append(cx,try answer(0))
        try append(cx,try answer(1).replacingOccurrences(of:"call_a",with:"call_b"))
        check([],"ignore unrelated answer, retain second question")
        precondition(scanner.waiting == [.codex:2])
        let resumed = Scanner(home:base)
        precondition(resumed.scan().isEmpty && resumed.waiting == [.codex:2])
        precondition(resumed.running[.codex] == nil && scanner.running[.codex] == nil)
        try append(cx,try answer(1))
        check([],"answer clears only matching session")
        precondition(scanner.waiting == [.codex:1] && scanner.running[.codex] == 1)
        try append(cx,ask)
        try append(cx,ack.replacingOccurrences(of:"true",with:"false"))
        check([],"rejected question")
        precondition(scanner.waiting == [.codex:1])
        try append(cx,ask)
        try append(cx,done.replacingOccurrences(of:"\"1\"",with:"\"2\""))
        try append(ag,#"{"step_index":8,"type":"PLANNER_RESPONSE","tool_calls":[{}],"status":"DONE"}"#)
        try append(secondAG,#"{"step_index":8,"type":"ERROR_MESSAGE","status":"DONE"}"#)
        try append(code,"2026-12-12 12:33:00 [info] Stopping session local_111")
        try append(cowork,#"{"type":"result","subtype":"error","is_error":true}"#)
        check([.codex],"overlap, cancellation and tool use")
        precondition(scanner.waiting == [.codex:1])
        precondition(scanner.running == [.gravity:1])
        try append(other,abort)
        try append(ag,reply.replacingOccurrences(of:":2",with:":9"))
        check([.gravity],"interruption without false completion")
        precondition(scanner.running.isEmpty && scanner.waiting.isEmpty)
        var clock = Date()
        _ = scanner.notices([])
        try append(cx,begin)
        try append(cx,#"{"type":"event_msg","payload":{"type":"turn_failed","turn_id":"old"}}"#)
        try append(other,begin)
        try append(other,abort)
        _ = scanner.scan()
        precondition(scanner.notices([]).codex.failedTasks.isEmpty && scanner.running[.codex] == 1)
        try append(cx,#"{"type":"event_msg","payload":{"type":"task_failed","turn_id":"2"}}"#)
        try append(cowork,#"{"type":"user"}"#)
        try append(cowork,#"{"type":"result","subtype":"error","is_error":true}"#)
        try append(ag,#"{"step_index":10,"type":"USER_INPUT","status":"DONE"}"#)
        try append(ag,#"{"step_index":11,"type":"ERROR_MESSAGE","status":"DONE"}"#)
        let failedBatch = scanner.notices(scanner.scan())
        precondition(failedBatch.codex.failedTasks == [.codex,.cowork,.gravity] && failedBatch.feed.isEmpty && failedBatch.codex.completed.isEmpty)
        precondition(scanner.notices([]).codex.failedTasks.isEmpty)
        let quietRestart = Scanner(home:base)
        _ = quietRestart.scan()
        precondition(quietRestart.notices([]).codex.failedTasks.isEmpty)
        print("PASS explicit task failures once, without replays, cancelled turns or stale failures")
        let timeout = Scanner(home:base, clock:{clock})
        _ = timeout.scan()
        try append(cx,begin)
        _ = timeout.scan()
        precondition(timeout.running == [.codex:1])
        clock = clock.addingTimeInterval(1801)
        precondition(timeout.scan().isEmpty && timeout.running.isEmpty)
        print("PASS stale jobs expire")
        let remoteID = UUID().uuidString.lowercased()
        let host = "remote-ssh-discovered:demo"
        let desktopHome = base.appendingPathComponent("isolated-desktop")
        try fm.createDirectory(at:desktopHome.appendingPathComponent(".codex"),withIntermediateDirectories:true)
        let sim = desktopHome.appendingPathComponent(".codex/.codex-global-state.sqlite")
        var db: OpaquePointer?
        precondition(sqlite3_open(sim.path,&db) == SQLITE_OK)
        defer {sqlite3_close(db)}
        func exec(_ query:String) {
            precondition(sqlite3_exec(db,query,nil,nil,nil) == SQLITE_OK)
        }
        exec("CREATE TABLE settings(scope TEXT,key TEXT,value TEXT,PRIMARY KEY(scope,key))")
        let stamp = Int64(Date().timeIntervalSince1970 * 1000)
        func record(_ at:Int64, _ unread:Bool) {
            let name = "[\"\(host)\",\"\(remoteID)\"]"
            let obj = try! JSONSerialization.data(withJSONObject:[name:at])
            let marked = unread ? [remoteID] : []
            let state = try! JSONSerialization.data(withJSONObject:["unreadByIdentity":["account":[host+":home":marked]]])
            exec("BEGIN")
            exec("INSERT OR REPLACE INTO settings VALUES('electron-owner-atom:demo','thread-user-activity-times-v1','\(String(decoding:obj,as:UTF8.self))')")
            exec("INSERT OR REPLACE INTO settings VALUES('global','electron-thread-read-state-v1','\(String(decoding:state,as:UTF8.self))')")
            exec("COMMIT")
        }
        record(stamp-30000,true)
        let desk = Scanner(home:desktopHome)
        precondition(desk.pollDesktop(force:true)?.hits.isEmpty == true && desk.running.isEmpty)
        precondition(desk.notices([]).codex.unread.count == 1)
        record(stamp,false)
        precondition(desk.pollDesktop(force:true)?.hits.isEmpty == true && desk.running == [.codex:1])
        record(stamp,true)
        precondition(desk.pollDesktop(force:true)?.hits.map(\.source) == [.codex] && desk.running.isEmpty)
        precondition(desk.notices([]).codex.unread.count == 1)
        precondition(desk.pollDesktop(force:true)?.hits.isEmpty == true)
        record(stamp,false)
        precondition(desk.pollDesktop(force:true)?.hits.isEmpty == true && desk.running.isEmpty)
        precondition(desk.notices([]).codex.unread.isEmpty)
        print("PASS remote task without local rollout, completion, mark-read and deduplication")
        let work = desk.notices([Hit(source:.cowork,key:"audit",session:"local_456")])
        precondition(work.feed.isEmpty && work.codex.completed == [DesktopThread(host:"claude-cowork",id:"local_456")])
        let localID = UUID().uuidString.lowercased()
        let localThread = DesktopThread(host:"local",id:localID)
        let file = desk.root(.codex).appendingPathComponent("2026/12/15/rollout-persist.jsonl")
        try append(file,header.replacingOccurrences(of:"\"originator\"",with:"\"id\":\"\(localID)\",\"originator\""))
        let key = "[\"local\",\"\(localID)\"]"
        let activity = try JSONSerialization.data(withJSONObject:[key:stamp])
        let state = try JSONSerialization.data(withJSONObject:["unreadByIdentity":["account":["local:home":[localID]]]])
        exec("INSERT OR REPLACE INTO settings VALUES('electron-owner-atom:demo','thread-user-activity-times-v1','\(String(decoding:activity,as:UTF8.self))')")
        _ = desk.pollDesktop(force:true)
        _ = desk.scan()
        try append(file,begin)
        try append(file,ask)
        let pending = desk.notices(desk.scan())
        precondition(pending.codex.requests == [localThread])
        precondition(pending.codex.started == [localThread])
        try append(file,done.replacingOccurrences(of:"\"1\"",with:"\"2\""))
        let result = desk.notices(desk.scan())
        precondition(result.codex.requests.isEmpty)
        precondition(result.feed.isEmpty && result.codex.completed == [localThread] && result.codex.unread.isEmpty)
        exec("INSERT OR REPLACE INTO settings VALUES('global','electron-thread-read-state-v1','\(String(decoding:state,as:UTF8.self))')")
        _ = desk.pollDesktop(force:true)
        precondition(desk.notices([]).codex.unread == [localThread])
        let restart = Scanner(home:desktopHome)
        _ = restart.pollDesktop(force:true)
        precondition(restart.notices([]).codex.unread == [localThread])
        record(stamp,false)
        _ = desk.pollDesktop(force:true)
        precondition(desk.notices([]).codex.unread.isEmpty)
        print("PASS matched local rollout, desktop unread, restart and opening the conversation")
        var replayTime = Date()
        let restoredDesk = Scanner(home:desktopHome,clock:{replayTime})
        _ = restoredDesk.pollDesktop(force:true)
        _ = restoredDesk.scan()
        precondition(restoredDesk.running.isEmpty)
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier:"en_US_POSIX")
        fmt.dateFormat = "yyyy/MM/dd"
        let log = desktopHome.appendingPathComponent("Library/Logs/com.openai.codex/\(fmt.string(from:replayTime))/codex-desktop-restart.log")
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        func progress(_ delta:Double,_ thread:String) -> String {
            iso.string(from:replayTime.addingTimeInterval(delta)) + " info [host-app-server-manager] Reasoning summary item completed itemId=test threadId=\(thread) turnId=demo"
        }
        try append(log,progress(-10,remoteID))
        try append(log,progress(0.1,localID))
        replayTime.addTimeInterval(2)
        precondition(restoredDesk.scan().isEmpty && restoredDesk.running.isEmpty)
        try append(log,progress(0,remoteID))
        try fm.setAttributes([.modificationDate:replayTime],ofItemAtPath:log.path)
        replayTime.addTimeInterval(2)
        precondition(restoredDesk.scan().isEmpty && restoredDesk.running == [.codex:1])
        record(stamp,true)
        precondition(restoredDesk.pollDesktop(force:true)?.hits.count == 1 && restoredDesk.running.isEmpty)
        precondition(restoredDesk.notices([]).codex.unread.count == 1)
        record(stamp,false)
        _ = restoredDesk.pollDesktop(force:true)
        precondition(restoredDesk.notices([]).codex.unread.isEmpty)
        try fm.removeItem(at:log)
        print("PASS SSH restart ignores old and unrelated progress, restores active turn, then shows unread")
        do {
            // Three long-running turns, one read, one interrupted, one never started.
            let ids = (0..<6).map { _ in UUID().uuidString.lowercased() }
            let sent = replayTime.addingTimeInterval(-6*3600)
            let times = Dictionary(uniqueKeysWithValues:ids.map {
                ("[\"\(host)\",\"\($0)\"]",Int64(sent.timeIntervalSince1970*1000))
            })
            let blob = try JSONSerialization.data(withJSONObject:times)
            exec("INSERT OR REPLACE INTO settings VALUES('electron-owner-atom:demo','thread-user-activity-times-v1','\(String(decoding:blob,as:UTF8.self))')")
            func routed(_ time:Date,_ id:String,_ method:String) -> String {
                iso.string(from:time) + " info [AppServerConnection] response_routed conversationId=\(id) errorCode=null method=\(method) requestId=test"
            }
            for i in 0..<5 {
                try append(log,routed(sent,ids[i],i == 1 ? "turn/steer" : "turn/start"))
                try append(log,progress(-2500,ids[i]))
            }
            try append(log,routed(replayTime.addingTimeInterval(-2400),ids[3],"thread/readState/update"))
            try append(log,routed(replayTime.addingTimeInterval(-2400),ids[4],"turn/interrupt"))
            try append(log,progress(-200,ids[5]))
            let long = Scanner(home:desktopHome,clock:{replayTime})
            _ = long.pollDesktop(force:true)
            precondition(long.scan().isEmpty && long.running == [.codex:3])
            replayTime.addTimeInterval(3600)
            try append(log,progress(-1,ids[0]))
            try append(log,routed(replayTime.addingTimeInterval(-1),ids[1],"turn/interrupt"))
            try fm.setAttributes([.modificationDate:replayTime],ofItemAtPath:log.path)
            _ = long.pollDesktop()
            precondition(long.scan().isEmpty && long.running == [.codex:2])
            replayTime.addTimeInterval(5000)
            _ = long.pollDesktop()
            precondition(long.running == [.codex:1])
            let unreadState = try JSONSerialization.data(withJSONObject:["unreadByIdentity":["account":[host+":home":[ids[0]]]]])
            exec("INSERT OR REPLACE INTO settings VALUES('global','electron-thread-read-state-v1','\(String(decoding:unreadState,as:UTF8.self))')")
            let ended = long.pollDesktop(force:true)!
            precondition(ended.hits.count == 1 && long.running.isEmpty)
            precondition(long.notices(ended.hits).codex.completed == [DesktopThread(host:host,id:ids[0])])
            try fm.removeItem(at:log)
            record(stamp,false)
            print("PASS SSH long turns across restart, read, interrupt, renewal, expiry and completion")
        }
        if CommandLine.arguments.contains("--latency") {
            let timing = Scanner(home:desktopHome)
            let startedAt = Date()
            let latency = DispatchSemaphore(value:1)
            let watch = Watcher(scanner:timing) { feed,_,_,active,_,notices in
                let elapsed = Date().timeIntervalSince(startedAt)
                if active[.codex] == 1 && elapsed > 0.8 && latency.wait(timeout:.now()) == .success {
                    print("SSH activation latency (s)",elapsed-1.0)
                }
                if feed.isEmpty && notices.completed.count == 1 && notices.unread == notices.completed && active[.codex] == nil {
                    print("SSH finish latency (s)",elapsed-2.0);exit(0)
                }
            }
            watch.start()
            DispatchQueue.main.asyncAfter(deadline:.now()+1) { record(stamp+1000,false) }
            DispatchQueue.main.asyncAfter(deadline:.now()+2) { record(stamp+1000,true) }
            DispatchQueue.main.asyncAfter(deadline:.now()+5) { exit(1) }
            withExtendedLifetime(watch) { dispatchMain() }
        }
        if CommandLine.arguments.contains("--question-latency") {
            let timing = Scanner(home:desktopHome)
            let path = timing.root(.codex).appendingPathComponent("2026/12/15/rollout-question.jsonl")
            try append(path,header)
            try append(path,begin)
            let now = Date()
            var sawQuestion = false
            let watch = Watcher(scanner:timing) { feed,_,_,active,waiting,_ in
                precondition(feed.isEmpty)
                if waiting[.codex] == 1 {
                    precondition(active[.codex] == nil)
                } else {
                    precondition(waiting.isEmpty && active[.codex] == 1)
                }
                let elapsed = Date().timeIntervalSince(now)
                if waiting[.codex] == 1 && !sawQuestion {
                    print("Question latency (s)",elapsed-1.4)
                    sawQuestion = true
                } else if sawQuestion && waiting.isEmpty {
                    precondition(elapsed >= 2.6)
                    print("Answer latency (s)",elapsed-2.6);exit(0)
                }
            }
            watch.start()
            DispatchQueue.main.asyncAfter(deadline:.now()+1.4) { try! append(path,ask+"\n"+ack) }
            DispatchQueue.main.asyncAfter(deadline:.now()+2.6) { try! append(path,answer(0)+"\n"+answer(1)) }
            DispatchQueue.main.asyncAfter(deadline:.now()+7) {exit(1)}
            withExtendedLifetime(watch) {dispatchMain()}
        }
        if CommandLine.arguments.contains("--local-latency") {
            let timing = Scanner(home:desktopHome)
            let path = timing.root(.codex).appendingPathComponent("2026/12/15/rollout-live.jsonl")
            try append(path,header)
            let now = Date()
            let watch = Watcher(scanner:timing) { feed,_,_,active,_,_ in
                let elapsed = Date().timeIntervalSince(now)
                if active[.codex] == 1 && elapsed > 1.3 {
                    print("Local activation latency (s)",elapsed-1.4)
                }
                if feed == [.codex] && active[.codex] == nil {
                    print("Local finish latency (s)",elapsed-2.4);exit(0)
                }
            }
            watch.start()
            DispatchQueue.main.asyncAfter(deadline:.now()+1.4) { try! append(path,begin) }
            DispatchQueue.main.asyncAfter(deadline:.now()+2.4) { try! append(path,done.replacingOccurrences(of:"1",with:"2")) }
            DispatchQueue.main.asyncAfter(deadline:.now()+6) {exit(1)}
            withExtendedLifetime(watch) {dispatchMain()}
        }
        if CommandLine.arguments.contains("--watch") {
            let watch = Watcher(scanner: scanner) { feed, _, _, _, _, notices in
                if feed.isEmpty && notices.completed == [DesktopThread(host:"claude-code",id:"local_333")] { print("PASS live filesystem event"); exit(0) }
            }
            watch.start()
            DispatchQueue.main.asyncAfter(deadline:.now() + 1.6) {
                try! append(code,stop.replacingOccurrences(of:"local_111",with:"local_333"))
            }
            DispatchQueue.main.asyncAfter(deadline:.now() + 7) { print("no FSEvent within 7s"); exit(1) }
            withExtendedLifetime(watch) { dispatchMain() }
        }
    }
}
