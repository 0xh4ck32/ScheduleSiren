import SwiftUI

/// The licenses of Sentry, the only library in the apps, and of the code inside
/// it. They ask for their text in every copy, and Apple's also for a note on
/// where the source code is. tools/acknowledgments.py writes the file.
enum Acknowledgments {
    static let title = "Acknowledgments"
    static let summary = "Schedule Siren uses Sentry for problem reports. Sentry is open source and includes code by others, under the licenses below."
    static let sourceNote = "Parts of Sentry are covered by the Apple Public Source License 2.0. Their source code is available under that license from Sentry."
    static let sourceURL = URL(string: "https://github.com/getsentry/sentry-cocoa")!

    private final class Here {}

    static let paragraphs: [String] = {
        guard let file = Bundle(for: Here.self).url(forResource: "Acknowledgments", withExtension: "txt"),
              let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return text.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .newlines) }
    }()
}

struct AcknowledgmentsView: View {
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text(Acknowledgments.summary)
                Text(Acknowledgments.sourceNote)
                Link("Sentry's source code", destination: Acknowledgments.sourceURL)
                Divider()
                ForEach(Array(Acknowledgments.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    if paragraph == "---" {
                        Divider()
                    } else {
                        Text(verbatim: paragraph)
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                            .textSelection(.enabled)
                    }
                }
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(Acknowledgments.title)
    }
}
