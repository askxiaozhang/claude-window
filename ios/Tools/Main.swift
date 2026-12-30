import Foundation
import CryptoKit
import TailcatKit

@main struct Tool {
    struct Settings: Decodable {
        let home: String
        let tailcat: String?
        let backup: String?
    }

    static func main() async {
        do { try await run() }
        catch { print("Pairing failed. Check the origin, DER CA, password, optional routes and existing files."); exit(1) }
    }

    static func run() async throws {
        umask(0o077)
        let base = URL(fileURLWithPath:"Private")
        let code = base.appendingPathComponent("unlock.txt")
        let sealed = base.appendingPathComponent("PV.sealed")
        let pub = base.appendingPathComponent("device.pub")
        if CommandLine.arguments.last == "pair" {
            for file in [code,sealed,pub] where FileManager.default.fileExists(atPath:file.path) {
                throw PVError.pairing
            }
            let settings = try JSONDecoder().decode(Settings.self,from:Data(contentsOf:base.appendingPathComponent("site.json")))
            let address = settings.tailcat.flatMap { TailcatAddress(rawValue:$0) }
            guard settings.tailcat == nil || address != nil, let line = readLine(), !line.isEmpty else {
                throw PVError.pairing
            }
            let config = Pairing(identity:try Identity.generate(),address:address,password:line,
                                 home:settings.home,backup:settings.backup,
                                 anchor:try Data(contentsOf:base.appendingPathComponent("lan-ca.der")))
            let secret = SymmetricKey(size:.bits128)
            let box = try AES.GCM.seal(JSONEncoder().encode(config),using:secret).combined!
            let key = secret.withUnsafeBytes { Data($0) }
            _ = try Pairing.unlock(box,using:key)
            try Data((key.base64EncodedString()+"\n").utf8).write(to:code,options:.withoutOverwriting)
            try Data(config.identity.publicKey.rawValue.utf8).write(to:pub,options:.withoutOverwriting)
            try box.write(to:sealed,options:.withoutOverwriting)
            print("Paired. Keep Private/unlock.txt separate from the app.")
            return
        }
        guard CommandLine.arguments.last == "check" else { throw PVError.pairing }
        let key = try String(contentsOf:code,encoding:.utf8).trimmingCharacters(in:.whitespacesAndNewlines)
        guard let data = Data(base64Encoded:key) else { throw PVError.pairing }
        let config = try Pairing.unlock(Data(contentsOf:sealed),using:data)
        let transport = Transport(config)
        for route in [Route.lan,.tailcat,.tailscale] where config.supports(route) {
            await transport.reset(route,wifi:route == .lan)
            do {
                let (_, response) = try await transport.request(Request(reader:true))
                print(route.rawValue, response.status)
            } catch {
                print(route.rawValue, "unavailable")
            }
        }
        await transport.stop()
    }
}
