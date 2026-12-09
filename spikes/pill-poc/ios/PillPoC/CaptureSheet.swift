import PillSearch
import PillVision
import SwiftUI

/// After a photo: what Vision read, a top-ten shortlist, and the person's
/// answer. Tapping the right drug records its place in the list; the note
/// says what the pill really is and anything about the light or the photo.
struct CaptureSheet: View {
    let model: ReaderModel
    @State var draft: CaptureDraft
    @State private var chosen: String?          // group, or Self.notInList
    @State private var note = ""
    @State private var saveError: String?
    @State private var picked: String?           // the reading the shortlist is for; nil: the best
    @Environment(\.dismiss) private var dismiss

    private static let notInList = "\u{0}not in list"

    /// Photo and live readings together, best match first.
    private var reads: [ScoredRead] {
        var seen = Set<String>()
        let all = (draft.joined + draft.model + draft.readings + draft.live).filter { seen.insert($0).inserted }
        return model.ranked(all, color: draft.color, shape: draft.shape)
    }
    private var best: ScoredRead? { reads.first { $0.text == picked } ?? reads.first }
    private var result: SearchResult? {
        best.flatMap { model.shortlist(for: $0.text, color: draft.color, shape: draft.shape) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 4) {
                        ForEach([draft.photo] + (draft.backPhoto.map { [$0] } ?? []), id: \.self) { image in
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(maxHeight: 260)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .listRowInsets(EdgeInsets())
                } footer: {
                    if draft.backPhoto != nil { Text("Front, back. Readings marked front;back join one of each.") }
                }

                Section {
                    if reads.isEmpty {
                        Text("No text found. You can still save the photo with a note.").foregroundStyle(.secondary)
                    }
                    ForEach(reads.prefix(10)) { read in
                        Button {
                            picked = read.text
                        } label: {
                            HStack {
                                Text(read.text).font(.body.monospaced()).foregroundStyle(.primary)
                                Text(source(read.text))
                                    .font(.caption2).foregroundStyle(.secondary)
                                Spacer()
                                Text(String(format: "match %.2f", read.score)).font(.footnote).foregroundStyle(.secondary)
                                if read.text == best?.text { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } header: {
                    Text("Read")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if reads.count > 1 { Text("Tap a reading to see its shortlist.") }
                        if let reason = ModelReader.unavailableReason { Text("On-device model not used: \(reason)") }
                    }
                }

                Section {
                    Picker("Colour", selection: $draft.color) {
                        ForEach(ReaderModel.colors, id: \.self) { Text($0.isEmpty ? "Any" : $0.capitalized).tag($0) }
                    }
                    Picker("Shape", selection: $draft.shape) {
                        ForEach(ReaderModel.shapes, id: \.self) { Text($0.isEmpty ? "Any" : $0.capitalized).tag($0) }
                    }
                } footer: {
                    Text("Changing these re-ranks the list below.")
                }

                Section {
                    if let result {
                        ForEach(Array(result.candidates.enumerated()), id: \.element.group) { place, candidate in
                            choiceRow(place: place + 1, candidate: candidate)
                        }
                    }
                    Button {
                        chosen = Self.notInList
                    } label: {
                        HStack {
                            Text("Not in the list")
                            Spacer()
                            if chosen == Self.notInList { Image(systemName: "checkmark") }
                        }
                    }
                } header: {
                    Text(best.map { "Shortlist for \($0.text) · which is it?" } ?? "Shortlist · which is it?")
                }

                Section("Note") {
                    TextField("What the pill is, the light, anything odd", text: $note, axis: .vertical)
                        .lineLimit(3...8)
                }

                if let saveError {
                    Section { Text(saveError).foregroundStyle(.red) }
                }

                Section {
                    Text("Saved on this phone only (Files app: On My iPhone, Pill PoC).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(draft.frames.map { "\($0) \(draft.media?.kind == "photos" ? "photos" : "frames") combined" } ?? "Note this pill")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Discard") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                }
            }
        }
    }

    /// Where a reading came from: the model or Vision on the photo, Vision
    /// live, or one reading of each side joined; and which side.
    private func source(_ text: String) -> String {
        if draft.joined.contains(text) { return "front;back" }
        let how = draft.model.contains(text) ? "model" : draft.readings.contains(text) ? "vision" : "live"
        return [draft.sideOf[text], how].compactMap { $0 }.joined(separator: " ")
    }

    private func choiceRow(place: Int, candidate: Candidate) -> some View {
        Button {
            chosen = candidate.group
        } label: {
            HStack(alignment: .firstTextBaseline) {
                Text("\(place).").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(candidate.group.capitalized).foregroundStyle(.primary)
                    Text("imprint \(candidate.best.imprint) · \(candidate.best.colors.joined(separator: ", ")) · \(candidate.best.shape)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(String(format: "%.2f", candidate.score)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                if chosen == candidate.group { Image(systemName: "checkmark") }
            }
        }
    }

    private func save() {
        let candidates = result?.candidates ?? []
        let rank = candidates.firstIndex { $0.group == chosen }.map { $0 + 1 }
        let record = CaptureRecord(
            id: CaptureStore.newID(draft.date),
            date: draft.date,
            color: draft.color,
            shape: draft.shape,
            reads: reads.map { .init(text: $0.text, score: $0.score, live: source($0.text).hasSuffix("live"), source: source($0.text)) },
            reading: best?.text,
            shortlist: candidates.map { .init(group: $0.group, imprint: $0.best.imprint, score: $0.score, setID: $0.best.setID) },
            chosenRank: rank,
            chosenGroup: rank == nil ? nil : chosen,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            index: model.index?.source ?? "",
            kind: draft.media?.kind,
            frames: draft.frames,
            extras: draft.extras.isEmpty ? nil : draft.extras.keys.sorted(),
            angles: draft.angles,
            media: draft.media,
            camera: draft.camera,
            sides: draft.sides
        )
        do {
            try model.store.save(record, photo: draft.photo, extras: draft.extras)
            model.saved()
            dismiss()
        } catch {
            saveError = "Not saved: \(error.localizedDescription)"
        }
    }
}

/// Saved tests, newest first, with a tally of how often the right drug was
/// in the shortlist.
struct CapturesList: View {
    let store: CaptureStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if !store.records.isEmpty {
                    Section {
                        let picked = store.records.filter { $0.chosenRank != nil }
                        let top5 = picked.filter { ($0.chosenRank ?? 99) <= 5 }.count
                        let first = picked.filter { $0.chosenRank == 1 }.count
                        let missing = store.records.filter { $0.chosenRank == nil }.count
                        Text("\(store.records.count) saved · right drug first in \(first), in the top five in \(top5), not in the list or not picked in \(missing)")
                            .font(.footnote)
                    }
                }
                ForEach(store.records) { record in
                    HStack(alignment: .top, spacing: 12) {
                        AsyncImage(url: store.photoURL(record)) { image in
                            image.resizable().scaledToFill()
                        } placeholder: { Color.gray.opacity(0.2) }
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.chosenGroup?.capitalized ?? "Not in the list").font(.subheadline.bold())
                            Text("read \(record.reading ?? "nothing")" + (record.chosenRank.map { " · place \($0)" } ?? ""))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if !record.note.isEmpty {
                                Text(record.note).font(.caption)
                            }
                            Text(record.date, format: .dateTime.day().month().hour().minute())
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { offsets in
                    offsets.map { store.records[$0] }.forEach(store.delete)
                }
            }
            .overlay {
                if store.records.isEmpty {
                    ContentUnavailableView("No saved pills", systemImage: "pills",
                                           description: Text("Read the front, and the back if it has marks, then save a note."))
                }
            }
            .navigationTitle("Saved")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
