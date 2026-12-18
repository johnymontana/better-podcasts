import SwiftUI

enum Destination: String, CaseIterable, Identifiable {
    case home = "Home", discover = "Discover", library = "Library", search = "Search"

    var id: Self { self }
    var symbol: String {
        switch self {
        case .home: "house"
        case .discover: "safari"
        case .library: "books.vertical"
        case .search: "magnifyingglass"
        }
    }
}

// Each app owns the selection and route paths. Only the column layout changes on resize.
struct PostcardNavigation<Tabs: View, Content: View, Detail: View, Inset: View>: View {
    @Binding var selection: Destination
    let openOffline: () -> Void
    let openQueue: () -> Void
    @ViewBuilder let tabs: () -> Tabs
    @ViewBuilder let content: (Destination) -> Content
    @ViewBuilder let detail: (Destination) -> Detail
    @ViewBuilder let inset: () -> Inset

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var columnOverride: NavigationSplitViewVisibility?

    var body: some View {
        GeometryReader { proxy in
            if sizeClass == .regular && proxy.size.width >= 760 {
                let wide = proxy.size.width >= 1050 && !typeSize.isAccessibilitySize
                let preferred: NavigationSplitViewVisibility = wide ? .all : .doubleColumn
                NavigationSplitView(columnVisibility: Binding(
                    get: { columnOverride ?? preferred }, set: { columnOverride = $0 }
                )) {
                    sidebar
                        .navigationSplitViewColumnWidth(min: 210, ideal: typeSize.isAccessibilitySize ? 360 : 235, max: 380)
                } content: {
                    content(selection)
                        .id(selection)
                        .navigationSplitViewColumnWidth(min: 330, ideal: 406, max: 520)
                } detail: {
                    detail(selection).id(selection)
                }
                .navigationSplitViewStyle(.balanced)
                .task(id: preferred) {
                    // SwiftUI can write its default visibility as the library first appears.
                    // Apply our preference after that write, then honor the sidebar toggle.
                    await Task.yield()
                    if !Task.isCancelled { columnOverride = nil }
                }
                .safeAreaInset(edge: .bottom, spacing: 0, content: inset)
            } else {
                tabs()
            }
        }
    }

    private var sidebar: some View {
        List {
            ForEach(Destination.allCases) { item in
                Button { selection = item } label: {
                    Label(item.rawValue, systemImage: item.symbol).frame(minHeight: 44)
                }
                .accessibilityAddTraits(selection == item ? .isSelected : [])
                .listRowBackground(RoundedRectangle(cornerRadius: 16).fill(selection == item ? Color.foam : Color.clear))
            }
            Section("Shortcuts") {
                Button(action: openOffline) {
                    Label("Offline", systemImage: "arrow.down.circle").frame(minHeight: 44)
                }
                .accessibilityIdentifier("sidebar.offline")
                Button(action: openQueue) {
                    Label("Up Next", systemImage: "text.line.first.and.arrowtriangle.forward").frame(minHeight: 44)
                }
                .accessibilityIdentifier("sidebar.queue")
            }
        }
        .listStyle(.sidebar)
    }
}
