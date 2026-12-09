import PhotosUI
import PillSearch
import SwiftUI

/// One screen: pick photos or a movie of a pill, taken with the Camera app.
/// The app finds the pill, reads it, and opens a note sheet with a shortlist.
struct ContentView: View {
    @State private var model = ReaderModel()
    @State private var picked: [PhotosPickerItem] = []
    @State private var showingSaved = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    PhotosPicker(selection: $picked, maxSelectionCount: 12,
                                 matching: .any(of: [.images, .videos]), preferredItemEncoding: .current) {
                        Label("Choose photos or a movie", systemImage: "photo.on.rectangle.angled")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.index == nil || model.status != nil)
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))

                    if let status = model.status {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(status).font(.subheadline)
                            if let progress = model.progress { ProgressView(value: progress) } else { ProgressView() }
                        }
                    }
                    if let message = model.loadError ?? model.problem {
                        Text(message).foregroundStyle(.red)
                    }
                    if model.index == nil, model.loadError == nil {
                        Label("Loading the index…", systemImage: "hourglass").foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Take them with the Camera app first. Nothing is uploaded; the app keeps only what you save.")
                }

                Section("One pill, one or two photos") {
                    tip("1.circle", "Zoom to 2× or 3× so the pill fills a good part of the frame; tap the pill to focus.")
                    tip("2.circle", "Plain light is fine for printed imprints.")
                }

                Section("Stamped imprints: light from different sides") {
                    tip("video", "A movie of a few seconds: keep the phone and lamp still and turn the stage slowly, or move a torch round the pill.")
                    tip("square.stack.3d.up", "Or three or more photos, the light from a different side each time.")
                    tip("squareshape.split.2x2", "Keep graph paper under the pill and in view: the app lines the frames up on it.")
                }
            }
            .navigationTitle("Pill PoC")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingSaved = true } label: {
                        Label(model.store.records.isEmpty ? "Saved" : "Saved (\(model.store.records.count))", systemImage: "list.bullet")
                            .labelStyle(.titleAndIcon)
                    }
                }
            }
        }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            Task { @MainActor in
                await model.open(items)
                picked = []
            }
        }
        .sheet(item: $model.draft) { CaptureSheet(model: model, draft: $0) }
        .sheet(isPresented: $showingSaved) { CapturesList(store: model.store) }
    }

    private func tip(_ icon: String, _ text: String) -> some View {
        Label { Text(text).font(.subheadline) } icon: { Image(systemName: icon) }
    }
}
