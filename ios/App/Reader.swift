import SwiftUI

@MainActor
final class Reader: ObservableObject {
    enum Transition { case newChat, firstReply }
    @Published private(set) var transition: Transition?
    @Published private(set) var chat: Dialogue?
    @Published private(set) var hint = "正在连接共享窗口…"
    @Published private(set) var busy = false
    @Published private(set) var hiddenID: Int?
    @Published var warning = ""
    @Published var refresh = 0
    @Published var draft = ""
    @Published var drawer = false
    @Published var remote = false
    @Published var loadingHistory = false
    private var tag: String?
    private var openedHere = false
    private var drafts: [String:String] = [:]

    func poll(_ link: Link) async {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-previewChat") {
            chat = ProcessInfo.processInfo.arguments.contains("-previewNew") ? Dialogue.previewNew : Dialogue.preview
            drawer = ProcessInfo.processInfo.arguments.contains("-previewHistory")
            link.current = .tailcat
            link.status = Route.tailcat.rawValue
            return
        }
        #endif
        let version = link.revision
        var delay = 0
        var retries = 0
        while !Task.isCancelled && !remote && version == link.revision {
            do {
                if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
                if busy { delay = 160; continue }
                let (route, result) = try await link.transport.request(Request(tag: tag, reader: true))
                try Task.checkCancellation()
                guard link.revision == version else { return }
                if busy { delay = 150; continue }
                if link.current != route { link.current = route; link.status = route.rawValue }
                if result.status == 204 { delay = transition == nil ? 850 : 180; continue }
                tag = nil
                if result.status == 409 {
                    let response = String(decoding:result.body,as:UTF8.self)
                    // The primary pane is briefly empty between /new and /chat.
                    if response == "unsupported", transition != nil || retries < 4 {
                        retries += 1
                        delay = 180
                        continue
                    }
                    hiddenID = response == "hidden" ? Int(result.headers["x-pv-id"] ?? "") : nil
                    hint = hiddenID != nil ? "窗口已最小化" : response == "closed" ? "请在 Linux 桌面打开 Claude" : "当前页面适合在远程窗口查看"
                    rememberDraft()
                    chat = nil
                    delay = 1800
                    continue
                }
                guard result.headers["content-type"]?.hasPrefix("application/json") == true else {
                    hint = "此窗口暂不支持原生阅读"
                    return
                }
                let data = try JSONDecoder().decode(Dialogue.self, from: result.body)
                retries = 0
                if chat?.thread != data.thread {
                    rememberDraft()
                    draft = drafts.removeValue(forKey:data.thread) ?? ""
                }
                hiddenID = nil
                chat = data
                tag = result.headers["etag"]
                delay = transition == nil ? 300 : 180
            } catch {
                if Task.isCancelled || version != link.revision { return }
                link.current = nil
                if case PVError.denied = error {
                    hint = "请检查配对凭据"
                    chat = nil
                    drawer = false
                    drafts.removeAll()
                    draft = ""
                    tag = nil
                } else {
                    hint = "网络中断，正在重连…"
                }
                link.status = hint
                delay = 1800
            }
        }
    }

    private func rememberDraft() {
        guard let chat else { return }
        drafts[chat.thread] = draft.isEmpty ? nil : draft
        draft = ""
    }

    private func perform(_ link: Link, request: Request, isReply: Bool = false) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer {
            busy = false
            tag = nil
            refresh += 1
        }
        do {
            let (_, result) = try await link.transport.request(request)
            if result.status == 204 { return true }
        } catch {}
        warning = isReply ? "未确认发送。请先在远程窗口核对草稿和消息，避免重复发送。" : "共享窗口已变化或连接中断，请刷新后重试。"
        return false
    }

    func wake(_ link: Link) async {
        guard let hiddenID, let data = try? JSONSerialization.data(withJSONObject:["id":hiddenID,"action":"wake"]),
              let req = try? Request(data:data) else { return }
        _ = await perform(link, request:req)
    }

    func send(_ link: Link) async {
        let text = draft.trimmingCharacters(in:.whitespacesAndNewlines)
        guard transition == nil, let chat, chat.canWrite, chat.hasDraft != true,
              !text.isEmpty, text.unicodeScalars.count <= 128,
              !text.contains(where:\.isNewline), let req = try? chat.input("reply", text:text) else { return }
        if await perform(link, request:req, isReply:true) {
            draft = ""
            if chat.isNew == true {
                transition = .firstReply
                await waitForPage(newChat:false)
            }
        }
    }

    // Only the poller reads the new page. Never repeat the tap or the first message.
    private func waitForPage(newChat: Bool) async {
        defer { transition = nil }
        for _ in 0..<80 {
            guard let chat, !Task.isCancelled, !remote else { return }
            if chat.isNew == newChat { return }
            try? await Task.sleep(for:.milliseconds(100))
        }
        warning = newChat ? "还没看到新对话，请检查连接后再试。" : "正在等待首条消息同步，请先核对对话，避免重复发送。"
    }

    func openHistory(_ link: Link) async {
        guard transition == nil else { return }
        drawer = true
        guard let chat, !chat.sidebar, let req = try? chat.input("sidebar",open:true) else { return }
        loadingHistory = true
        defer { loadingHistory = false }
        openedHere = await perform(link, request:req)
        if openedHere {
            for _ in 0..<30 {
                if self.chat?.sidebar == true || !drawer { break }
                try? await Task.sleep(for:.milliseconds(100))
            }
        }
        if !drawer { await closeHistory(link) }
    }

    func closeHistory(_ link: Link) async {
        drawer = false
        guard openedHere, !busy, let chat, let req = try? chat.input("sidebar",open:false) else { return }
        openedHere = false
        _ = await perform(link, request:req)
    }

    func select(_ target: String, _ link: Link) async {
        guard let chat, !busy, transition == nil else { return }
        if target == "new" {
            if chat.isNew == true { await closeHistory(link); return }
            guard let req = try? chat.input("selectChat",target:"new") else { return }
            drawer = false
            transition = .newChat
            let ok = await perform(link,request:req)
            await closeHistory(link)
            if ok { await waitForPage(newChat:true) }
            else { transition = nil }
            return
        }
        if chat.thread == target { await closeHistory(link); return }
        guard let req = try? chat.input("selectChat",target:target) else { return }
        if await perform(link,request:req) {
            if chat.pages?.contains(target) == true {
                remote = true
                drawer = false
                openedHere = false
            } else {
                await closeHistory(link)
            }
        }
    }
}
