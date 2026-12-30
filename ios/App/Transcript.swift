import SwiftUI

private struct Bottom: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct Transcript: View {
    let chat: Dialogue
    let fontSize: Double
    let typing: Bool
    let desktop: () -> Void
    @State private var following = true

    var body: some View {
        GeometryReader { viewport in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment:.leading,spacing:24) {
                        if chat.partial {
                            Button("在共享窗口查看更早消息",action:desktop)
                                .font(.footnote).frame(maxWidth:.infinity)
                        }
                        if chat.messages.isEmpty {
                            VStack(spacing:18) {
                                Spark().fill(clay).frame(width:45,height:45)
                                Text("有什么可以帮你？").font(.system(size:27,weight:.medium,design:.serif))
                            }.frame(maxWidth:.infinity,minHeight:viewport.size.height*0.82)
                        }
                        ForEach(chat.messages) { message in
                            MessageView(message:message,size:fontSize,desktop:desktop).equatable()
                        }
                        Color.clear.frame(height:1).id("end")
                            .background(GeometryReader { geo in
                                Color.clear.preference(key:Bottom.self,value:geo.frame(in:.named("reader")).maxY)
                            })
                    }.padding(.horizontal,21).padding(.top,14)
                }
                .coordinateSpace(name:"reader")
                .scrollDismissesKeyboard(.interactively)
                .onAppear { proxy.scrollTo("end",anchor:.bottom) }
                .onPreferenceChange(Bottom.self) { y in
                    let near = y <= viewport.size.height + 75
                    if following != near { following = near }
                }
                .onChange(of:chat.messages.last?.parts) { _,_ in
                    if following { proxy.scrollTo("end",anchor:.bottom) }
                }
                .onChange(of:viewport.size.height) { _,_ in
                    if following && typing { proxy.scrollTo("end",anchor:.bottom) }
                }
                .overlay(alignment:.bottom) {
                    if !following {
                        Button {
                            withAnimation(.snappy) { proxy.scrollTo("end",anchor:.bottom) }
                        } label: {
                            Image(systemName:"arrow.down").font(.body.weight(.medium)).foregroundStyle(.primary)
                                .frame(width:41,height:41).background(.white,in:Circle())
                                .overlay(Circle().stroke(.black.opacity(0.10),lineWidth:0.6))
                                .shadow(color:.black.opacity(0.1),radius:4,y:1)
                        }.accessibilityLabel("回到最新消息").padding(.bottom,7)
                    }
                }
            }
        }
    }
}

private struct MessageView: View, Equatable {
    let message: Dialogue.Message
    let size: Double
    let desktop: () -> Void
    @State private var expanded = false
    @State private var copied = false

    static func == (lhs: MessageView, rhs: MessageView) -> Bool {
        lhs.message == rhs.message && lhs.size == rhs.size
    }

    var body: some View {
        if message.user {
            HStack(alignment:.top,spacing:0) {
                Spacer(minLength:26)
                if message.plainText.isEmpty {
                    Button("在远程窗口查看附件",systemImage:"paperclip",action:desktop)
                } else {
                    Text(verbatim:message.plainText)
                        .font(.system(size:size - 1)).lineSpacing(4).textSelection(.enabled)
                        .fixedSize(horizontal:false,vertical:true)
                        .padding(.horizontal,16).padding(.vertical,12)
                        .background(Color(red:0.928,green:0.922,blue:0.902),in:RoundedRectangle(cornerRadius:21))
                }
            }
        } else {
            VStack(alignment:.leading,spacing:13) {
                let activity = message.parts.filter { $0.first == "activity" }.compactMap(\.last)
                if !activity.isEmpty {
                    DisclosureGroup(isExpanded:$expanded) {
                        VStack(alignment:.leading,spacing:8) {
                            ForEach(activity.indices,id:\.self) { i in
                                Text(verbatim:activity[i]).frame(maxWidth:.infinity,alignment:.leading)
                            }
                        }.padding(.vertical,7)
                    } label: {
                        Label("工具活动 · \(activity.count)",systemImage:"terminal")
                    }.font(.subheadline).foregroundStyle(.secondary).tint(.secondary)
                }
                ForEach(message.parts.indices,id:\.self) { i in
                    let p = message.parts[i]
                    if p.count == 2 && p[0] != "activity" {
                        if p[0] == "code" {
                            ScrollView(.horizontal) {
                                Text(verbatim:p[1]).font(.system(size:size-3,design:.monospaced))
                                    .textSelection(.enabled).padding(14)
                            }.background(.black.opacity(0.04),in:RoundedRectangle(cornerRadius:12))
                        } else {
                            Text(verbatim:p[1])
                                .font(.system(size:size+(p[0]=="title" ? 2:0),weight:p[0]=="title" ? .bold:.regular,design:.serif))
                                .lineSpacing(6).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                        }
                    }
                }
                if message.plainText.isEmpty {
                    Button("查看远程内容",systemImage:"macwindow",action:desktop)
                }
                HStack(spacing:1) {
                    Spark().fill(clay).frame(width:23,height:23).padding(.trailing,7)
                    Button {
                        UIPasteboard.general.setItems([["public.utf8-plain-text":message.plainText]],
                                                     options:[.localOnly:true])
                        copied = true
                        Task { try? await Task.sleep(for:.seconds(1.6)); copied = false }
                    } label: {
                        Image(systemName:copied ? "checkmark":"doc.on.doc").frame(width:44,height:40)
                    }.accessibilityLabel(copied ? "已复制" : "复制回复").disabled(message.plainText.isEmpty)
                    Button(action:desktop) {
                        Image(systemName:"macwindow").frame(width:44,height:40)
                    }.accessibilityLabel("在远程窗口查看")
                }.font(.system(size:16)).foregroundStyle(.secondary).buttonStyle(.plain)
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }
}

struct Spark: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let radius = min(rect.width,rect.height)/2
        for i in 0..<12 {
            let angle = CGFloat(i)*(.pi/6) + 0.08
            let spoke = CGRect(x:-radius*0.09,y:-radius*(i.isMultiple(of:2) ? 1:0.84),
                               width:radius*0.18,height:radius*1.1)
            p.addRoundedRect(in:spoke,cornerSize:CGSize(width:radius*0.09,height:radius*0.09),
                             transform:CGAffineTransform(translationX:rect.midX,y:rect.midY).rotated(by:angle))
        }
        return p
    }
}
