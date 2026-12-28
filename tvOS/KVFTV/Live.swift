import KVFKit
import SwiftUI

// MARK: - Beinleiðis

struct LiveBrowseView: View {
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 50), count: 4)

    @State private var router = Router.shared

    var body: some View {
        NavigationStack(path: $router.livePath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 60) {
                    guides
                    section(.tv)
                    section(.radio)
                }
                .padding(.horizontal, 80)
                .padding(.vertical, 40)
            }
            // The guide's value is the kind of channel it covers.
            .navigationDestination(for: Kind.self) { GuideView(kind: $0) }
        }
        .task { await OnAir.shared.follow() }
    }

    private var guides: some View {
        VStack(alignment: .leading, spacing: 30) {
            Text("Skrá").font(.title3.weight(.semibold))
            LazyVGrid(columns: columns, spacing: 50) {
                guideLink("Sjónvarpsskrá", .tv)
                guideLink("Útvarpsskrá", .radio)
            }
        }
        .focusSection()
    }

    private func guideLink(_ title: String, _ kind: Kind) -> some View {
        NavigationLink(value: kind) {
            Label(title, systemImage: "calendar")
                .font(.callout)
                .frame(maxWidth: .infinity, minHeight: 90)
                .background(Color(white: 0.16))
        }
        .buttonStyle(.card)
    }

    private func section(_ kind: Kind) -> some View {
        VStack(alignment: .leading, spacing: 30) {
            Text(kind.faroese).font(.title3.weight(.semibold))
            LazyVGrid(columns: columns, spacing: 50) {
                ForEach(liveLineup.filter { $0.kind == kind }) { channel in
                    Button { Router.shared.playing = .live(channel) } label: { ChannelCard(channel: channel) }
                        .buttonStyle(.card)
                }
            }
        }
        // Lets focus move between sections whose rows differ in length.
        .focusSection()
    }
}

private struct ChannelCard: View {
    let channel: Channel

    var body: some View {
        VStack(spacing: 0) {
            ChannelLogo(channel: channel)
                .frame(height: 170)
            VStack(spacing: 4) {
                Text(channel.name)
                    .font(.headline)
                    .minimumScaleFactor(0.7)
                if let sending {
                    Text(sending).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: 96)
        }
        .background(Color(white: 0.16))
    }

    /// What is on, or what the day opens with if nothing has started yet.
    private var sending: String? {
        let (now, next) = OnAir.shared.nowAndNext(on: channel)
        if let now { return "Nú: \(now.title)" }
        return next.map { "Kl. \($0.time): \($0.title)" }
    }
}

/// A station's logo on the backdrop it was drawn for. Some are dark, some are white,
/// so no single card colour suits them all.
struct ChannelLogo: View {
    let channel: Channel

    var body: some View {
        Image("Logos/\(art.name)")
            .resizable()
            .scaledToFit()
            .frame(maxWidth: 250, maxHeight: art.name == "kvf" ? 150 : 110)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(art.backdrop)
            .accessibilityHidden(true)
    }

    private var art: (name: String, backdrop: Color) {
        switch channel.id {
        case "fm1", "aldan", "sjey", "lindin": (channel.id, .white)
        case "voxpop": (channel.id, Color(white: 0.1))
        case "nordlysid": (channel.id, Color(red: 11 / 255, green: 148 / 255, blue: 218 / 255))
        // KVF's channels have no logos of their own; the name below tells them apart.
        default: ("kvf", Color(white: 247 / 255))
        }
    }
}
