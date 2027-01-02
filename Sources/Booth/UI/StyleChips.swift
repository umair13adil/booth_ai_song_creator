import SwiftUI

/// The song styles as a row of chips: the common ones, the picked one, and the rest under "More styles" by group.
struct StyleChips: View {
    let picked: Genre
    var height: CGFloat = 36
    let pick: (Genre) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Styles.short(picked: picked), id: \.self) { g in
                Button(g.title) { pick(g) }
                    .buttonStyle(Pill(fill: picked == g ? BoothColor.paper : BoothColor.stage,
                                      text: picked == g ? BoothColor.black : BoothColor.paper,
                                      stroke: picked == g ? nil : BoothColor.line2, height: height))
            }
            Menu {
                ForEach(Styles.families, id: \.family) { f in
                    SwiftUI.Section(f.family.title) {
                        ForEach(f.genres, id: \.self) { g in Button(g.title) { pick(g) } }
                    }
                }
            } label: {
                Label("More styles", systemImage: "chevron.down").font(BoothFont.body(13))
            }
            .menuStyle(.borderlessButton).fixedSize()
        }
    }
}
