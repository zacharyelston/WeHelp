import PhotosUI
import PillSearch
import SwiftUI

/// One test of one pill: the front and, if it has marks, the back. Each side
/// comes from the app's camera (live readings, photo or record button) or
/// from photos or a movie picked from the library (taken with the Camera
/// app). Then the note sheet: readings of both sides, a shortlist, a note.
struct ContentView: View {
    @State private var model = ReaderModel()
    @State private var pickedFront: [PhotosPickerItem] = []
    @State private var pickedBack: [PhotosPickerItem] = []
    @State private var cameraSide: ReaderModel.Side?
    @State private var showingSaved = false

    var body: some View {
        NavigationStack {
            List {
                if let message = model.loadError {
                    Section { Text(message).foregroundStyle(.red) }
                } else if model.index == nil {
                    Section { Label("Loading the index…", systemImage: "hourglass").foregroundStyle(.secondary) }
                }

                sideSection(.front, picked: $pickedFront)
                sideSection(.back, picked: $pickedBack)

                Section {
                    Button {
                        model.review()
                    } label: {
                        Label(model.sides.count == 2 ? "Read both sides and note this pill" : "Note this pill",
                              systemImage: "checklist")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.sides.isEmpty || model.status != nil)
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                } footer: {
                    Text("A blank back can be left out. Nothing is uploaded; the app keeps only what you save.")
                }

                Section("Tips") {
                    tip("camera", "Camera: live readings over the picture, zoom, tap to focus. The round button takes a photo; the red one records while the stage turns.")
                    tip("photo.on.rectangle", "Library: one or two photos, or for a stamped imprint a movie or three or more photos with the light from different sides.")
                    tip("squareshape.split.2x2", "Keep graph paper under the pill and in view when combining frames, and turn the stage slowly and not far: about 20° either way.")
                }

                // NLM asks any product that uses RxNorm data to carry this
                // statement, and to say when its copy may not be current
                // (RxNorm Terms of Service; docs/spikes/pill-poc.md).
                Section("About the data") {
                    Text("This product uses publicly available data courtesy of the U.S. National Library of Medicine (NLM), National Institutes of Health, Department of Health and Human Services; NLM is not responsible for the product and does not endorse or recommend this or any other product.")
                    Text("The drug list is a copy of RxNorm Current Prescribable Content built into this version of the app. It may not reflect the most current data available from NLM, and it does not include most vitamins and supplements.")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .navigationTitle("Pill-Z")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingSaved = true } label: {
                        Label(model.store.records.isEmpty ? "Saved" : "Saved (\(model.store.records.count))", systemImage: "list.bullet")
                            .labelStyle(.titleAndIcon)
                    }
                }
            }
        }
        .onChange(of: pickedFront) { _, items in open(items, .front) { pickedFront = [] } }
        .onChange(of: pickedBack) { _, items in open(items, .back) { pickedBack = [] } }
        .fullScreenCover(item: $cameraSide) { side in
            CameraView(index: model.index, side: side, color: model.color, shape: model.shape) { taken in
                model.set(side, taken)
            }
        }
        .sheet(item: $model.draft) { CaptureSheet(model: model, draft: $0) }
        .sheet(isPresented: $showingSaved) { CapturesList(store: model.store) }
    }

    private func open(_ items: [PhotosPickerItem], _ side: ReaderModel.Side, done: @escaping () -> Void) {
        guard !items.isEmpty else { return }
        Task { @MainActor in
            await model.open(items, side: side)
            done()
        }
    }

    private func sideSection(_ side: ReaderModel.Side, picked: Binding<[PhotosPickerItem]>) -> some View {
        Section {
            if let read = model.sides[side] {
                HStack(spacing: 12) {
                    Image(uiImage: read.photo)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 2) {
                        if let best = model.best(of: side) {
                            Text(best.text).font(.headline.monospaced())
                            Text(String(format: "match %.2f", best.score)).font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("Nothing read").foregroundStyle(.secondary)
                        }
                        Text(describe(read)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(role: .destructive) { model.clear(side) } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Clear the \(side.rawValue)")
                }
            }
            if model.busySide == side, let status = model.status {
                VStack(alignment: .leading, spacing: 6) {
                    Text(status).font(.subheadline)
                    if let progress = model.progress { ProgressView(value: progress) } else { ProgressView() }
                }
            }
            if let problem = model.problem, model.problemSide == side {
                Text(problem).foregroundStyle(.red).font(.footnote)
            }
            HStack(spacing: 12) {
                Button {
                    cameraSide = side
                } label: {
                    Label("Camera", systemImage: "camera").frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered)
                PhotosPicker(selection: picked, maxSelectionCount: 12,
                             matching: .any(of: [.images, .videos]), preferredItemEncoding: .current) {
                    Label("Library", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered)
            }
            .disabled(model.index == nil || model.status != nil)
        } header: {
            Text(side.title)
        }
    }

    private func describe(_ d: CaptureDraft) -> String {
        let from = d.media?.from == "camera" ? "camera" : "library"
        if let frames = d.frames { return "\(frames) \(d.media?.kind == "photos" ? "photos" : "frames") combined · \(from)" }
        if let m = d.media, m.count > 1 { return "\(m.count) photos · \(from)" }
        return "photo · \(from)"
    }

    private func tip(_ icon: String, _ text: String) -> some View {
        Label { Text(text).font(.subheadline) } icon: { Image(systemName: icon) }
    }
}
