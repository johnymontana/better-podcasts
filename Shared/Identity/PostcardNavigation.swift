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
    @State private var columns = NavigationSplitViewVisibility.all

    var body: some View {
        GeometryReader { proxy in
            if sizeClass == .regular && proxy.size.width >= 760 {
                let wide = proxy.size.width >= 1050 && !typeSize.isAccessibilitySize
                NavigationSplitView(columnVisibility: $columns) {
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
                .onChange(of: wide, initial: true) { _, wide in
                    columns = wide ? .all : .doubleColumn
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
