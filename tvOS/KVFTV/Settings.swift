import SwiftUI

// MARK: - Stillingar

extension AppTab {
    var title: String {
        switch self {
        case .home: "Heim"
        case .vit: "VIT"
        // KVF's own names for its television and radio programmes.
        case .shows: "Sjón"
        case .radio: "Ljóð"
        case .live: "Beinleiðis sjónvarp"
        case .liveRadio: "Beinleiðis útvarp"
        case .favorites: "Yndis"
        case .search: "Leita"
        case .settings: "Stillingar"
        case .lock: "Læst"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house"
        case .vit: "face.smiling"
        case .shows: "rectangle.stack"
        case .radio: "headphones"
        case .live: "tv"
        case .liveRadio: radioSymbol
        case .favorites: "heart"
        case .search: "magnifyingglass"
        case .settings: "gearshape"
        case .lock: "lock.fill"
        }
    }
}

struct SettingsView: View {
    @State private var order = TabOrder.shared
    @State private var setting = LookSetting.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 60) {
                looks
                pages
                ChildModeSettings()
            }
            .frame(width: 1100, alignment: .leading)
            .padding(.vertical, 40)
            .frame(maxWidth: .infinity)
        }
        .scrollClipDisabled()
    }

    private var looks: some View {
        VStack(alignment: .leading, spacing: 30) {
            Text("Útsjónd").font(.title3.weight(.semibold))
            VStack(spacing: 20) {
                ForEach(Look.allCases) { look in
                    Button { setting.look = look } label: {
                        HStack(spacing: 24) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(look.title)
                                Text(look.summary).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if look == setting.look { Image(systemName: "checkmark") }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .accessibilityAddTraits(look == setting.look ? .isSelected : [])
                }
            }
            .focusSection()
        }
    }

    private var pages: some View {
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
        }
    }
}
