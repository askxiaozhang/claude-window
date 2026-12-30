// Compile with App/Reader.swift and Shared/*.swift, without App/Bridge.swift.
// Exercise the real reader with an offline link and no pairing information.
import Foundation

@MainActor final class Link {
    var revision = 0
    var current: Route?
    var status = ""
    var transport: Link { self }
    var actions: [String] = []
    var thread = "existing"
    var transitioning = false
    var reject = false

    func request(_ req: Request) async throws -> (Route, Reply) {
        if let body = req.data {
            let input = try JSONSerialization.jsonObject(with:body) as! [String:Any]
            precondition(input["thread"] as? String == thread)
            let action = input["action"] as! String
            actions.append(action)
            if reject { return (.lan,try Reply(409,[:],Data())) }
            if action == "selectChat" {
                precondition(input["to"] as? String == "new")
                thread = "new"
            } else {
                precondition(action == "reply" && input["text"] as? String == "首条消息")
                thread = "created"
            }
            transitioning = true
            return (.lan,try Reply(204,[:],Data()))
        }
        if transitioning {
            transitioning = false
            return (.lan,try Reply(409,[:],Data("unsupported".utf8)))
        }
        let page: [String:Any] = [
            "id":3,"size":[1000,900],"thread":thread,"title":"","model":"Sonnet",
            "threads":[],"messages":[],"hasDraft":false,"isNew":thread=="new",
            "sidebar":false,"canWrite":true,"canNew":false,"partial":false
        ]
        let headers = ["content-type":"application/json","x-pv-id":"3"]
        return (.lan,try Reply(200,headers,JSONSerialization.data(withJSONObject:page)))
    }
}

@main struct VerifyNew {
    @MainActor static func main() async throws {
        let reader = Reader(), link = Link()
        let poll = Task { await reader.poll(link) }
        defer { poll.cancel() }
        for _ in 0..<50 where reader.chat == nil { try await Task.sleep(for:.milliseconds(20)) }
        precondition(reader.chat?.thread == "existing")
        reader.draft = "保留旧草稿"
        await reader.select("new",link)
        precondition(reader.chat?.isNew == true && reader.draft.isEmpty && reader.warning.isEmpty)
        precondition(!reader.drawer && !reader.remote && reader.transition == nil)
        await reader.select("new",link)
        precondition(link.actions == ["selectChat"])
        reader.draft = "首条消息"
        link.reject = true
        await reader.send(link)
        precondition(!reader.warning.isEmpty && reader.draft == "首条消息")
        link.reject = false
        reader.warning = ""
        await reader.send(link)
        precondition(reader.chat?.thread == "created" && reader.draft.isEmpty)
        precondition(!reader.remote && reader.warning.isEmpty && reader.transition == nil)
        precondition(link.actions == ["selectChat","reply","reply"])
        print("Passed native new chat, draft isolation, rejected send, explicit send, transient 409 and first thread transition.")
    }
}
