import PhotosUI
import PillSearch
import SwiftUI
import UIKit

/// One screen: the camera, full screen, with what Vision reads drawn over it,
/// and a shortlist for the steadiest reading. No typing.
struct ContentView: View {
    @State private var model = ReaderModel()
    /// A photo from the library, for testing without a camera (the simulator
    /// has none). Held in memory and never saved by this app.
    @State private var photoItem: PhotosPickerItem?
    @State private var showingSaved = false
    @State private var pinchStart: Double?

    var body: some View {
        ZStack {
            GeometryReader { geo in
                ZStack {
                    background(size: geo.size)
                    overlay(size: geo.size).allowsHitTesting(false)
                    if let mark = model.focusMark {
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(.yellow, lineWidth: 2)
                            .frame(width: 70, height: 70)
                            .position(mark)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                // Tap to focus there; pinch to zoom.
                .onTapGesture(coordinateSpace: .local) { point in
                    model.focus(at: point, viewSize: geo.size)
                }
                .gesture(
                    MagnifyGesture()
                        .onChanged { value in
                            if pinchStart == nil { pinchStart = model.zoom }
                            model.setZoom((pinchStart ?? model.zoom) * value.magnification)
                        }
                        .onEnded { _ in
                            pinchStart = nil
                            Task { await model.refreshSettings() }
                        }
                )
            }
            .ignoresSafeArea()

            // The controls over the camera stay within the screen at any
            // text size: larger text sizes pushed them past both edges.
            GeometryReader { geo in
                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: 0)
                    if model.still == nil && model.cameraError == nil { zoomBar }
                    bottomPanel
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
        .background(.black)
        .preferredColorScheme(.dark)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task { @MainActor in
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    await model.read(photo: image)
                }
                photoItem = nil
            }
        }
        .sheet(item: $model.draft, onDismiss: { model.resume() }) { draft in
            CaptureSheet(model: model, draft: draft)
        }
        .sheet(isPresented: $showingSaved) {
            CapturesList(store: model.store)
        }
    }

    // MARK: Picture

    @ViewBuilder
    private func background(size: CGSize) -> some View {
        if let still = model.still {
            Image(uiImage: still)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipped()
        } else if model.cameraError == nil {
            CameraPreview(session: model.camera.session)
        } else {
            Color.black
        }
    }

    @ViewBuilder
    private func overlay(size: CGSize) -> some View {
        let frame = model.frameSize
        if frame != .zero {
            let guide = place(model.guide, frame: frame, in: size)
            RoundedRectangle(cornerRadius: 16)
                .stroke(.white.opacity(0.8), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .frame(width: guide.width, height: guide.height)
                .position(x: guide.midX, y: guide.midY)
                .accessibilityHidden(true)

            ForEach(model.seen) { text in
                let box = place(text.box, frame: frame, in: size)
                let tint: Color = text.matches ? .green : .yellow
                Rectangle()
                    .stroke(tint, lineWidth: 2)
                    .frame(width: box.width, height: box.height)
                    .position(x: box.midX, y: box.midY)
                Text(text.text)
                    .font(.system(.headline, design: .monospaced))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.7), in: Capsule())
                    .fixedSize()
                    .position(x: box.midX, y: max(box.minY - 16, 12))
                    .accessibilityLabel("Read \(text.text)\(text.matches ? ", matches an imprint" : "")")
            }
        }
    }

    /// A normalised rectangle in the frame to view points, matching the
    /// fill-and-crop the camera preview and the still use.
    private func place(_ rect: CGRect, frame: CGSize, in view: CGSize) -> CGRect {
        let scale = max(view.width / frame.width, view.height / frame.height)
        let w = frame.width * scale, h = frame.height * scale
        let x = (view.width - w) / 2, y = (view.height - h) / 2
        return CGRect(x: x + rect.minX * w, y: y + rect.minY * h, width: rect.width * w, height: rect.height * h)
    }

    // MARK: Controls

    private var topBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Menu {
                    Picker("Colour", selection: $model.color) {
                        ForEach(ReaderModel.colors, id: \.self) { Text($0.isEmpty ? "Any colour" : $0.capitalized).tag($0) }
                    }
                } label: { chip(model.color.isEmpty ? "Colour" : model.color.capitalized, icon: "paintpalette") }

                Menu {
                    Picker("Shape", selection: $model.shape) {
                        ForEach(ReaderModel.shapes, id: \.self) { Text($0.isEmpty ? "Any shape" : $0.capitalized).tag($0) }
                    }
                } label: { chip(model.shape.isEmpty ? "Shape" : model.shape.capitalized, icon: "pills") }

                Spacer(minLength: 0)

                Button { showingSaved = true } label: {
                    chip(model.store.records.isEmpty ? nil : "\(model.store.records.count)", icon: "list.bullet")
                }
                .accessibilityLabel("Saved pills, \(model.store.records.count)")

