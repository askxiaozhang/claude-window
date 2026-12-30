import Foundation
import Security
import TailcatKit

enum Route: String, CaseIterable, Identifiable {
    case auto = "自动", lan = "局域网", tailcat = "Tailcat", tailscale = "Tailscale"
    var id: String { rawValue }
}

struct Request {
    let data: Data?
    let tag: String?
    let reader: Bool
    var path: String { data == nil ? "/mobile/frame" : "/mobile/input" }
    var method: String { data == nil ? "GET" : "POST" }

    init(data: Data? = nil, tag: String? = nil, reader: Bool = false) throws {
        self.reader = reader
        if let data {
            guard data.count <= 8192, try JSONSerialization.jsonObject(with: data) is [String:Any] else { throw PVError.invalidResponse }
        }
        if let tag {
            guard tag.utf8.count <= 160, tag.utf8.allSatisfy({ 32...126 ~= $0 }) else { throw PVError.invalidResponse }
        }
        self.data = data
        self.tag = tag
    }

    func headers(_ config: Pairing, route: Route) -> [String:String] {
        let login = Data(("pv:" + config.password).utf8).base64EncodedString()
        var h = ["Authorization":"Basic " + login, "X-PV":"1", "X-PV-HD":"1", "Accept-Encoding":"identity"]
        if reader { h["X-PV-Reader"] = "1" }
        if data != nil {
            h["Content-Type"] = "application/json"
            h["Origin"] = route == .tailscale ? config.backup : config.home
        } else if let tag { h["If-None-Match"] = tag }
        return h
    }
}

struct Reply {
    let status: Int
    let headers: [String:String]
    let body: Data

    init(_ status: Int, _ headers: [String:String], _ body: Data) throws {
        if status == 401 || status == 403 { throw PVError.denied }
        guard [200,204,409].contains(status), body.count <= 24*1024*1024,
              status != 200 || Int(headers["x-pv-id"] ?? "") != nil else { throw PVError.invalidResponse }
        self.status = status
        self.headers = headers.filter { $0.key.hasPrefix("x-pv-") || ["etag","content-type"].contains($0.key) }
        self.body = body
    }

