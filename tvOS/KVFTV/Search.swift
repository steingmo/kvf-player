import KVFKit
import SwiftUI

struct SearchView: View {
    @State private var query = ""
    @State private var vit: [VitShow] = []
    @State private var shows: [Show] = []
    @State private var failure: String?
    @State private var loading = true

    private var onlyVit: Bool { ChildMode.shared.isOn }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 40), count: 4)

    var body: some View {
        NavigationStack {
            ScrollView { results.padding(.horizontal, 80).padding(.vertical, 40) }
                .searchable(text: $query, prompt: onlyVit ? "Leita í VIT" : "Leita í VIT, Sjón og Ljóð")
                .navigationDestination(for: VitShow.self) { VitShowView(show: $0) }
                .navigationDestination(for: Show.self) { ShowView(show: $0) }
        }
        .task(id: ListAge.shared.turn) { await load() }
    }

    @ViewBuilder private var results: some View {
        let vitHits = vit.filter { matchesSearch($0.title, query) }
        let hits = shows.filter { matchesSearch($0.title, query) }
        let (showHits, radioHits) = (hits.filter { $0.kind == .tv }, hits.filter { $0.kind == .radio })

        if let failure, vit.isEmpty, shows.isEmpty {
            LoadingState(message: failure) { await load() }
        } else if query.trimmingCharacters(in: .whitespaces).isEmpty {
            Text("Skriva heitið á eini sending.").foregroundStyle(.secondary)
        } else if vitHits.isEmpty, hits.isEmpty {
            if loading {
                ProgressView()
            } else {
                Text("Eingin sending passar til »\(query)«.").foregroundStyle(.secondary)
            }
        } else {
            VStack(alignment: .leading, spacing: 50) {
                if !vitHits.isEmpty {
                    VStack(alignment: .leading, spacing: 30) {
                        SectionTitle("VIT")
                        LazyVGrid(columns: columns, spacing: 40) {
                            ForEach(vitHits) { VitLink(show: $0) }
                        }
                    }
                    .focusSection()
                }
                showResults(AppTab.shows.title, showHits)
                showResults(AppTab.radio.title, radioHits)
            }
        }
    }

    @ViewBuilder
    private func showResults(_ title: String, _ hits: [Show]) -> some View {
        if !hits.isEmpty {
            VStack(alignment: .leading, spacing: 30) {
                SectionTitle(title)
                LazyVGrid(columns: columns, spacing: 40) {
                    ForEach(hits) { ShowCardLink(show: $0) }
                }
            }
            .focusSection()
        }
    }

    /// Either half is worth searching without the other.
    private func load() async {
        loading = true
        failure = nil
        async let vitLoad = KVFService.shared.vitShows()
        guard !onlyVit else {
            do { vit = try await vitLoad } catch { failure = loadFailureMessage(error) }
            shows = []
            loading = false
            return
        }
        async let showLoad = KVFService.shared.catalogue()
        do { vit = try await vitLoad } catch { failure = loadFailureMessage(error) }
        do { shows = try await showLoad } catch { failure = loadFailureMessage(error) }
        loading = false
    }
}
