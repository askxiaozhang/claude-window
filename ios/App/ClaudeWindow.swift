import SwiftUI
import LocalAuthentication
import Security

enum Vault {
    static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Bundle.main.bundleIdentifier ?? "ClaudeWindow",
         kSecAttrAccount as String: "device-v1"]
    }

    static func remember(_ data: Data) throws {
        var item = query
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecValueData as String] = data
        let result = SecItemAdd(item as CFDictionary, nil)
        if result == errSecDuplicateItem {
            guard SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecSuccess
            else { throw PVError.pairing }
        } else if result != errSecSuccess { throw PVError.pairing }
    }

    static func saved() -> Data? {
        var item = query
        item[kSecReturnData as String] = true
        var data: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &data) == errSecSuccess else { return nil }
        return data as? Data
    }
}

@main struct ClaudeWindowApp: App {
    var body: some Scene {
        WindowGroup {
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-previewChat") {
                Session(link: PreviewData.link).background(paper).preferredColorScheme(.light)
            } else { Root() }
            #else
            Root()
            #endif
        }
    }
}

let clay = Color(red:0.69,green:0.29,blue:0.18)
let paper = Color(red:0.98,green:0.976,blue:0.96)

struct Root: View {
    @Environment(\.scenePhase) var phase
    @State private var code = ""
    @State private var link: Link?
    @State private var pairing = Vault.saved() == nil
    @State private var message = ""
    @State private var unlocking = false
    @State private var generation = 0
    @State private var attempted = false

    var body: some View {
        ZStack {
            paper.ignoresSafeArea()
            if let link {
                Session(link: link)
            } else {
                VStack(spacing: 20) {
                    Spacer()
                    Text("CW").font(.system(size:33,weight:.semibold,design:.serif))
                        .foregroundStyle(.white).frame(width:76,height:76)
                        .background(clay, in: RoundedRectangle(cornerRadius:21))
                    Text("Claude Window").font(.system(size:34,weight:.semibold,design:.serif))
                    Text(pairing ? "用 Mac 上的配对码连接共享窗口。" : "解锁以继续使用共享窗口。")
                        .foregroundStyle(.secondary)
                    if pairing {
                        SecureField("粘贴配对码", text:$code)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .padding().background(.white,in:RoundedRectangle(cornerRadius:16))
                    }
                    Button { unlock() } label: {
                        Label(pairing ? "配对并解锁" : "解锁",systemImage:"faceid")
                            .font(.headline).frame(maxWidth:.infinity).padding(.vertical,10)
                    }.buttonStyle(.borderedProminent).tint(clay).disabled(unlocking || (pairing && code.isEmpty))
                    if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(clay) }
                    if !pairing { Button("重新配对") { pairing = true }.font(.footnote) }
                    Spacer()
                    Label("仅连接你的 Linux 共享窗口",systemImage:"lock.shield")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(30).frame(maxWidth:440)
            }
            if phase != .active { paper.ignoresSafeArea() }
        }
        .preferredColorScheme(.light)
        .onAppear { attempt() }
        .onChange(of: phase) { _, new in
            if new == .background {
                generation += 1
                link?.stop()
                link = nil
                code = ""
                attempted = false
            } else if new == .active { attempt() }
        }
    }

    func attempt() {
        guard phase == .active, !attempted, !pairing, link == nil else { return }
        attempted = true
        unlock()
    }

    func unlock() {
        guard !unlocking else { return }
        attempted = true
        unlocking = true
        message = ""
        let version = generation
        Task { @MainActor in
            defer { unlocking = false }
            do {
                let context = LAContext()
                let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "解锁 Claude Window 共享窗口")
                guard ok, generation == version else { return }
                let key = pairing ? Data(base64Encoded: code.trimmingCharacters(in:.whitespacesAndNewlines)) : Vault.saved()
                guard let key, let file = Bundle.main.url(forResource:"PV",withExtension:"sealed") else { throw PVError.pairing }
                let config = try Pairing.unlock(Data(contentsOf:file), using:key)
                if pairing { try Vault.remember(key) }
                pairing = false
                code = ""
                link = Link(config)
            } catch is LAError {
                message = "需要 Face ID 或设备密码才能解锁。"
            } catch {
                pairing = true
                message = "无法配对，请核对这份安装包对应的配对码。"
            }
        }
    }
}
