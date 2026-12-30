import Foundation

// Standalone transport checks. The executable never uses the deployed device key.
@main struct Verify {
    static func main() async throws {
        let head = "HTTP/1.1 200 OK\r\nConnection: keep-alive\r\nX-PV-ID: 3\r\nContent-Length: 6\r\n\r\n"
        let wire = Data((head+"abcdef").utf8)
        for len in 0..<wire.count {
            let bytes = wire.prefix(len)
            let reply = try Reply.parse(bytes,eof:false)
            precondition(reply == nil)
            do {
                _ = try Reply.parse(bytes,eof:true)
                fatalError("partial content accepted")
            } catch PVError.invalidResponse {}
        }
        let (done,reuse) = try Reply.parse(wire,eof:false)!
        precondition(reuse && done.body == Data("abcdef".utf8))
        let noBody = Data("HTTP/1.1 204 No Content\r\nConnection: keep-alive\r\n\r\n".utf8)
        let empty = try Reply.parse(noBody,eof:false)
        precondition(empty?.0.status == 204 && empty?.1 == true)
        do {
            _ = try Reply.parse(Data("HTTP/1.1 401 Unauthorized\r\nContent-Length: 0\r\n\r\n".utf8),eof:false)
            fatalError("unexpected access")
        } catch PVError.denied {}
        do {
            _ = try Request(tag:"abc\r\nX-PV: 1")
            fatalError("header injection")
        } catch PVError.invalidResponse {}
        print("Verified fragmented reads, early disconnect, keep-alive, HTTP 204, auth refusal and invalid headers.")
    }
}
