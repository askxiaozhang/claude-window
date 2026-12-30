import Foundation

struct Dialogue: Decodable {
    struct Thread: Decodable, Identifiable {
        let id, title: String
        let pinned: Bool?
    }
    struct Message: Decodable, Identifiable, Equatable {
        let id: String
        let user: Bool
        let parts: [[String]]
        var plainText: String {
            parts.compactMap { $0.first == "activity" ? nil : $0.last }.joined(separator: "\n\n")
        }
    }
    let id: Int
    let size: [Int]
    let title, model, thread: String
    let threads: [Thread]
    let pages: [String]?
    let hasDraft: Bool?
    let messages: [Message]
    let canWrite, canNew, sidebar, partial: Bool
    var isNew: Bool? = nil

    func input(_ action: String, text: String? = nil, target: String? = nil, open: Bool? = nil) throws -> Request {
        var body: [String:Any] = ["action":action, "id":id, "size":size, "thread":thread]
        body["text"] = text
        body["to"] = target
        body["open"] = open
        return try Request(data: JSONSerialization.data(withJSONObject: body))
    }
}
