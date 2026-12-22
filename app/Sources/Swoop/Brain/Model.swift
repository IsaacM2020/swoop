import Foundation

struct Ask { var said: String; var done: [String]; var earlier: [String]; var screen: String; var image: Data?; var nudge = ""; var before = "" }

protocol Brain: Sendable {
    /// The answer, one command at a time, as each line arrives.
    func answer(_ a: Ask, strong: Bool) -> AsyncThrowingStream<Command, Error>
}

enum BrainError: Error { case overBudget, http(Int, String), noKey }

/// Any OpenAI-style server. Address, key and models come from Settings.
final class CloudBrain: Brain, @unchecked Sendable {
    let base: URL, fast: String, strong: String
    /// OpenRouter takes extra fields (which server, true price, thinking off). Other servers may refuse them.
    private let router: Bool
    private let key: String, system: String, budget: Budget
    let tally = Tally()
    private let net: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        return URLSession(configuration: c)
    }()

    /// One AI, many companies serving it, from $0.02 to $0.90 per million tokens. These two were the fastest of 16 tried on 22 Dec (bench/servers.py),
    /// cost about $0.05 to $0.09, and remember a screen they have already read, which makes the next read nearly free.
    static let servers = ["pearl-research/fp4", "sail-research/fp4"]

    init(budget: Budget, apps: [String] = []) throws {
        let c = Settings.read()
        guard let k = c["SWOOP_API_KEY"], !k.isEmpty else { throw BrainError.noKey }
        base = URL(string: c["SWOOP_BASE_URL"] ?? "") ?? URL(string: "https://openrouter.ai/api/v1/")!
        fast = c["SWOOP_FAST_MODEL"] ?? "deepseek/deepseek-v4.1-flash-1214"; strong = c["SWOOP_STRONG_MODEL"] ?? "openai/gpt-6.1-terra"
        router = base.host?.hasSuffix("openrouter.ai") == true || c["SWOOP_ROUTER"] == "yes"
        key = k; self.budget = budget
        guard let u = Bundle.main.url(forResource: "prompt", withExtension: "txt") ?? Self.devPrompt, let s = try? String(contentsOf: u, encoding: .utf8) else { throw BrainError.http(0, "prompt.txt is missing") }
        system = apps.isEmpty ? s : s + "\nApps on this Mac: " + apps.sorted().joined(separator: ", ")
    }
    private static var devPrompt: URL? { URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../prompt.txt").standardized }

    /// Open the connection before the first word, so the first command doesn't pay for it.
    func warm() { var r = URLRequest(url: base); r.httpMethod = "HEAD"; net.dataTask(with: r).resume() }

    func answer(_ a: Ask, strong hard: Bool) -> AsyncThrowingStream<Command, Error> {
        AsyncThrowingStream { out in
            let job = Task {
                do {
                    guard budget.left else { throw BrainError.overBudget }
                    let model = hard ? strong : fast
                    // the screen first and the words last: the server remembers everything up to the first difference, and only the words changed
                    var text = a.screen + "\n\n"
                    if !a.earlier.isEmpty { text += "Earlier requests: \(a.earlier.suffix(4).joined(separator: " / "))\n" }
                    if !a.before.isEmpty { text += "Said just before this, and nothing was done for it: \(a.before)\n" }
                    text += "Already done: \(a.done.isEmpty ? "nothing" : a.done.suffix(12).joined(separator: "; "))\n"
                    if !a.nudge.isEmpty { text += a.nudge + "\n" }
                    text += "Request: \(a.said)"
                    var content: Any = text
                    if let img = a.image {
                        content = [["type": "text", "text": text], ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + img.base64EncodedString()]]]
                    }
                    let route: [String: Any] = hard ? ["sort": "latency"] : ["order": Self.servers, "max_price": ["prompt": 0.16, "completion": 0.7]]
                    var body: [String: Any] = [
                        "model": model, "stream": true, "max_tokens": 700, "temperature": 0, "stream_options": ["include_usage": true],
                        "messages": [["role": "system", "content": system], ["role": "user", "content": content]]]
                    if router { body["usage"] = ["include": true]; body["reasoning"] = hard ? ["effort": "low"] : ["enabled": false]; body["provider"] = route }
                    // counted before it is sent and corrected after: a call dropped halfway still cost money
                    let guess = tally.guess(model, chars: text.count + system.count, image: a.image != nil), chars = text.count + system.count, race = Race()
                    let one: @Sendable (Data, Int) async throws -> Void = { [self] sent, me in
                        budget.add(guess); tally.sent(guess)
                        var req = URLRequest(url: base.appendingPathComponent("chat/completions"))
                        req.httpMethod = "POST"
                        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
                        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                        req.httpBody = sent
                        let (bytes, resp) = try await net.bytes(for: req)
                        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                        guard code == 200 else {
                            var why = ""
                            for try await l in bytes.lines { why += l; if why.count > 200 { break } }
                            throw BrainError.http(code, String(why.prefix(200)))
                        }
                        var buf = "", ended = false
                        func flush(_ last: Bool) {
                            while !ended, let nl = buf.firstIndex(of: "\n") {
                                let line = String(buf[..<nl]); buf = String(buf[buf.index(after: nl)...])
                                if let c = Command.parse(line) { out.yield(c); ended = c.ends }
                            }
                            if last, !ended, let c = Command.parse(buf) { out.yield(c) }
                        }
                        for try await l in bytes.lines {
                            guard l.hasPrefix("data: "), let d = try? JSONSerialization.jsonObject(with: Data(l.dropFirst(6).utf8)) as? [String: Any] else { continue }
                            if let ch = (d["choices"] as? [[String: Any]])?.first, let t = (ch["delta"] as? [String: Any])?["content"] as? String, !t.isEmpty {
                                guard race.mine(me) else { throw CancellationError() }          // the other server spoke first
                                buf += t; flush(false)
                            }
                            if let u = d["usage"] as? [String: Any], let i = u["prompt_tokens"] as? Int {
                                let real = u["cost"] as? Double ?? guess, c = (u["prompt_tokens_details"] as? [String: Any])?["cached_tokens"] as? Int ?? 0
                                budget.add(real - guess); tally.finished(model, guess: guess, real: real, tokens: i, cached: c, chars: chars, server: d["provider"] as? String ?? "?")
                            }
                        }
                        if race.mine(me) { flush(true) }
                    }
                    let first = try JSONSerialization.data(withJSONObject: body)
                    var other = body; other["provider"] = ["order": Array(Self.servers.reversed()), "max_price": ["prompt": 0.16, "completion": 0.7]] as [String: Any]
                    let second = hard || !router ? nil : try JSONSerialization.data(withJSONObject: other)
                    try await withThrowingTaskGroup(of: Bool.self) { g in
                        g.addTask { do { try await one(first, 1); return race.won(1) } catch { if race.asked, !race.won(1), !Task.isCancelled { return false }; throw error } }
                        if let second {
                            g.addTask {
                                try await Task.sleep(for: .seconds(2))
                                guard race.ask() else { return false }
                                self.tally.askedTwice()
                                do { try await one(second, 2); return race.won(2) } catch { return false }       // only a helper: its own trouble is not his
                            }
                        }
                        while let won = try await g.next() { if won { break } }
                        g.cancelAll()
                    }
                    guard race.spoken || Task.isCancelled else { throw URLError(.timedOut) }
                    out.finish()
                } catch { out.finish(throwing: error) }
            }
            out.onTermination = { _ in job.cancel() }
        }
    }
}

