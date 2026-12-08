import SwiftUI

/// One filterable property of a list's items. An item can have several values (e.g. a spell's classes).
struct Facet<T> {
    let id: String
    let title: String
    let values: (T) -> [String]
    var label: (String) -> String = { $0 }
    /// Fixed option order (e.g. spell levels); otherwise options sort by label.
    var order: [String]? = nil

    static func source(_ get: @escaping (T) -> String) -> Facet<T> {
        Facet(id: "source", title: "Source", values: { [get($0)] }, label: SourceNames.label)
    }
}

/// Selected filter values for every list, saved in UserDefaults so they survive relaunches.
/// Within a facet the selected values are OR'd; across facets they are AND'd.
@MainActor
final class FilterStore: ObservableObject {
    static let shared = FilterStore()
    private static let key = "filters.v1"
    @Published private var selected: [String: [String: Set<String>]] = [:]

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let raw = try? JSONDecoder().decode([String: [String: [String]]].self, from: data) {
            selected = raw.mapValues { $0.mapValues(Set.init) }
        }
    }

    private func save() {
        let raw = selected.mapValues { $0.mapValues { Array($0).sorted() } }
        if let data = try? JSONEncoder().encode(raw) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    func values(_ list: String, _ facet: String) -> Set<String> { selected[list]?[facet] ?? [] }

    func toggle(_ list: String, _ facet: String, _ value: String) {
        var s = values(list, facet)
        if s.contains(value) { s.remove(value) } else { s.insert(value) }
        selected[list, default: [:]][facet] = s.isEmpty ? nil : s
        save()
    }

    func clear(_ list: String, _ facet: String? = nil) {
        if let facet { selected[list]?[facet] = nil } else { selected[list] = nil }
        save()
    }

    func activeCount(_ list: String) -> Int { selected[list]?.values.reduce(0) { $0 + $1.count } ?? 0 }

    func apply<T>(_ items: [T], list: String, facets: [Facet<T>]) -> [T] {
        let active = facets.compactMap { f -> (Facet<T>, Set<String>)? in
            let s = values(list, f.id)
            return s.isEmpty ? nil : (f, s)
        }
        guard !active.isEmpty else { return items }
        return items.filter { item in active.allSatisfy { f, s in f.values(item).contains(where: s.contains) } }
    }
}

/// Toolbar button that opens the filter panel for a list.
struct FilterButton<T>: ToolbarContent {
    @ObservedObject var filters = FilterStore.shared
    let list: String
    let items: [T]
    let facets: [Facet<T>]
    // Launch argument `-showFilters YES` opens the panel (for testing).
    @State private var shown = false

    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button { shown = true } label: {
                Label("Filter", systemImage: filters.activeCount(list) == 0
                      ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
            }
            .task {
                if UserDefaults.standard.bool(forKey: "showFilters") {
                    try? await Task.sleep(for: .seconds(1.5))
                    shown = true
                }
            }
            #if os(macOS)
            .popover(isPresented: $shown) {
                FilterPanel(list: list, items: items, facets: facets, done: { shown = false })
                    .frame(width: 340, height: 520)
            }
            #else
            // A sheet, not a popover: on iPad a popover cannot open from a button that the
            // toolbar has moved into its overflow menu.
            .sheet(isPresented: $shown) {
                FilterPanel(list: list, items: items, facets: facets, done: { shown = false })
                    .presentationDetents([.medium, .large])
            }
            #endif
        }
    }
}

struct FilterPanel<T>: View {
    @ObservedObject var filters = FilterStore.shared
    let list: String
    let items: [T]
    let facets: [Facet<T>]
    let done: () -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(facets.indices, id: \.self) { i in
                    FacetSection(list: list, facet: facets[i], options: options(facets[i]))
                }
            }
            .navigationTitle("Filters")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear All") { filters.clear(list) }.disabled(filters.activeCount(list) == 0)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) }
            }
        }
    }

    /// Every value of the facet among the items, with how many items have it.
    private func options(_ f: Facet<T>) -> [(value: String, count: Int)] {
        var counts: [String: Int] = [:]
        for item in items { for v in Set(f.values(item)) where !v.isEmpty { counts[v, default: 0] += 1 } }
        // Keep selected values visible even when no item currently has them.
        for v in filters.values(list, f.id) where counts[v] == nil { counts[v] = 0 }
        if let order = f.order {
            return order.compactMap { v in counts[v].map { (v, $0) } }
                + counts.filter { !order.contains($0.key) }.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        }
        return counts.map { ($0.key, $0.value) }
            .sorted { f.label($0.0).localizedCaseInsensitiveCompare(f.label($1.0)) == .orderedAscending }
    }
}

private struct FacetSection<T>: View {
    @ObservedObject var filters = FilterStore.shared
    let list: String
    let facet: Facet<T>
    let options: [(value: String, count: Int)]
    @State private var expanded: Bool?

    var body: some View {
        let selected = filters.values(list, facet.id)
        let isExpanded = Binding(get: { expanded ?? (options.count <= 12 || !selected.isEmpty) },
                                 set: { expanded = $0 })
        Section {
            DisclosureGroup(isExpanded: isExpanded) {
                ForEach(options, id: \.value) { opt in
                    Button { filters.toggle(list, facet.id, opt.value) } label: {
                        HStack {
                            Image(systemName: selected.contains(opt.value) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected.contains(opt.value) ? Color.accentColor : .secondary)
                            Text(facet.label(opt.value)).foregroundStyle(.primary)
                            Spacer()
                            Text("\(opt.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } label: {
                HStack {
                    Text(facet.title).font(.headline)
                    if !selected.isEmpty {
                        Text("\(selected.count)").font(.caption.bold()).padding(.horizontal, 6)
                            .background(Capsule().fill(Color.accentColor.opacity(0.2)))
                        Spacer()
                        Button("Clear") { filters.clear(list, facet.id) }.font(.caption).buttonStyle(.borderless)
                    }
                }
            }
        }
    }
}

/// Full book and adventure names for source abbreviations, from books.json and adventures.json.
enum SourceNames {
    nonisolated(unsafe) private static var cache: [String: String]?
    static func reset() { cache = nil }

    static var names: [String: String] {
        if let c = cache { return c }
        var out: [String: String] = [:]
        for (file, key) in [("books.json", "book"), ("adventures.json", "adventure")] {
            for b in (try? DataStore.load(file))?[key]?.array ?? [] {
                if let id = b["id"]?.string, let n = b["name"]?.string { out[id.lowercased()] = n }
            }
        }
        cache = out
        return out
    }

    static func label(_ code: String) -> String {
        guard let n = names[code.lowercased()] else { return code }
        return "\(n) (\(code))"
    }
}
