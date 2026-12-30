#if DEBUG && targetEnvironment(simulator)
import Foundation
import TailcatKit

@MainActor enum PreviewData {
    static let link = Link(Pairing(identity:try! Identity.generate(), address:nil, password:"", home:"https://preview.invalid", backup:nil, anchor:Data()))
}

extension Dialogue {
    static let previewNew = Dialogue(
        id:0,size:[1200,1158],title:"",model:"Sonnet 5.6 Extra",thread:"new",
        threads:preview.threads,pages:preview.pages,hasDraft:false,messages:[],
        canWrite:true,canNew:true,sidebar:true,partial:false,isNew:true)

    static let preview = Dialogue(
        id:0,size:[1200,1158],title:"移动端阅读体验",model:"Sonnet 5.6",thread:"1",
        threads:["设计规范与灵感","移动端阅读体验","卡片布局与夜间主题","组件的键盘导航","城市漫游指南","如何优化首屏加载","小屏幕的留白","设计稿细节复核","页面滚动与长文本"].enumerated().map {
            Thread(id:String($0.offset),title:$0.element,pinned:$0.offset == 0)
        },
        pages:["projects","artifacts","explore","plugins","chats"],hasDraft:false,
        messages:[
            Message(id:"m1",user:true,parts:[["body","手机上读长对话时，怎样让文字清晰、滑动更顺手？"]]),
            Message(id:"m2",user:false,parts:[["activity","检查布局"],["activity","复核字号"],
                ["body","可以把正文和历史列表交给手机直接排版。字号和行距都能按屏幕宽度调整，中文和英文也能自然换行。"],
                ["title","阅读时保持位置"],
                ["body","往上翻到一半时，即使有新回复，也可以继续读当前这段。想看最新消息时，点下方的箭头就能回到末尾。"]])
        ],canWrite:true,canNew:true,sidebar:true,partial:false)
}
#endif