/// Two servers may be asked the same thing. The first to say a word is the only one listened to.
final class Race: @unchecked Sendable {
    private let lock = NSLock()
    private var winner = 0, second = false
    func mine(_ n: Int) -> Bool { lock.lock(); defer { lock.unlock() }; if winner == 0 { winner = n }; return winner == n }
    func won(_ n: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return winner == n }
    /// Ask a second server? Only while nobody has said anything.
    func ask() -> Bool { lock.lock(); defer { lock.unlock() }; second = winner == 0; return second }
    var asked: Bool { lock.lock(); defer { lock.unlock() }; return second }
    var spoken: Bool { lock.lock(); defer { lock.unlock() }; return winner != 0 }
}

/// What the AI cost today. Stops at the cap.
final class Budget: @unchecked Sendable {
    static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Swoop")
    private let file: URL, lock = NSLock()
    private var days: [String: Double]
    let cap: Double
    init(cap: Double = 1.0, file: URL = Budget.folder.appendingPathComponent("spend.json")) {
        self.cap = cap; self.file = file
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        days = (try? JSONDecoder().decode([String: Double].self, from: Data(contentsOf: file))) ?? [:]
    }
    private var key: String { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: Date()) }
    var today: Double { lock.lock(); defer { lock.unlock() }; return days[key] ?? 0 }
    var left: Bool { today < cap }
    func add(_ usd: Double) {
        lock.lock(); defer { lock.unlock() }
        days[key] = max(0, (days[key] ?? 0) + usd)
        try? JSONEncoder().encode(days).write(to: file)
    }
}