    // HTTP/1.0 avoids chunked bodies. Reuse only explicitly persistent,
    // fully framed replies from the private nginx listener.
    static func parse(_ wire: Data, eof: Bool) throws -> (Reply,Bool)? {
        guard let split = wire.range(of: Data("\r\n\r\n".utf8)) else {
            if eof || wire.count >= 16384 { throw PVError.invalidResponse }
            return nil
        }
        guard split.lowerBound < 16384,
              let raw = String(data: wire[..<split.lowerBound], encoding: .utf8) else { throw PVError.invalidResponse }
        var lines = raw.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count >= 2, first[0].hasPrefix("HTTP/1."), let code = Int(first[1]) else { throw PVError.invalidResponse }
        var headers = [String:String]()
        for line in lines {
            guard let i = line.firstIndex(of: ":") else { throw PVError.invalidResponse }
            let key = line[..<i].lowercased()
            if key == "content-length" && headers[key] != nil { throw PVError.invalidResponse }
            headers[key] = line[line.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        guard headers["transfer-encoding"] == nil else { throw PVError.invalidResponse }
        let count = wire.count - split.upperBound
        var expected: Int? = code == 204 ? 0 : nil
        if let field = headers["content-length"] {
            guard let length = Int(field), (0...24*1024*1024).contains(length), code != 204 || length == 0
            else { throw PVError.invalidResponse }
            expected = length
        }
        if let expected {
            if count < expected && !eof { return nil }
            guard count == expected else { throw PVError.invalidResponse }
        } else if !eof { return nil }
        let keep = !eof && headers["connection"]?.lowercased() == "keep-alive"
        return (try Reply(code, headers, wire.subdata(in: split.upperBound..<wire.count)),keep)
    }
}

final class Trust: NSObject, URLSessionTaskDelegate {
    let homeHost: String?
    let backupHost: String?
    let anchor: Data

    init(_ config: Pairing) {
        homeHost = URL(string:config.home)?.host
        backupHost = config.backup.flatMap { URL(string:$0)?.host }
        anchor = config.anchor
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = space.serverTrust else { return completionHandler(.cancelAuthenticationChallenge, nil) }
        if space.host == homeHost {
            // Only this session uses the LAN CA from the authenticated profile.
            guard let root = SecCertificateCreateWithData(nil, anchor as CFData),
                  SecTrustSetAnchorCertificates(trust, [root] as CFArray) == errSecSuccess,
                  SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
                  SecTrustEvaluateWithError(trust, nil)
            else { return completionHandler(.cancelAuthenticationChallenge, nil) }
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else if space.host == backupHost {
            completionHandler(.performDefaultHandling, nil)
        } else { completionHandler(.cancelAuthenticationChallenge, nil) }
    }
}

actor Transport {
    let config: Pairing
    private let session: URLSession
    private var tunnel: TailcatClient?
    private var idle: TailcatKit.Connection?
    private var active: Route?
    private var generation = 0
    private var retry = Date.distantPast
    private var wifi = true
    private var selected: Route = .auto

    init(_ config: Pairing) {
        self.config = config
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.httpShouldSetCookies = false
        cfg.urlCredentialStorage = nil
        cfg.connectionProxyDictionary = [:]
        session = URLSession(configuration: cfg, delegate: Trust(config), delegateQueue: nil)
    }

    func reset(_ selection: Route, wifi: Bool) {
        generation += 1
        self.wifi = wifi
        selected = selection
        active = nil
        retry = .distantPast
        dropTunnel()
    }

    func stop() {
        reset(.auto, wifi: false)
        session.invalidateAndCancel()
    }

    private func dropTunnel() {
        if let conn = idle { idle = nil; Task { await conn.close() } }
        if let client = tunnel { tunnel = nil; Task { await client.close() } }
    }

    func request(_ req: Request) async throws -> (Route,Reply) {
        let epoch = generation
        // A user action may be delivered even if its acknowledgement is lost.
        // Only reads may discover, fail over or retry a route.
        if req.data != nil {
            guard let current = active else { throw PVError.stale }
            let reply = try await perform(req, via: current, probing: false)
            guard epoch == generation, active == current else { throw PVError.stale }
            return (current, reply)
        }
        var routes: [Route] = selected != .auto ? [selected] : (wifi ? [.lan,.tailcat,.tailscale] : [.tailcat,.tailscale])
        if let active, retry > Date() { routes = [active] + routes.filter { $0 != active } }
        for route in routes where config.supports(route) {
            guard epoch == generation else { throw PVError.stale }
            try Task.checkCancellation()
            do {
                let canRedial = route == .tailcat && idle != nil
                let reply: Reply
                do {
                    reply = try await perform(req, via: route, probing: active != route)
                } catch PVError.denied {
                    throw PVError.denied
                } catch {
                    // A stale persistent read may be retried once. This branch
                    // is unreachable for all input, including chat submissions.
                    guard canRedial, generation == epoch else { throw error }
                    try Task.checkCancellation()
                    reply = try await perform(req, via: route, probing: false)
                }
                guard epoch == generation else { throw PVError.stale }
                if route == .lan { dropTunnel() }
                if active != route || retry <= Date() { retry = Date().addingTimeInterval(45) }
                active = route
                return (route, reply)
            } catch PVError.denied {
                if epoch == generation { active = nil }
                throw PVError.denied
            } catch {
                guard epoch == generation else { throw PVError.stale }
                try Task.checkCancellation()
                if route == .tailcat { dropTunnel() }
                if route == active { active = nil }
            }
        }
        throw PVError.offline
    }

    private func perform(_ req: Request, via route: Route, probing: Bool) async throws -> Reply {
        let headers = req.headers(config, route: route)
        if route == .tailcat {
            guard let address = config.address else { throw PVError.offline }
            if tunnel == nil { tunnel = try TailcatClient(address: address, identity: config.identity) }
            guard let client = tunnel else { throw PVError.offline }
            let reading = req.data == nil
            let conn: TailcatKit.Connection
            if reading, let cached = idle {
                idle = nil
                conn = cached
            } else {
                conn = try await client.connect(port: 18645, timeout: .seconds(6))
            }
            var saved = false
            defer { if !saved { Task { await conn.close() } } }
            let policy = reading ? "keep-alive" : "close"
            var message = "\(req.method) \(req.path) HTTP/1.0\r\nHost: 127.0.0.1:18645\r\nConnection: \(policy)\r\n"
            for (name,value) in headers { message += "\(name): \(value)\r\n" }
            if let data = req.data { message += "Content-Length: \(data.count)\r\n" }
            try await conn.send(Data((message + "\r\n").utf8) + (req.data ?? Data()), timeout: .seconds(5))
            var wire = Data()
            let deadline = ContinuousClock.now.advanced(by: .seconds(12))
            while wire.count <= 24*1024*1024 {
                let remaining = ContinuousClock.now.duration(to: deadline)
                guard remaining > .zero else { throw PVError.offline }
                let data = try await conn.receive(timeout: remaining)
                wire.append(data)
                if let (reply, reusable) = try Reply.parse(wire, eof:data.isEmpty) {
                    if reading && reusable && client === tunnel && idle == nil {
                        idle = conn
                        saved = true
                    }
                    return reply
                }
            }
            throw PVError.invalidResponse
        }
        guard let origin = route == .tailscale ? config.backup : config.home,
              let url = URL(string:origin + req.path) else { throw PVError.offline }
        var request = URLRequest(url:url)
        request.httpMethod = req.method
        request.httpBody = req.data
        request.allHTTPHeaderFields = headers
        request.timeoutInterval = probing ? (route == .lan ? 2 : 5) : 10
        let (data,response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw PVError.invalidResponse }
        var fields = [String:String]()
        for (k,v) in http.allHeaderFields { fields[String(describing:k).lowercased()] = String(describing:v) }
        return try Reply(http.statusCode, fields, data)
    }
}
