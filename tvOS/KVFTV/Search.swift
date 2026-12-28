import KVFKit
import SwiftUI

struct SearchView: View {
    @State private var query = ""
    @State private var vit: [VitShow] = []
    @State private var shows: [Show] = []
    @State private var failure: String?
    @State private var loading = true

    private let vitColumns = Array(repeating: GridItem(.flexible(), spacing: 50), count: 4)
    private let showColumns = Array(repeating: GridItem(.flexible(), spacing: 40), count: 3)

    var body: some View {
        NavigationStack {
            ScrollView { results.padding(.horizontal, 80).padding(.vertical, 40) }
                .searchable(text: $query, prompt: "Leita í VIT og Sendingum")
                .navigationDestination(for: VitShow.self) { VitShowView(show: $0) }
                .navigationDestination(for: Show.self) { ShowView(show: $0) }
        }
        .task { await load() }
    }

    @ViewBuilder private var results: some View {
        let vitHits = vit.filter { matchesSearch($0.title, query) }
        let showHits = shows.filter { matchesSearch($0.title, query) }

        if let failure, vit.isEmpty, shows.isEmpty {
            LoadingState(message: failure) { await load() }
        } else if query.trimmingCharacters(in: .whitespaces).isEmpty {
            Text("Skriva heitið á eini sending.").foregroundStyle(.secondary)
        } else if vitHits.isEmpty, showHits.isEmpty {
            if loading {
                ProgressView()
            } else {
                Text("Eingin sending passar til »\(query)«.").foregroundStyle(.secondary)
            }
        } else {
            VStack(alignment: .leading, spacing: 50) {
                if !vitHits.isEmpty {
                    VStack(alignment: .leading, spacing: 30) {
                        Text("VIT").font(.title3.weight(.semibold))
                        LazyVGrid(columns: vitColumns, spacing: 50) {
                            ForEach(vitHits) { VitLink(show: $0) }
                        }
                    }
                    .focusSection()
                }
                if !showHits.isEmpty {
                    VStack(alignment: .leading, spacing: 30) {
                        Text("Sendingar").font(.title3.weight(.semibold))
                        LazyVGrid(columns: showColumns, spacing: 30) {
                            ForEach(showHits) { ShowTextLink(show: $0) }
                        }
                    }
                    .focusSection()
                }
            }
        }
    }

    /// Either half is worth searching without the other.
    private func load() async {
        loading = true
        failure = nil
        async let vitLoad = KVFService.shared.vitShows()
        async let showLoad = KVFService.shared.catalogue()
        do { vit = try await vitLoad } catch { failure = loadFailureMessage(error) }
        do { shows = try await showLoad.filter { $0.kind == .tv } } catch { failure = loadFailureMessage(error) }
        loading = false
    }
}
