import SwiftUI

// MARK: - Stillingar

extension AppTab {
    var title: String {
        switch self {
        case .vit: "VIT"
        case .shows: "Sendingar"
        case .live: "Beinleiðis"
        case .search: "Leita"
        case .settings: "Stillingar"
        }
    }
}

struct SettingsView: View {
    @State private var order = TabOrder.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            Text("Raðfylgja").font(.title3.weight(.semibold))
            Text("Appin byrjar á síðuni, sum stendur ovast. Trýst á eina síðu fyri at flyta hana upp.")
                .foregroundStyle(.secondary)
            VStack(spacing: 20) {
                ForEach(Array(order.tabs.enumerated()), id: \.element) { index, tab in
                    Button {
                        withAnimation { order.moveForward(tab) }
                    } label: {
                        HStack(spacing: 24) {
                            Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary)
                            Text(tab.title)
                            Spacer()
                            if index == 0 {
                                Label("Startsíða", systemImage: "house.fill")
                            } else {
                                Label("Flyt upp", systemImage: "arrow.up").foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .focusSection()
            Spacer()
        }
        .frame(width: 1100, alignment: .leading)
        .padding(.top, 40)
        .frame(maxWidth: .infinity)
    }
}
