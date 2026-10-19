import AppKit

// One Avenger per live Claude Code / Codex session. Working = animated, idle = still and dimmed.
struct Agent { let id: String, kind: String, name: String, busy: Bool, started: Double }

enum AgentScan {
    static func claude() -> [Agent] {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/sessions")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { url in
            guard let d = try? Data(contentsOf: url), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let pid = j["pid"] as? Int32, kill(pid, 0) == 0 else { return nil } // stale file for a dead session
            let name = (j["name"] as? String) ?? ((j["cwd"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } ?? "claude")
            return Agent(id: "claude:\(pid)", kind: "Claude", name: name, busy: (j["status"] as? String) == "busy",
                         started: (j["startedAt"] as? Double) ?? 0)
        }
    }

    static func codex() -> [Agent] { // Codex has no status file, so CPU use stands in for "working"
        let ps = run("/bin/ps", ["-Ao", "pid=,pcpu=,lstart=,comm="])
        return ps.split(separator: "\n").compactMap { line -> Agent? in
            let f = line.split(separator: " ", omittingEmptySubsequences: true)
            guard f.count >= 8, URL(fileURLWithPath: String(f[7...].joined(separator: " "))).lastPathComponent == "codex",
                  let pid = Int32(f[0]), let cpu = Double(f[1]) else { return nil }
            let cwd = run("/usr/sbin/lsof", ["-a", "-p", "\(pid)", "-d", "cwd", "-Fn"]).split(separator: "\n").first { $0.hasPrefix("n") }
            let name = cwd.map { URL(fileURLWithPath: String($0.dropFirst())).lastPathComponent } ?? "codex"
            return Agent(id: "codex:\(pid)", kind: "Codex", name: name, busy: cpu > 1.5, started: Double(pid))
        }
    }

    static func run(_ exe: String, _ args: [String]) -> String {
        let p = Process(), out = Pipe(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return String(decoding: d, as: UTF8.self)
    }
}

final class AvengersView: NSView {
    // The original six. Hawkeye and Black Widow join once their sprites exist in sprites/.
    static let roster: [(name: String, sprite: Sprite)] = [
        ("Iron Man", Sprite("marvel_ironman")), ("Captain America", Sprite("marvel_cap")), ("Thor", Sprite(frames: ["marvel_thor_1", "marvel_thor_2", "marvel_thor_3"], delay: 0.35)),
        ("Hulk", Sprite("marvel_hulk")), ("Hawkeye", Sprite("marvel_hawkeye")), ("Black Widow", Sprite("marvel_widow")),
    ].filter { !$0.1.frames.isEmpty }
    var agents: [Agent] = [], hero: [String: Int] = [:], clock = 0.0, scanning = false, ticks = 0

    func tick() {
        clock += 1 / 30; ticks += 1
        if ticks % 60 == 1 && !scanning { // rescan every 2 s off the main thread
            scanning = true
            DispatchQueue.global(qos: .utility).async {
                let a = (AgentScan.claude() + AgentScan.codex()).sorted { $0.started < $1.started }
                DispatchQueue.main.async { self.update(a); self.scanning = false }
            }
        }
        needsDisplay = true
    }

    func update(_ a: [Agent]) {
        agents = a
        hero = hero.filter { k, _ in a.contains { $0.id == k } } // a finished session frees its hero
        for g in a where hero[g.id] == nil {
            let used = Set(hero.values)
            hero[g.id] = Self.roster.indices.first { !used.contains($0) } ?? (hero.count % max(1, Self.roster.count))
        }
    }

    override func draw(_ r: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        NSGraphicsContext.current?.imageInterpolation = .high
        let small: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8), .foregroundColor: NSColor(white: 0.75, alpha: 1)]
        if agents.isEmpty || Self.roster.isEmpty {
            ("No agents running" as NSString).draw(at: CGPoint(x: 8, y: 10), withAttributes: small); return
        }
        let slot = bounds.width / CGFloat(agents.count)
        for (i, g) in agents.enumerated() {
            guard let h = hero[g.id] else { continue }
            let sprite = Self.roster[h].sprite, x0 = CGFloat(i) * slot + 4
            let frame = g.busy ? sprite.frame(at: clock) : sprite.frames.first
            if let img = frame {
                let sc = 29 / sprite.maxHeight, rc = NSRect(x: x0, y: 0, width: CGFloat(img.width) * sc, height: CGFloat(img.height) * sc)
                if g.busy { // pulsing glow under a working hero, orange for Claude, green for Codex
                    let c = g.kind == "Claude" ? NSColor.systemOrange : .systemGreen
                    c.withAlphaComponent(0.35 + 0.25 * sin(clock * 5)).setFill()
                    NSBezierPath(ovalIn: NSRect(x: rc.minX + 2, y: 0, width: rc.width - 4, height: 4)).fill()
                }
                ctx.setAlpha(g.busy ? 1 : 0.45); ctx.draw(img, in: rc); ctx.setAlpha(1)
                let tx = x0 + min(sprite.maxWidth * sc, slot * 0.55) + 3 // fixed, so the label doesn't jitter
                let a: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 8), .foregroundColor: g.kind == "Claude" ? NSColor.systemOrange : .systemGreen]
                (String(g.name.prefix(14)) as NSString).draw(at: CGPoint(x: tx, y: 16), withAttributes: a)
                ((g.busy ? "working" : "idle") as NSString).draw(at: CGPoint(x: tx, y: 5), withAttributes: small)
            }
        }
    }
}
