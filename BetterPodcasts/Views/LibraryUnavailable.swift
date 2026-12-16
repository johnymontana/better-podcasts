import SwiftUI

struct LibraryUnavailable: View {
    @Environment(AppModel.self) private var app
    @State private var copied = false
    let category: LibraryStore.OpenFailure
    let repeated: Bool

    private var advice: String? {
        switch category {
        case .lowSpace: String(localized: "Free some space on this device, then try again.")
        case .newer: String(localized: "Update Better Podcasts to open this newer library.")
        case .storage, .unavailable: nil
        }
    }

    var body: some View {
        let title = String(localized: "Can’t open your library")
        let message = String(localized: "Saved episodes and playlists are unavailable. Better Podcasts hasn’t reset your library.")
        let support = String(localized: "For help, open a Better Podcasts issue on GitHub. Share only the code \(category.rawValue).")
        GeometryReader { frame in
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: "books.vertical").font(.largeTitle)
                        .foregroundStyle(Color.lagoon).accessibilityHidden(true)
                    Text(title).font(.beach(.title)).accessibilityAddTraits(.isHeader)
                    Text(message)
                    if let advice { Text(advice) }
                    Button("Try again") { Task { await app.load() } }
                        .buttonStyle(.borderedProminent).controlSize(.large).buttonBorderShape(.capsule).tint(.action)
                        .foregroundStyle(.white)
                    if repeated {
                        Divider()
                        Text(support).foregroundStyle(Color.mutedInk)
                        Button {
                            UIPasteboard.general.string = category.rawValue
                            copied = true
                            AccessibilityNotification.Announcement(String(localized: "Code copied")).post()
                        } label: {
                            Label("Copy code", systemImage: copied ? "checkmark" : "doc.on.doc")
                                .foregroundStyle(Color.lagoon).frame(minHeight: 44)
                        }
                        .accessibilityValue(copied ? String(localized: "Copied \(category.rawValue)") : category.rawValue)
                    }
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.ink)
                .frame(maxWidth: 440).padding(24)
                .frame(maxWidth: .infinity, minHeight: frame.size.height)
            }
        }
        .clipped()
        .background(Color.sand.ignoresSafeArea())
        .onChange(of: category, initial: true) {
            copied = false
            let announcement = [title, message, advice, repeated ? support : nil].compactMap { $0 }.joined(separator: " ")
            AccessibilityNotification.Announcement(announcement).post()
        }
    }
}
