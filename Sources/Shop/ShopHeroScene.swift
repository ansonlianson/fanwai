import SwiftUI
import UIKit

/// The lamp and record keep their animation state in the hero alone. Their
/// staged updates never invalidate the article, crate inventory or page menu.
struct ShopHeroScene: View {
    let heroPart: String
    let heroEntity: SeedGraph.Entity
    let catalogID: WorkID
    let k: CGFloat
    let r: CGFloat
    let showsPlaying: Bool
    let reduceMotion: Bool
    var isReading: Bool = false
    var isTabActive: Bool = true
    /// The record standing next to it on the shelf (the one played before), cut by the screen's edge.
    var neighbor: (SeedGraph.Entity, WorkID)? = nil
    @State private var light: Double = 0
    @State private var discOut = false
    @State private var cover = ArtworkPresentation()

    var body: some View {
        scene
            .onAppear { light = showsPlaying ? 1 : 0.3; discOut = showsPlaying }
            .onChange(of: showsPlaying) { _, on in switchLamp(on) }
    }

    /// Layer order is fixed: wall → record → sleeve → ledge lip. Each layer has
    /// an unlit and a lit rendering, so the record stays behind the sleeve.
    /// Both stacks stay mounted (0.5.52, anson 12-01 「封面跟黑胶还是会有闪现跟露出层级」): a stack mounted at
    /// the tap had no cover yet, so its sleeve was see-through and the record showed through it, and the
    /// unlit stack used to drop out the moment `light` was set, mid-fade. Only opacity changes now; the
    /// unlit stack is hidden (not drawn) once the lamp has settled fully on.
    @ViewBuilder private var scene: some View {
        if heroPart == "lp" {
            let tuck = discOut ? 0 : -74 * r
            ZStack(alignment: .topLeading) {
                // Existing 0.5.58 wall artwork.
                Image(uiImage: ShopPlates.shared.image("wall", "now-pbr.jpg"))
                    .resizable().interpolation(.high).scaledToFill()
                    .frame(width: ShopPlates.plateWidth * k, height: 990 * k, alignment: .top)
                    .clipped()
                    .opacity(0.84 + 0.16 * light)
                    .accessibilityHidden(true)
                if let neighbor {
                    WallSleeve(entity: neighbor.0, workID: neighbor.1, size: 624 * k)
                        .brightness(-0.08)
                        .overlay {
                            LinearGradient(colors: [.white.opacity(0.10), .black.opacity(0.14), .black.opacity(0.36)],
                                           startPoint: .leading, endPoint: .trailing)
                        }
                        .background {
                            Rectangle().fill(Color.black.opacity(0.6))
                                .shadow(color: .black.opacity(0.68), radius: 9, x: -4, y: 6)
                        }
                        .offset(x: 1150 * k, y: 262 * k).allowsHitTesting(false).accessibilityHidden(true)
                }
                slotLayer("lp_paused", "disc").opacity(1).offset(x: tuck)
                slotLayer("lp", "disc").opacity(light).offset(x: tuck)
                slotLayer("lp_paused", "hero").opacity(1)
                slotLayer("lp", "hero").opacity(light)
                // Subtle groove contact shadow right where sleeves tuck behind the wooden retaining lip (plate_y = 854).
                LinearGradient(colors: [.clear, Color.black.opacity(0.42)], startPoint: .top, endPoint: .bottom)
                    .frame(width: ShopPlates.plateWidth * k, height: 14 * k)
                    .offset(y: 842 * k)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                // Keep the existing ledge artwork; align its top and physical thickness with the wall view.
                ZStack(alignment: .topLeading) {
                    LinearGradient(colors: [Color.black.opacity(0.66), Color.black.opacity(0.24), .clear],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(width: ShopPlates.plateWidth * k, height: 54 * k)
                        .offset(y: 52 * k)
                    Image(uiImage: ShopPlates.shared.image("wall", "ledge-pbr.jpg"))
                        .resizable().interpolation(.high)
                        .frame(width: ShopPlates.plateWidth * k, height: 54 * k)
                }
                .offset(y: 854 * k)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        } else {
            ZStack(alignment: .topLeading) {
                bgLayer(heroPart)
                slotLayer(heroPart, "hero")
                frontLayer(heroPart)
            }
        }
    }

    /// Playing warms the lamp before drawing the record out. Pausing returns
    /// the record before the lamp dims, preserving the existing staged timing.
    private func switchLamp(_ on: Bool) {
        withAnimation(reduceMotion ? nil : Animation.easeOut(duration: on ? 0.35 : 0.6).delay(on ? 0 : 0.1)) {
            light = on ? 1 : 0.3
        }
        withAnimation(reduceMotion ? nil : Animation.spring(response: on ? 0.75 : 0.55, dampingFraction: on ? 0.85 : 0.92).delay(on ? 0.35 : 0)) {
            discOut = on
        }
    }

    @ViewBuilder private func bgLayer(_ name: String) -> some View {
        if let manifest = ShopPlates.shared.main(name), let background = manifest.bg {
            ShopLayerImage(image: ShopPlates.shared.image(name, background),
                frame: CGRect(x: 0, y: 0, width: manifest.size[0], height: manifest.size[1]), k: k)
        }
    }
    @ViewBuilder private func frontLayer(_ name: String) -> some View {
        if let front = ShopPlates.shared.main(name)?.front {
            ShopLayerImage(image: ShopPlates.shared.image(name, front.over), frame: front.frame.rect, k: k)
        }
    }
    /// A cover and its photographed shell are drawn together, so the lit copy
    /// fully covers the unlit one at every point in the animation.
    @ViewBuilder private func slotLayer(_ name: String, _ slot: String) -> some View {
        if let manifest = ShopPlates.shared.main(name)?.slots[slot] {
            ZStack(alignment: .topLeading) {
                if let quad = manifest.quadPoints {
                    ShopOnQuad(quad: quad.map { CGPoint(x: $0.x * k, y: $0.y * k) }) { _ in
                        ShopCover(artwork: heroEntity.artworkAsset, title: heroEntity.title, workID: catalogID,
                                  face: slot == "disc" ? PrintedFace(kind: .label, title: heroEntity.title) : nil, sharedPresentation: cover)
                            .clipShape(slot == "disc" ? AnyShape(Circle()) : AnyShape(Rectangle()))
                    }
                }
                if let overlay = manifest.over, let frame = manifest.frame {
                    ShopLayerImage(image: ShopPlates.shared.image(name, overlay), frame: frame.rect, k: k)
                }
            }
            .frame(width: ShopPlates.plateWidth * k, height: ShopPlates.plateHeight * k, alignment: .topLeading)
        }
    }
}
