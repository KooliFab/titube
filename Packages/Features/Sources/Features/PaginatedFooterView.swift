import Core
import DesignSystem
import SwiftUI

/// Shared pagination status & infinite-scroll trigger for `List` layouts.
struct ResultsFooter<Item: Sendable>: View {
    let results: CatalogResults<Item>
    let emptyMessage: String
    let errorMessage: String
    let fetch: (String?) async throws -> Page<Item>

    var body: some View {
        if results.failed {
            Section {
                RetryRow(message: errorMessage) {
                    await retryOrLoadMore(results: results, fetch: fetch)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        } else if let token = results.nextToken {
            PaginationProgressRow()
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .task(id: token) { await results.more(fetch: fetch) }
        } else if results.isLoading {
            Section {
                ForEach(0..<4, id: \.self) { _ in
                    SkeletonVideoRow()
                        .padding(.vertical, 4)
                }
            }
            .accessibilityLabel("Loading results")
        } else if results.items.isEmpty {
            ContentUnavailableView(emptyMessage, systemImage: "rectangle.stack")
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
    }
}

/// Shared pagination status & infinite-scroll trigger for wide `ScrollView` / `AdaptiveVideoGrid` layouts.
struct ResultsGridFooter<Item: Sendable>: View {
    private struct SkeletonSlot: Identifiable { let id: Int }

    let results: CatalogResults<Item>
    let emptyMessage: String
    let errorMessage: String
    let fetch: (String?) async throws -> Page<Item>

    var body: some View {
        if results.failed {
            RetryRow(message: errorMessage) {
                await retryOrLoadMore(results: results, fetch: fetch)
            }
        } else if let token = results.nextToken {
            PaginationProgressRow()
                .task(id: token) { await results.more(fetch: fetch) }
        } else if results.isLoading {
            AdaptiveVideoGrid((0..<6).map(SkeletonSlot.init), minColumnWidth: 260, maxColumnWidth: 350, spacing: 16) { _ in
                SkeletonVideoCard()
            }
            .accessibilityLabel("Loading results")
        } else if results.items.isEmpty {
            ContentUnavailableView(emptyMessage, systemImage: "rectangle.stack")
                .padding(.top, 32)
        }
    }
}

private struct PaginationProgressRow: View {
    var body: some View {
        HStack {
            Spacer()
            ProgressView("Loading more…")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.vertical, 10)
    }
}

@MainActor
private func retryOrLoadMore<Item: Sendable>(
    results: CatalogResults<Item>,
    fetch: (String?) async throws -> Page<Item>
) async {
    if results.nextToken != nil {
        await results.more(fetch: fetch)
    } else {
        await results.reload(fetch: fetch)
    }
}
