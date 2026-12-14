import SwiftUI

struct AnswerPreference: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let answers = app.answers
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { answers.enabled }, set: answers.setEnabled)) {
                Label("On-device answers", systemImage: "sparkles").font(.headline)
            }
            .tint(Color.lagoon)
            Text(message)
                .font(.subheadline).foregroundStyle(Color.mutedInk)
                .fixedSize(horizontal: false, vertical: true)
            if answers.enabled, answers.readiness != .ready {
                Button("Check again") { answers.refresh() }
                    .buttonStyle(.borderless).foregroundStyle(Color.lagoon).frame(minHeight: 44)
            }
        }
        .onAppear { answers.refresh() }
        .onChange(of: answers.readiness) { AccessibilityNotification.Announcement(message).post() }
    }

    private var message: String {
        switch app.answers.readiness {
        case nil: "Turn on to check this device. You can always search and read sources."
        case .ready: "Model ready. Answers run here only when you ask."
        case .requiresUpdate: "Answers need iOS 26 or later. Keep using local search on this version."
        case .ineligible: "This device doesn’t support Apple Intelligence. Search the local library instead."
        case .intelligenceOff: "Turn on Apple Intelligence in Settings, then check again."
        case .modelNotReady: "The local model isn’t ready. Check Apple Intelligence in Settings and try again later."
        case .unsupportedLocale: "Choose a supported language in Settings or continue with local search."
        case .unavailable: "The local model is unavailable. Try again later or use local search."
        }
    }
}

struct AnswerPrompt: View {
    @Environment(AppModel.self) private var app
    let question: String
    let context: String?

    var body: some View {
        let answers = app.answers
        if answers.readiness == .ready {
            if let context, !context.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        if answers.state == .working {
                            answers.cancel()
                            AccessibilityNotification.Announcement("Answer canceled.").post()
                        } else {
                            answers.ask(question, context: context)
                        }
                    } label: {
                        Label(answers.state == .working ? "Cancel answer" : "Ask on this device",
                              systemImage: answers.state == .working ? "xmark.circle" : "sparkles")
                            .font(.headline).foregroundStyle(Color.lagoon).frame(minHeight: 44)
                    }
                    if let status {
                        Text(status).font(.subheadline).foregroundStyle(Color.mutedInk)
                        if case .excerpt(let text) = answers.state {
                            Text(verbatim: text)
                        }
                    }
                }
                .onChange(of: answers.state) {
                    if let status { AccessibilityNotification.Announcement(status).post() }
                }
            } else {
                Text("No reviewed text for an answer. You can still open the discussion.")
                    .font(.subheadline).foregroundStyle(Color.mutedInk)
            }
        }
    }

    private var status: String? {
        switch app.answers.state {
        case .idle, .filters: nil
        case .working: "Looking for an answer on this device…"
        case .excerpt: "On-device selection from the discussion"
        case .noMatch: "No matching excerpt found. Read the discussion for context."
        case .refused: "The model declined this question. Try another show or read the discussion."
        case .interrupted: "Answer interrupted. Try again or read the discussion."
        }
    }
}