                PhotosPicker(selection: $photoItem, matching: .images) { chip(nil, icon: "photo") }
                    .accessibilityLabel("Choose a photo")
            }
            if let message = model.loadError ?? (model.still == nil ? model.cameraError : nil) {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.white)
                    .padding(8)
                    .background(.red.opacity(0.8), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(.horizontal)
        .padding(.top, 4)
    }

    private func chip(_ title: String?, icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
            if let title { Text(title).lineLimit(1).minimumScaleFactor(0.7) }
        }
        .font(.subheadline.weight(.medium))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
    }

    /// Zoom presets, the current zoom, and what the lens is doing. A pill
    /// needs the lens at its closest focus or further, so zoom rather than
    /// moving the phone in.
    private var zoomBar: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                ForEach([1.0, 2.0, 3.0, 5.0], id: \.self) { z in
                    Button {
                        model.setZoom(z)
                        Task { await model.refreshSettings() }
                    } label: {
                        Text(abs(model.zoom - z) < 0.05 ? String(format: "%.1f×", model.zoom) : "\(Int(z))×")
                            .font(.footnote.weight(.semibold).monospacedDigit())
                            .frame(minWidth: 40, minHeight: 30)
                            .foregroundStyle(abs(model.zoom - z) < 0.05 ? .yellow : .white)
                            .background(.black.opacity(0.45), in: Capsule())
                    }
                    .disabled(model.recording || (model.settings.map { z > $0.maxZoom + 0.01 } ?? false))
                }
                if ![1.0, 2.0, 3.0, 5.0].contains(where: { abs(model.zoom - $0) < 0.05 }) {
                    Text(String(format: "%.1f×", model.zoom))
                        .font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.yellow)
                }
            }
            if let s = model.settings {
                Text(String(format: "focus from %d mm · lens %.2f%@ · ISO %.0f · %.1f ms", s.minFocusMM, s.lensPosition,
                            s.locked ? " held" : "", s.iso, s.exposureMS))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(.black.opacity(0.45), in: Capsule())
            }
        }
        .padding(.bottom, 6)
    }

    private var bottomPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    if model.recording {
                        Text("Recording · \(model.recordedFrames) frames")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.red)
                        Text("Keep the phone and light still; turn the stage slowly. Tap stop, or it stops after \(Int(ReaderModel.maxRecordSeconds)) s.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if let progress = model.combining {
                        Text("Lining up and combining frames…").font(.subheadline).foregroundStyle(.secondary)
                        ProgressView(value: progress)
                    } else if let reading = model.reading {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Reads").font(.subheadline).foregroundStyle(.secondary)
                            Text(reading).font(.system(.title2, design: .monospaced).bold())
                        }
                    } else {
                        Text(model.index == nil ? "Loading the index…" : "Looking for an imprint…")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Text("Fill the square with the pill. Light a stamped imprint from the side.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if model.cameraError == nil {
                    Button {
                        Task { @MainActor in await model.toggleRecording() }
                    } label: {
                        ZStack {
                            Circle().fill(.white.opacity(0.9)).frame(width: 56, height: 56)
                            if model.recording {
                                RoundedRectangle(cornerRadius: 4).fill(.red).frame(width: 22, height: 22)
                            } else if model.combining != nil {
                                ProgressView().tint(.black)
                            } else {
                                Circle().fill(.red).frame(width: 40, height: 40)
                            }
                        }
                    }
                    .disabled(model.capturing || model.combining != nil || model.index == nil)
                    .accessibilityLabel(model.recording ? "Stop recording" : "Record while the stage turns")

                    Button {
                        Task { @MainActor in await model.capture() }
                    } label: {
                        ZStack {
                            Circle().fill(.white).frame(width: 56, height: 56)
                            Circle().stroke(.black.opacity(0.4), lineWidth: 2).frame(width: 48, height: 48)
                            if model.capturing { ProgressView().tint(.black) }
                        }
                    }
                    .disabled(model.capturing || model.recording || model.combining != nil || model.index == nil)
                    .accessibilityLabel("Take a photo and add a note")
                }
            }

            if let result = model.result {
                if !result.confident {
                    Text("No confident match. Closest, for reference only:")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(result.candidates, id: \.group) { CandidateRow(candidate: $0) }
                    }
                }
                .frame(maxHeight: 180)
            }
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
    }
}

private struct CandidateRow: View {
    let candidate: Candidate

    var body: some View {
        let pill = candidate.best
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(candidate.group.capitalized).font(.subheadline.bold())
                Spacer()
                Text(String(format: "%.2f", candidate.score)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Text(details(pill)).font(.caption).foregroundStyle(.secondary)
            if !pill.dea.isEmpty {
                Text("Controlled substance, DEA \(pill.dea)").font(.caption.bold())
            }
            if let url = pill.labelURL {
                Link("Label on DailyMed", destination: url).font(.caption)
            }
        }
    }

    private func details(_ pill: Pill) -> String {
        var parts = ["imprint \(pill.imprint)", pill.colors.joined(separator: ", "), pill.shape]
        if let size = pill.sizeMM { parts.append(String(format: "%g mm", size)) }
        parts.append(pill.kind == "otc" ? "over the counter" : pill.kind == "rx" ? "prescription" : pill.kind)
        parts.append("\(candidate.products) listed product\(candidate.products == 1 ? "" : "s")")
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