/// Counts calls and true prices. A call that is dropped halfway never reports its price, so it is counted at what calls like it cost.
final class Tally: @unchecked Sendable {
    private let lock = NSLock()
    private var rate: [String: Double] = [:]                                  // dollars per character sent, learnt from finished calls
    private(set) var calls = 0, ended = 0, tokens = 0, cached = 0, dollars = 0.0, servers: [String: Int] = [:]
    func guess(_ model: String, chars: Int, image: Bool) -> Double {
        lock.lock(); defer { lock.unlock() }
        return Double(chars) * (rate[model] ?? (model.contains("terra") ? 4e-7 : 1.3e-8)) + (image ? 0.002 : 0)
    }
    private(set) var twice = 0
    func askedTwice() { lock.lock(); twice += 1; lock.unlock() }
    func sent(_ g: Double) { lock.lock(); calls += 1; dollars += g; lock.unlock() }
    func finished(_ model: String, guess: Double, real: Double, tokens t: Int, cached c: Int, chars: Int, server: String) {
        lock.lock(); defer { lock.unlock() }
        ended += 1; tokens += t; cached += c; dollars += real - guess; servers[server, default: 0] += 1
        let r = real / Double(max(1, chars)); rate[model] = rate[model].map { $0 * 0.9 + r * 0.1 } ?? r
    }
    var line: String { String(format: "%d calls (%d dropped halfway, %d asked a second server), %d tokens read, %d%% from memory, $%.5f, servers %@", calls, calls - ended, twice, tokens, tokens == 0 ? 0 : cached * 100 / tokens, dollars, servers.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")) }
}

/// Your own key and server, in a file only you can read. Nothing is built into the app.
enum Settings {
    static let file = Budget.folder.appendingPathComponent("settings.env")
    static let starter = """
    # Swoop settings. Save, then quit Swoop and open it again.
    SWOOP_API_KEY=
    # Any OpenAI-style server. It must end with a slash.
    SWOOP_BASE_URL=https://openrouter.ai/api/v1/
    SWOOP_FAST_MODEL=deepseek/deepseek-v4.1-flash-1214
    SWOOP_STRONG_MODEL=openai/gpt-6.1-terra
    # yes: this server also takes OpenRouter's extra fields (provider, usage, reasoning)
    SWOOP_ROUTER=no

    """
    static func make() {
        try? FileManager.default.createDirectory(at: Budget.folder, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: Data(starter.utf8), attributes: [.posixPermissions: 0o600]) }
    }
    /// The file, with the environment on top.
    static func read() -> [String: String] {
        parse((try? String(contentsOf: file, encoding: .utf8)) ?? "").merging(ProcessInfo.processInfo.environment.filter { $0.key.hasPrefix("SWOOP_") && !$0.value.isEmpty }) { $1 }
    }
    static func parse(_ t: String) -> [String: String] {
        var o: [String: String] = [:]
        for l in t.split(separator: "\n") where !l.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
            let p = l.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'\r\t")) }
            if p.count == 2, !p[1].isEmpty { o[p[0]] = p[1] }
        }
        return o
    }
}
