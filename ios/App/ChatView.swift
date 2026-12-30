import SwiftUI

private let ink = Color(red:0.16,green:0.15,blue:0.13)
private let bubble = Color(red:0.935,green:0.93,blue:0.91)

struct Session: View {
    @ObservedObject var link: Link
    @StateObject private var reader = Reader()
    @FocusState private var typing: Bool
    @AppStorage("pv.type") private var size = 18.0
    @State private var settings = false
    @GestureState private var drag: CGFloat = 0

    var body: some View {
        ZStack(alignment:.leading) {
            VStack(spacing:0) {
                if reader.remote {
                    HStack {
                        Button("返回对话",systemImage:"chevron.left") { reader.remote = false }
                        Spacer()
                        Text(link.status).font(.caption).foregroundStyle(.secondary)
                    }.padding(.horizontal).frame(height:44)
                    Conversation(link: link)
                } else if let chat = reader.chat, chat.isNew == true || reader.transition == .newChat {
                    welcome(chat)
                } else {
                    header
                    if let chat = reader.chat {
                        Transcript(chat:chat, fontSize:size, typing:typing) {
                            reader.remote = true
                        }.id(chat.thread)
                        composer(chat)
                    } else {
                        Spacer()
                        VStack(spacing:18) {
                            if reader.hint.contains("连接") { ProgressView() }
                            Text(reader.hint).foregroundStyle(.secondary)
                            if reader.hiddenID != nil {
                                Button("唤回 Claude") { Task { await reader.wake(link) } }
                                    .buttonStyle(.borderedProminent)
                            }
                            Button("查看远程窗口") { reader.remote = true }
                        }
                        Spacer()
                    }
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
                .accessibilityHidden(reader.drawer)
                .task(id:"\(link.revision)-\(reader.refresh)-\(reader.remote)") {
                    if !reader.remote { await reader.poll(link) }
                }
            if reader.drawer {
                Color.black.opacity(0.23).ignoresSafeArea().onTapGesture { close() }
                    .transition(.opacity)
                History(reader:reader,link:link,close:close,settings:{ close(); settings = true })
                    .frame(maxWidth:350)
                    .containerRelativeFrame(.horizontal) { width,_ in min(width * 0.88,350) }
                    .background(paper.ignoresSafeArea().shadow(color:.black.opacity(0.07),radius:20,x:6))
                    .offset(x:drag)
                    .transition(.move(edge:.leading))
                    .simultaneousGesture(DragGesture(minimumDistance:20)
                        .updating($drag) { v,state,_ in
                            if -v.translation.width > abs(v.translation.height)*1.5 {
                                state = min(0,v.translation.width)
                            }
                        }
                        .onEnded { v in
                            if v.predictedEndTranslation.width < -95 && -v.translation.width > abs(v.translation.height)*1.5 { close() }
                        })
            }
        }
        .overlay(alignment:.leading) {
            if !reader.drawer && !reader.remote && reader.chat != nil && reader.transition == nil {
                Color.clear.frame(width:14).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance:20).onEnded { if $0.translation.width > 36 { open() } })
            }
        }
        .animation(.snappy(duration:0.24),value:reader.drawer)
        .tint(clay).foregroundStyle(ink)
        .sheet(isPresented:$settings) { preferences }
        .alert("请核对远程窗口",isPresented:Binding(get:{ !reader.warning.isEmpty },set:{ if !$0 { reader.warning = "" } })) {
            Button("查看窗口") { reader.remote = true }
            Button("关闭",role:.cancel) {}
        } message: { Text(reader.warning) }
    }

    func open() {
        typing = false
        Task { await reader.openHistory(link) }
    }
    func close() { Task { await reader.closeHistory(link) } }

