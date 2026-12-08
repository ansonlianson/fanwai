import SwiftUI

/// The same physical item appears in the paper and on the stand.
struct ClueObject: View {
    let entity: SeedGraph.Entity
    var onStand = false
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            switch entity.kind {
            case .film, .tv, .video, .game:
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 2.5).fill(Color(red:31/255,green:78/255,blue:140/255))
                    let inset: CGFloat = onStand ? 1.6 : 1.5
                    let top: CGFloat = onStand ? 6.5 : 7
                    face.frame(width:w-2*inset,height:h-top-inset).clipped().offset(x:inset,y:top)
                    Text("Blu-ray").font(.system(size:onStand ? 3.6 : 4.6,weight:.bold)).foregroundStyle(.white).offset(x:3,y:onStand ? 1.6 : 1.4)
                }
            case .person, .group:
                ZStack(alignment:.topLeading) {
                    Color(red:248/255,green:244/255,blue:235/255)
                    face.frame(width:w-8,height:h-13).clipped().grayscale(1).offset(x:4,y:4)
                }
            case .book, .manga:
                face.frame(width:w,height:h).clipped().overlay(alignment:.leading) { Color.black.opacity(0.2).frame(width:3) }
            default: face.frame(width:w,height:h).clipped()
            }
        }
        .shadow(color:.black.opacity(onStand ? 0.45 : 0.25),radius:onStand ? 3 : 5,y:onStand ? 3 : 6)
    }
    @ViewBuilder private var face: some View {
        if let image = WorldReview.image(entity.artworkAsset) ?? WorldReview.image(entity.id) {
            Image(uiImage:image).resizable().scaledToFill()
        } else {
            ShopCover(artwork:entity.artworkAsset,title:entity.title,workID:SeedLibraryBridge.workID(entity.id))
        }
    }
    static func size(for entity: SeedGraph.Entity) -> CGSize {
        switch entity.kind {
        case .film, .tv, .video, .game: CGSize(width:45,height:58)
        case .person, .group: CGSize(width:48,height:56)
        case .book, .manga: CGSize(width:42,height:58)
        default: CGSize(width:58,height:58)
        }
    }
}
