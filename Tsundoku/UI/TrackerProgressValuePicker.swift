import SwiftUI

/// Zero/nil totals mean the tracker has not published a total. Do not turn
/// those into an invented list of chapters or volumes.
struct TrackerProgressOptions {
    let numbers: ClosedRange<Int>?

    init(total: Int?) {
        numbers = total.flatMap { $0 > 0 && $0 <= 100_000 ? 0...$0 : nil }
    }

    func matchingNumber(_ query: String) -> Int? {
        guard let number = Int(query.trimmingCharacters(in: .whitespacesAndNewlines)),
              numbers?.contains(number) == true else { return nil }
        return number
    }
}

struct TrackerProgressValuePicker: View {
    @Environment(\.dismiss) private var dismiss
    let media: TrackerMedia
    let service: TrackerService
    let unit: TrackerProgressUnit
    let total: Int?
    @Binding var value: Int?
    @State private var query = ""

    private var singular: String { unit == .chapter ? "Chapter" : "Volume" }
    private var plural: String { unit == .chapter ? "chapters" : "volumes" }
    private var options: TrackerProgressOptions { TrackerProgressOptions(total: total) }
    private var siteURL: URL? {
        media.siteURL ?? URL(string: service == .aniList
            ? "https://anilist.co/manga/\(media.id)"
            : "https://myanimelist.net/manga/\(media.id)")
    }

    var body: some View {
        List {
            Section {
                Text(media.title).font(.headline)
                if let numbers = options.numbers {
                    Text("\(service.title) reports \(numbers.upperBound) \(plural).")
                } else {
                    Label("\(service.title) has no known \(singular.lowercased()) total.", systemImage: "questionmark.circle")
                }
                if let siteURL {
                    Link("View entry on \(service.title)", destination: siteURL)
                }
            } footer: {
                Text("The tracker provides totals, without individual chapter or volume titles. Extras cannot be verified individually.")
            }

            Section {
                choice(nil, label: "Do not update \(plural)")
            }

            if let numbers = options.numbers {
                if let value, !numbers.contains(value) {
                    Section {
                        Label("Saved value \(value) is outside the tracker’s range. Choose a value below to correct it.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
                Section("Tracker values") {
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ForEach(numbers, id: \.self) { number in
                            numberChoice(number)
                        }
                    } else if let number = options.matchingNumber(query) {
                        numberChoice(number)
                    } else {
                        Text("No \(singular.lowercased()) with that number in the reported range.")
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Section {
                    Text("No numbered choices are available. Return to the file to enter a number manually, or leave this dimension unchanged.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .themedScrollContent()
        .navigationTitle("Choose \(singular)")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Find \(singular.lowercased()) number")
        .keyboardType(.numberPad)
    }

    private func numberChoice(_ number: Int) -> some View {
        choice(number, label: number == 0 ? "0 (no progress)" : "\(singular) \(number)")
    }

    private func choice(_ number: Int?, label: String) -> some View {
        Button {
            value = number
            dismiss()
        } label: {
            HStack {
                Text(label).foregroundStyle(.primary)
                Spacer()
                if value == number { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("tracker.value.\(unit.rawValue).\(number.map(String.init) ?? "none")")
    }
}