    private func welcome(_ chat: Dialogue) -> some View {
        let pending = reader.transition != nil || reader.busy
        return VStack(spacing:0) {
            HStack {
                Button(action:open) {
                    VStack(alignment:.leading,spacing:6) {
                        Capsule().frame(width:18,height:1.8)
                        Capsule().frame(width:11,height:1.8)
                    }.frame(width:44,height:44).contentShape(Circle())
                }.accessibilityLabel("历史对话").disabled(pending).welcomeControl()
                Spacer()
                Button { typing = false; settings = true } label: {
                    HStack(spacing:12) {
                        HStack(spacing:5) {
                            Circle().fill(link.current == nil ? clay : Color(red:0.22,green:0.51,blue:0.39))
                                .frame(width:7,height:7)
                            Text("CW").font(.system(size:13,weight:.semibold)).foregroundStyle(.secondary)
                        }
                        Image(systemName:"ellipsis").font(.system(size:18,weight:.medium))
                    }.padding(.horizontal,14).frame(height:44)
                }.accessibilityLabel("连接与对话设置，" + link.status).welcomeControl()
            }.buttonStyle(.plain).padding(.horizontal,17).padding(.top,6)
            Spacer(minLength:8)
            ViewThatFits(in:.vertical) {
                VStack(spacing:19) {
                    Spark().fill(Color(red:0.82,green:0.45,blue:0.32))
                        .frame(width:39,height:39).accessibilityHidden(true)
                    Text("What’s on\nyour mind?")
                        .font(.system(size:53,weight:.medium,design:.serif)).tracking(-1.8)
                        .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
                        .fixedSize(horizontal:false,vertical:true)
                        .accessibilityLabel("今天想聊些什么？")
                }.padding(.bottom,27)
                Color.clear.frame(height:1)
            }
            composer(chat, welcome:true)
            Spacer(minLength:8)
            Color.clear.frame(height:typing ? 0 : 50)
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(Color.white.ignoresSafeArea().onTapGesture { typing = false })
        #if DEBUG && targetEnvironment(simulator)
        .onAppear {
            if ProcessInfo.processInfo.arguments.contains("-previewTyping") {
                reader.draft = "帮我规划一次周末旅行"
                typing = true
            }
        }
        #endif
    }

    private var header: some View {
        ZStack {
            Button { settings = true } label: {
                VStack(spacing:2) {
                    HStack(spacing:5) {
                        Text(reader.chat?.title.nonEmpty ?? "Claude").font(.system(size:17,weight:.semibold))
                            .lineLimit(1).truncationMode(.tail)
                        Image(systemName:"chevron.down").font(.system(size:10,weight:.bold)).foregroundStyle(.secondary)
                    }
                    HStack(spacing:5) {
                        Circle().fill(link.current == nil ? clay : Color(red:0.22,green:0.51,blue:0.39)).frame(width:6,height:6)
                        Text(link.current == nil ? "CW · 连接中" : "CW · \(link.status)").font(.caption2).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth:.infinity,minHeight:44)
            }.padding(.horizontal,92).buttonStyle(.plain)
            HStack(spacing:0) {
                Button(action:open) {
                    Image(systemName:"line.3.horizontal").frame(width:44,height:44)
                }.accessibilityLabel("历史对话").disabled(reader.chat == nil)
                Spacer()
                Button { typing = false; Task { await reader.select("new",link) } } label: {
                    Image(systemName:"square.and.pencil").frame(width:44,height:44)
                }.accessibilityLabel("新对话").disabled(reader.chat == nil || reader.busy)
                Button { settings = true } label: {
                    Image(systemName:"ellipsis").frame(width:42,height:44)
                }.accessibilityLabel("更多选项")
            }.font(.system(size:20,weight:.medium)).padding(.horizontal,7).buttonStyle(.plain)
        }.padding(.vertical,3)
    }

    private func composer(_ chat: Dialogue, welcome: Bool = false) -> some View {
        let pending = reader.busy || reader.transition != nil
        let text = reader.draft.trimmingCharacters(in:.whitespacesAndNewlines)
        let count = text.unicodeScalars.count
        let invalid = count > 128 || text.contains(where:\.isNewline)
        let enabled = count>0 && !invalid && !pending && chat.canWrite && chat.hasDraft != true && link.current != nil
        let field = TextField(welcome ? "问问 Claude" : "回复 Claude…",
                              text:reader.transition == .newChat ? .constant("") : $reader.draft,axis:.vertical)
            .font(.system(size:welcome ? 17 : 18)).lineLimit(1...5).focused($typing)
            .padding(.horizontal,welcome ? 0 : 9).padding(.vertical,5)
            .disabled(pending)
        return VStack(alignment:.leading,spacing:7) {
            if reader.transition != nil {
                EmptyView()
            } else if chat.hasDraft == true {
                Button("远端有未发送的草稿，点此查看",systemImage:"doc.text") { reader.remote = true }
                    .font(.caption).foregroundStyle(clay)
            } else if invalid || !chat.canWrite || link.current == nil {
                Text(invalid ? "当前支持单行、最多 128 字符" : !chat.canWrite ? "请在远程窗口查看输入状态" : "网络重连中，仍可阅读对话")
                    .font(.caption).foregroundStyle(clay)
            }
            if !welcome { field }
            HStack(spacing:welcome ? 7 : 10) {
                Menu {
                    Button("在远程窗口操作附件",systemImage:"paperclip") { reader.remote = true }
                    Button("阅读与连接设置",systemImage:"slider.horizontal.3") { settings = true }
                } label: {
                    Image(systemName:"plus").font(.system(size:20,weight:.medium))
                        .frame(width:38,height:38).background(welcome ? .clear : paper,in:Circle())
                }.accessibilityLabel("更多工具").disabled(pending)
                if welcome {
                    field
                } else {
                    Button { settings = true } label: {
                        Text(chat.model.nonEmpty ?? "Claude").lineLimit(1).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength:0)
                }
                if count > 95 && reader.transition == nil { Text("\(count)/128").font(.caption2).foregroundStyle(.secondary) }
                if welcome && count == 0 && !pending {
                    Button { typing.toggle() } label: {
                        Image(systemName:typing ? "keyboard.chevron.compact.down" : "keyboard")
                            .font(.system(size:17)).foregroundStyle(.white).frame(width:38,height:38)
                            .background(ink,in:Circle())
                    }.accessibilityLabel(typing ? "收起键盘" : "开始输入")
                } else {
                    Button {
                        if welcome { typing = false }
                        Task { await reader.send(link) }
                    } label: {
                        Group {
                            if pending { ProgressView().tint(.white) }
                            else { Image(systemName:"arrow.up").font(.system(size:20,weight:.semibold)) }
                        }.foregroundStyle(.white).frame(width:38,height:38)
                            .background(enabled || pending ? (welcome ? ink : clay) : .gray.opacity(0.42),in:Circle())
                    }.accessibilityLabel("发送").disabled(!enabled)
                }
            }
        }.buttonStyle(.plain).padding(welcome ? 9 : 11)
            .background(.white,in:RoundedRectangle(cornerRadius:27,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:27,style:.continuous).stroke(.black.opacity(0.10), lineWidth:0.8))
            .shadow(color:.black.opacity(0.055),radius:9,y:3)
            .padding(.horizontal,welcome ? 19 : 12).padding(.top,6).padding(.bottom,8)
    }

    private var preferences: some View {
        NavigationStack {
            Form {
                Section {
                    Button("查看远程窗口",systemImage:"macwindow") { settings = false; reader.remote = true }
                    LabeledContent("当前模型",value:reader.chat?.model.nonEmpty ?? "Claude")
                    HStack {
                        Text("字").font(.subheadline)
                        Slider(value:$size,in:15...25,step:1).accessibilityLabel("正文字号")
                        Text("字").font(.title2)
                    }
                } footer: { Text("图片、附件、模型切换和其他桌面工具可在远程窗口操作。") }
                Section {
                    Picker("连接方式",selection:$link.selection) {
                        ForEach(link.routes) { Text($0.rawValue).tag($0) }
                    }
                    LabeledContent("当前状态",value:link.status)
                    Button("重新连接",systemImage:"arrow.clockwise") { link.change(); settings = false }
                } footer: { Text("自动模式优先使用局域网，外出时尝试已配置的远程通道。") }
            }.navigationTitle("对话设置").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { settings = false } }
        }.presentationDetents([.medium,.large]).presentationDragIndicator(.visible)
    }
}

private extension View {
    func welcomeControl() -> some View {
        background(.ultraThinMaterial,in:Capsule())
            .overlay(Capsule().stroke(.black.opacity(0.09),lineWidth:0.7))
            .shadow(color:.black.opacity(0.04),radius:8,y:3)
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

private struct History: View {
    @ObservedObject var reader: Reader
    @ObservedObject var link: Link
    let close: () -> Void
    let settings: () -> Void
    @State private var search = ""
    @State private var pinned = true
    @State private var recent = true
    @FocusState private var searching: Bool

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack {
                Text("Claude").font(.system(size:29,weight:.semibold,design:.serif))
                Spacer()
                Button(action:close) { Image(systemName:"sidebar.left").frame(width:44,height:44) }
                    .accessibilityLabel("关闭历史")
            }.padding(.leading,10).padding(.vertical,7)
            HStack(spacing:9) {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索对话",text:$search).focused($searching).submitLabel(.search)
                if searching || !search.isEmpty {
                    Button { search = ""; searching = false } label: {
                        Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)
                    }.accessibilityLabel("清空搜索")
                }
            }.padding(.horizontal,13).frame(height:43).background(bubble,in:RoundedRectangle(cornerRadius:16))
                .padding(.bottom,9)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:1) {
                    if let chat = reader.chat, chat.sidebar {
                        if search.isEmpty {
                            shortcut("新对话","square.and.pencil","new", chat)
                            shortcut("项目","folder","projects", chat)
                            shortcut("资料库","books.vertical","artifacts", chat)
                            shortcut("探索","safari","explore", chat)
                            shortcut("插件","puzzlepiece.extension","plugins", chat)
                            group("置顶",items:chat.threads.filter { $0.pinned == true },isOpen:$pinned)
                            group("最近对话",items:chat.threads.filter { $0.pinned != true },isOpen:$recent)
                        } else {
                            let items = chat.threads.filter { $0.title.localizedCaseInsensitiveContains(search) }
                            if items.isEmpty { Text("没有匹配的对话").foregroundStyle(.secondary).padding() }
                            ForEach(items) { row($0) }
                        }
                        shortcut("全部对话","text.bubble","chats",chat)
                    } else if reader.loadingHistory {
                        ProgressView().frame(maxWidth:.infinity).padding(.top,28)
                    } else {
                        Button("在远程窗口查看历史") { close(); reader.remote = true }.padding()
                    }
                }
                .padding(.bottom,12)
            }.scrollDismissesKeyboard(.immediately)
            Divider()
            Button(action:settings) {
                HStack(spacing:12) {
                    Text("CW").font(.system(size:13,weight:.semibold)).foregroundStyle(.white)
                        .frame(width:34,height:34).background(clay,in:Circle())
                    VStack(alignment:.leading,spacing:2) {
                        Text("Claude Window").font(.subheadline.weight(.semibold))
                        Text(link.status).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Image(systemName:"gearshape").foregroundStyle(.secondary)
                }.padding(.horizontal,9).padding(.vertical,12).contentShape(Rectangle())
            }.accessibilityLabel("连接与阅读设置")
        }.padding(.horizontal,13).buttonStyle(.plain)
    }

    @ViewBuilder
    func shortcut(_ title:String, _ symbol:String, _ target:String, _ chat:Dialogue) -> some View {
        if target == "new" ? chat.canNew : chat.pages?.contains(target) == true {
            Button {
                Task { await reader.select(target,link) }
            } label: {
                HStack(spacing:12) {
                    Image(systemName:symbol).font(.system(size:19)).frame(width:24)
                    Text(title)
                    Spacer()
                    if target != "new" {
                        Image(systemName:"arrow.up.forward").font(.caption).foregroundStyle(.tertiary)
                    }
                }.padding(.horizontal,10).frame(minHeight:45).contentShape(Rectangle())
            }.disabled(reader.busy)
        }
    }

    @ViewBuilder
    func group(_ name:String, items:[Dialogue.Thread], isOpen:Binding<Bool>) -> some View {
        if !items.isEmpty {
            Button {
                withAnimation(.snappy) { isOpen.wrappedValue.toggle() }
            } label: {
                HStack(spacing:7) {
                    Text(name)
                    Image(systemName:"chevron.right").font(.system(size:10,weight:.semibold))
                        .rotationEffect(.degrees(isOpen.wrappedValue ? 90 : 0))
                }.font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    .padding(.leading,11).frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                    .contentShape(Rectangle())
            }.padding(.top,8)
            if isOpen.wrappedValue { ForEach(items) { row($0) } }
        }
    }

    func row(_ item:Dialogue.Thread) -> some View {
        let active = item.id == reader.chat?.thread
        return Button {
            Task { await reader.select(item.id,link) }
        } label: {
            Text(verbatim:item.title).font(.system(size:16,weight:active ? .medium:.regular)).lineLimit(1)
                .padding(.horizontal,11).frame(maxWidth:.infinity,minHeight:45,alignment:.leading)
                .background(active ? bubble : .clear,in:RoundedRectangle(cornerRadius:13))
                .contentShape(Rectangle())
        }.disabled(reader.busy).accessibilityAddTraits(active ? .isSelected : [])
    }
}
