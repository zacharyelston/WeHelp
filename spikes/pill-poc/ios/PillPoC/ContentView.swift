import PillSearch
import SwiftUI
import UIKit

struct ContentView: View {
    @State private var model = SearchModel()
    @State private var source: PhotoSource?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("Proof of concept. Appearance does not confirm contents. Poison Control: 1-800-222-1222.",
                          systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                }

                if let error = model.loadError {
                    Section { Text(error).foregroundStyle(.red) }
                }

                Section("What you see") {
                    TextField("Imprint (both sides, any order)", text: $model.imprint)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.title3.monospaced())
                    Picker("Colour", selection: $model.color) {
                        ForEach(SearchModel.colors, id: \.self) { Text($0.isEmpty ? "Any" : $0.capitalized).tag($0) }
                    }
                    Picker("Shape", selection: $model.shape) {
                        ForEach(SearchModel.shapes, id: \.self) { Text($0.isEmpty ? "Any" : $0.capitalized).tag($0) }
                    }
                    TextField("Longest side in mm (optional)", text: $model.sizeText)
                        .keyboardType(.decimalPad)
                }

                Section("Read the imprint from a photo") {
                    Button("Take a photo", systemImage: "camera") { source = .camera }
                        .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                    Button("Choose a photo", systemImage: "photo") { source = .library }
                    if model.reading {
                        HStack { ProgressView(); Text("Reading…") }
                    }
                    ForEach(model.reads) { read in
                        Button {
                            model.imprint = read.text
                        } label: {
                            HStack {
                                Text(read.text).font(.body.monospaced())
                                Spacer()
                                Text(String(format: "match %.2f", read.score)).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityLabel("Use reading \(read.text)")
                    }
                    if let note = model.readNote {
                        Text(note).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .disabled(model.index == nil)

                if let result = model.result {
                    Section(result.confident ? "Shortlist" : "No confident match") {
                        if !result.confident && !result.candidates.isEmpty {
                            Text("Closest, for reference only:").font(.footnote).foregroundStyle(.secondary)
                        }
                        ForEach(result.candidates, id: \.group) { CandidateRow(candidate: $0) }
                    }
                }

                Section {
                    Text("Source: National Library of Medicine (\(model.index?.source ?? "index not loaded")). "
                         + "Supplements and vitamins are mostly not included.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Pill search")
            .sheet(item: $source) { source in
                PhotoPicker(source: source) { image in
                    Task { @MainActor in await model.read(image) }
                }
                .ignoresSafeArea()
            }
        }
    }
}

private struct CandidateRow: View {
    let candidate: Candidate

    var body: some View {
        let pill = candidate.best
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(candidate.group.capitalized).font(.headline)
                Spacer()
                Text(String(format: "%.2f", candidate.score)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            }
            Text(details(pill)).font(.footnote).foregroundStyle(.secondary)
            if !pill.dea.isEmpty {
                Text("Controlled substance, DEA \(pill.dea)").font(.footnote.bold())
            }
            if let url = pill.labelURL {
                Link("Label on DailyMed", destination: url).font(.footnote)
            }
        }
        .padding(.vertical, 2)
    }

    private func details(_ pill: Pill) -> String {
        var parts = ["imprint \(pill.imprint)", pill.colors.joined(separator: ", "), pill.shape]
        if let size = pill.sizeMM { parts.append(String(format: "%g mm", size)) }
        parts.append(pill.kind == "otc" ? "over the counter" : pill.kind == "rx" ? "prescription" : pill.kind)
        parts.append("\(candidate.products) listed product\(candidate.products == 1 ? "" : "s"), e.g. \(pill.labeler)")
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
