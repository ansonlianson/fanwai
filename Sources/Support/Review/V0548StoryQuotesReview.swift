#if DEBUG && targetEnvironment(simulator)
import SwiftUI

/// Simulator review for the story body with quotes (0.5.48). Two stories from the 12-01 live run,
/// drawn by the same `StoryQuotedBody` the 此刻 reader uses. Only `--ui-story-quotes` reaches it.
struct V0548StoryQuotesReview: View {
    @State private var sharing: ShareContent?
    private static let whistle = Story(
        id: "review-whistle", entityID: "apple:song:1537521030", title: "",
        body: "miwa去了山形县的地区预选赛现场，坐在看台上看高中足球的比赛。她后来回忆，那里三年级的球员输了这场就要引退，可直到最后一刻还在追球。\n\n“不只是场上的球员，还有教练、经理、来加油的同班同学，所有人都把心意放在那片球场上，那种热度我强烈地感受到了。”她说，那就想写一首站在为球队加油的那些人视角上的歌。\n\n真正给她落点的，是另一幕：终场哨响的一刻，输球的选手低垂着头放声大哭。看着他们，她想传达的不是“到此为止”，而是“从这里才是开始”。“比赛也许输了，但他们拿到了重要的宝物。”",
        source: Source(title: "PTT網頁版", url: "https://www.pttweb.cc/bbs/SonyJpGirls/M.1351849814.A.022"),
        quotes: [
            .init(translation: "不只是场上的球员，还有教练、经理、来加油的同班同学，所有人都把心意放在那片球场上，那种热度我强烈地感受到了。",
                  original: "グランドに立つ選手だけでなく、監督やマネージャー、試合の応援に集まった同級生たち、そんな選手の努力を間近で見てきた人たちみんながそのグランドに想いを込めている熱さを強く感じたので",
                  speaker: "miwa", sourceTitle: "PTT網頁版"),
            .init(translation: "比赛也许输了，但他们拿到了重要的宝物。", original: "試合には負けたかもしれないけど、大切な宝物を手に入れた人だからって。",
                  speaker: "miwa", golden: true, sourceTitle: "PTT網頁版"),
        ])
    private static let azzurro = Story(
        id: "review-end-of-day", entityID: "apple:song:6764282378", title: "",
        body: "《At the End of the Day》收在T-SQUARE的专辑《VOYAGE》里，作曲一栏写着亀山修哉。这张专辑里，坂东慧写了四首，长谷川雄一和亀山修哉各写两首；可到了排练阶段，亀山自己提出把一首曲子撤掉。他说的是「Azzurro」：「试着实际出声演奏后，曲子变得太整齐了，和样带的印象不一样，所以是我提出希望先撤掉它。」\n\n撤下之后，录音日程临时又加了一场，他们只留下旋律动机，用流行的编曲重新弹了一遍，一下就对了。而收在专辑里的九首歌，直到录音当天才全部凑齐。",
        source: Source(title: "mora", url: "https://mora.jp/topics/interview/t-square_interview_202605/2/"),
        quotes: [.init(translation: "试着实际出声演奏后，曲子变得太整齐了，和样带的印象不一样，所以是我提出希望先撤掉它。",
                       original: "プリプロで実際に音を出してみると、なんだか曲がまとまりすぎてしまった。デモのイメージと異なる楽曲に仕上がりそうだったので、一度ボツにしてほしいと僕から頼みました。",
                       speaker: "亀山修哉", sourceTitle: "mora")])
    private let work = ShareWork(id: "apple:song:1537521030", title: "ホイッスル〜君と過ごした日々〜", creator: "miwa", kind: .song, kindName: "歌曲", detail: "", artwork: "welcome-umimachi-record")

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header("ホイッスル〜君と過ごした日々〜", "miwa")
                StoryQuotedBody(story: Self.whistle, links: StoryTextLinks(story: Self.whistle), size: 16, onName: { _ in },
                                onShare: { _ in }, onShareGolden: { quote in sharing = ShareCapture.golden(Self.whistle, quote: quote, readingWork: work) })
                    .padding(.top, 16)
                Rectangle().fill(ArtworkPalette.tx3.opacity(0.3)).frame(height: 0.5).padding(.vertical, 36)
                header("At the End of the Day", "T-SQUARE")
                StoryQuotedBody(story: Self.azzurro, links: StoryTextLinks(story: Self.azzurro), size: 16, onName: { _ in })
                    .padding(.top, 16)
            }
            .padding(.horizontal, 26).padding(.top, 70).padding(.bottom, 60)
        }
        .background(ShopNowPage.base.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .sharePreview($sharing)
    }
    private func header(_ title: String, _ artist: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 26, weight: .semibold)).foregroundStyle(ArtworkPalette.tx)
            Text(artist).font(.system(size: 14)).foregroundStyle(ArtworkPalette.tx2)
        }
    }
}
#endif
