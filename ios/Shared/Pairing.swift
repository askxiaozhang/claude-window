import Foundation
import CryptoKit
import Security
import TailcatKit

enum PVError: Error {
    case pairing, invalidResponse, denied, stale, offline
}

struct Pairing: Codable, Sendable {
    let identity: Identity
    let address: TailcatAddress?
    let password: String
    let home: String
    let backup: String?
    let anchor: Data

    func supports(_ route: Route) -> Bool {
        switch route {
        case .auto, .lan: true
        case .tailcat: address != nil
        case .tailscale: backup != nil
        }
    }

    private static func host(_ origin: String) throws -> String {
        guard let parts = URLComponents(string:origin), parts.scheme == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.path.isEmpty, parts.fragment == nil, parts.query == nil,
              parts.url?.absoluteString == origin, (1...65535).contains(parts.port ?? 443),
              origin.utf8.allSatisfy({ $0 > 32 && $0 < 127 }) else { throw PVError.pairing }
        return host.lowercased()
    }

    static func unlock(_ box: Data, using key: Data) throws -> Pairing {
        guard key.count == 16 else { throw PVError.pairing }
        let clear = try AES.GCM.open(AES.GCM.SealedBox(combined: box), using: SymmetricKey(data: key))
        let pair = try JSONDecoder().decode(Pairing.self, from: clear)
        let home = try host(pair.home)
        if let backup = pair.backup {
            let other = try host(backup)
            guard other != home, other.hasSuffix(".ts.net") else { throw PVError.pairing }
        }
        if let address = pair.address { _ = try address.parse() }
        guard !pair.password.isEmpty, SecCertificateCreateWithData(nil, pair.anchor as CFData) != nil
        else { throw PVError.pairing }
        return pair
    }
}
