import KVFKit
import SwiftUI

// MARK: - Beinleiðis

/// KVF Sjónvarp first and largest, with what is on and what comes later; then KVF's
/// other channels; then everyone else's radio.
struct LiveBrowseView: View {
    @State private var router = Router.shared

    private let main = liveLineup[0]
    private var kvf: [Channel] { liveLineup.dropFirst().filter { ChannelLogo.isKVF($0) } }
    private var others: [Channel] { liveLineup.filter { !ChannelLogo.isKVF($0) } }

    var body: some View {
        NavigationStack(path: $router.livePath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 44) {
                    HStack(alignment: .top, spacing: 60) {
                        Button { router.playing = .live(main) } label: { MainChannel(channel: main) }
                            .buttonStyle(.card)
                        LaterToday(channel: main)
                    }
                    .focusSection()

                    LazyVGrid(columns: columns(3), spacing: 34) {
                        ForEach(kvf) { channel in
                            Button { router.playing = .live(channel) } label: {
                                WideCard(title: channel.name, subtitle: sending(channel) ?? channel.tagline) {
                                    ChannelLogo(channel: channel)
                                        .frame(width: 112, height: 112)
                                        .clipShape(RoundedRectangle(cornerRadius: 16))
                                }
                            }
                            .buttonStyle(.card)
                        }
                        NavigationLink(value: Kind.radio) {
                            WideCard(title: "Útvarpsskrá", subtitle: "Útvarp Føroya") {
                                Image(systemName: "calendar").font(.system(size: 54)).frame(width: 112)
                            }
                        }
                        .buttonStyle(.card)
                    }
                    .focusSection()

                    VStack(alignment: .leading, spacing: 24) {
                        SectionTitle("Aðrar útvarpsstøðir")
                        LazyVGrid(columns: columns(6), spacing: 34) {
                            ForEach(others) { channel in
                                Button { router.playing = .live(channel) } label: {
                                    ChannelLogo(channel: channel).frame(height: 170)
                                }
                                .buttonStyle(.card)
                                .accessibilityLabel(channel.name)
                            }
                        }
                    }
                    .focusSection()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 30)
            }
            .scrollClipDisabled()
            .background {
                RadialGradient(
                    colors: [kvfRed.opacity(0.45), .clear], center: .init(x: 0.2, y: 0.3),
                    startRadius: 0, endRadius: 1100)
                    .background(pageBackground)
                    .ignoresSafeArea()
            }
            // The guide's value is the kind of channel it covers.
            .navigationDestination(for: Kind.self) { GuideView(kind: $0) }
        }
        .task { await OnAir.shared.follow() }
    }

    private func columns(_ count: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 34), count: count)
    }

    private func sending(_ channel: Channel) -> String? {
        let (now, next) = OnAir.shared.nowAndNext(on: channel)
        if let now { return "Nú: \(now.title)" }
        return next.map { "Kl. \($0.time): \($0.title)" }
    }
}

private struct MainChannel: View {
    let channel: Channel

    var body: some View {
        let (now, next) = OnAir.shared.nowAndNext(on: channel)

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                HStack(spacing: 22) {
                    ChannelLogo(channel: channel)
                        .frame(width: 88, height: 88)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    Text(channel.name).font(.system(size: 32, weight: .bold))
                }
                Spacer()
                Label("Spæl", systemImage: "play.fill")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(kvfRed)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
                    .background(.white, in: Capsule())
            }
            Spacer()
            Text(now?.title ?? next?.title ?? "Beinleiðis")
                .font(.system(size: 66, weight: .heavy))
                .lineLimit(2)
                .minimumScaleFactor(0.6)
            if let subtitle = (now ?? next)?.subtitle, !subtitle.isEmpty {
                Text(subtitle).font(.system(size: 28)).lineLimit(1).opacity(0.85)
            }
            Spacer()
            HStack(spacing: 24) {
                if let now {
                    Text(now.time)
                    if let next, let progress = OnAir.shared.progress(on: channel) {
                        Capsule().fill(.white.opacity(0.3))
                            .overlay(alignment: .leading) {
                                GeometryReader { Capsule().fill(.white).frame(width: $0.size.width * progress) }
                            }
                            .frame(height: 10)
                        Text(next.time)
                    }
                } else if let next {
                    Text("Byrjar kl. \(next.time)")
                }
            }
            .font(.system(size: 26, weight: .semibold))
            .monospacedDigit()
        }
        .foregroundStyle(.white)
        .padding(44)
        .frame(width: 1040, height: 430, alignment: .leading)
        .background(LinearGradient(
            colors: [kvfRed, Color(red: 0.4, green: 0.07, blue: 0.12)],
            startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

private struct LaterToday: View {
    let channel: Channel

    var body: some View {
        // The one on the big card when nothing is on yet is not repeated here.
        let started = OnAir.shared.nowAndNext(on: channel).now != nil
        let later = OnAir.shared.upcoming(on: channel).dropFirst(started ? 0 : 1).prefix(3)

        VStack(alignment: .leading, spacing: 0) {
            if !later.isEmpty {
                SectionTitle("Seinni í dag").padding(.bottom, 16)
                ForEach(later) { entry in
                    Divider()
                    HStack(spacing: 28) {
                        Text(entry.time).monospacedDigit().foregroundStyle(.secondary)
                        Text(entry.title).fontWeight(.semibold).lineLimit(1)
                    }
                    .font(.system(size: 28))
                    .padding(.vertical, 18)
                }
            }
            NavigationLink(value: Kind.tv) { Label("Sjónvarpsskrá", systemImage: "calendar") }
                .padding(.top, 24)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct WideCard<Icon: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let icon: () -> Icon

    var body: some View {
        HStack(spacing: 24) {
            icon()
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 31, weight: .bold))
                Text(subtitle).font(.system(size: 24)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 26)
        .frame(maxWidth: .infinity)
        .frame(height: 164)
        .background(Color.white.opacity(0.1))
    }
}

/// A station's logo on the backdrop it was drawn for. Some are dark, some are white,
/// so no single card colour suits them all.
struct ChannelLogo: View {
    let channel: Channel
    /// Room around the logo, for shapes that cut the corners.
    var inset: CGFloat = 0

    /// KVF's channels have no logos of their own and share the company's.
    static func isKVF(_ channel: Channel) -> Bool { ChannelLogo(channel: channel).art.name == "kvf" }

    var body: some View {
        Image("Logos/\(art.name)")
            .resizable()
            .scaledToFit()
            .frame(maxWidth: 250, maxHeight: art.name == "kvf" ? 150 : 110)
            .padding(inset)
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
