import AVFoundation
import AVKit
import CoreImage
import SwiftUI
import UniformTypeIdentifiers

enum EditorToolTab: String, CaseIterable, Identifiable {
    case recipes = "Rezepte"
    case light = "Licht"
    case color = "Farbe"
    case effects = "Effekte"
    case crop = "Schnitt"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .recipes: return "camera.filters"
        case .light: return "sun.max"
        case .color: return "paintpalette"
        case .effects: return "sparkles"
        case .crop: return "crop"
        }
    }
}

enum ColorSubTab: String, CaseIterable, Identifiable {
    case basic = "Weißabgleich"
    case hsl = "HSL-Mixer"
    case grading = "Grading"

    var id: String { rawValue }
}

struct StudioEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(TempCacheManager.self) private var tempCache
    @Environment(PresetStore.self) private var presetStore

    let target: EditorLaunchTarget

    @State private var parameters: EditParameters = .neutral
    @State private var undoStack: [EditParameters] = []
    @State private var redoStack: [EditParameters] = []
    @State private var activeRecipeID: UUID?

    @State private var activeTab: EditorToolTab = .recipes
    @State private var colorSubTab: ColorSubTab = .basic
    @State private var selectedHSLBand: HSLBand = .green
    @State private var showToneCurve = false

    // Image state
    @State private var sourceCIImage: CIImage?
    @State private var previewImage: UIImage?
    @State private var originalPreviewImage: UIImage?
    @State private var tempDNGURL: URL?
    @State private var isRAWSource = false
    @State private var histogramData: HistogramData = .empty
    @State private var showHistogram = true
    @State private var isShowingOriginal = false

    // Video state
    @State private var player: AVPlayer?
    @State private var videoRenderState = VideoRenderState(parameters: .neutral, luts: [])
    @State private var isPlayingVideo = false

    // Canvas gesture zoom
    @State private var zoomScale: CGFloat = 1.0
    @State private var committedZoomScale: CGFloat = 1.0

    // Loading / Export / Alerts
    @State private var isLoadingSource = true
    @State private var loadError: String?
    @State private var isExporting = false
    @State private var exportProgress: Double = 0
    @State private var exportSuccessMessage: String?
    @State private var showSaveRecipeAlert = false
    @State private var newRecipeName = ""
    @State private var showXMPImporter = false
    @State private var showCubeImporter = false
    @State private var renderTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            topToolbar

            ZStack {
                DarkroomColor.canvas

                if isLoadingSource {
                    VStack(spacing: 10) {
                        ProgressView()
                            .tint(DarkroomColor.accent)
                        Text(target.isVideo ? "Bereite Video-Pipeline vor" : "Dekodiere RAW-Sensordaten")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(DarkroomColor.textSecondary)
                    }
                } else if let loadError {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 26, weight: .medium))
                            .foregroundStyle(DarkroomColor.statusDestructive)
                        Text(loadError)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(DarkroomColor.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                } else if target.isVideo {
                    videoCanvas
                } else {
                    photoCanvas
                }

                // Live Histogram Overlay
                if showHistogram && !target.isVideo && !isLoadingSource && loadError == nil {
                    VStack {
                        HStack {
                            Spacer()
                            HistogramView(data: histogramData)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .allowsHitTesting(false)
                }

                // Export / Confirmation Toast
                if isExporting {
                    exportOverlay
                } else if let exportSuccessMessage {
                    VStack {
                        Spacer()
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(DarkroomColor.statusConnected)
                            Text(exportSuccessMessage)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(DarkroomColor.textPrimary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .darkroomSurface(cornerRadius: 20)
                        .padding(.bottom, 12)
                    }
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            toolDrawer
            bottomTabBar
        }
        .background(DarkroomColor.canvas.ignoresSafeArea())
        .statusBarHidden(false)
        .task {
            await loadMedia()
        }
        .onDisappear {
            renderTask?.cancel()
            player?.pause()
            cleanupTempFilesOnExit()
        }
        .onChange(of: parameters) { oldValue, newValue in
            scheduleRender(with: newValue)
        }
        .alert("Rezept speichern", isPresented: $showSaveRecipeAlert) {
            TextField("Rezeptname", text: $newRecipeName)
            Button("Speichern") {
                let saved = presetStore.saveCustomRecipe(name: newRecipeName, parameters: parameters)
                activeRecipeID = saved.id
                newRecipeName = ""
            }
            Button("Abbrechen", role: .cancel) {
                newRecipeName = ""
            }
        }
        .fileImporter(
            isPresented: $showXMPImporter,
            allowedContentTypes: [UTType(filenameExtension: "xmp") ?? .xml],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                if let imported = try? presetStore.importXMP(from: url) {
                    applyRecipe(imported)
                }
            }
        }
        .fileImporter(
            isPresented: $showCubeImporter,
            allowedContentTypes: [UTType(filenameExtension: "cube") ?? .plainText],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                if let lut = try? presetStore.importCubeLUT(from: url) {
                    commitUndoSnapshot()
                    parameters.creativeLUTID = lut.id
                    parameters.lutIntensity = 1.0
                }
            }
        }
    }

    // MARK: - Top Toolbar

    private var topToolbar: some View {
        HStack(spacing: 14) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(DarkroomColor.textPrimary)
                    .frame(width: 32, height: 32)
            }

            if isRAWSource || target.isVideo {
                Text(target.isVideo ? "LOG" : "RAW")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DarkroomColor.canvas)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(DarkroomColor.statusRaw)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }

            Spacer()

            Button {
                undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(undoStack.isEmpty ? DarkroomColor.textTertiary : DarkroomColor.textPrimary)
            }
            .disabled(undoStack.isEmpty)

            Button {
                redo()
            } label: {
                Image(systemName: "arrow.uturn.forward")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(redoStack.isEmpty ? DarkroomColor.textTertiary : DarkroomColor.textPrimary)
            }
            .disabled(redoStack.isEmpty)

            if !target.isVideo {
                Button {
                    withAnimation(.easeOut(duration: 0.15)) {
                        showHistogram.toggle()
                    }
                } label: {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(showHistogram ? DarkroomColor.accent : DarkroomColor.textSecondary)
                }
            }

            Button {
                resetAll()
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(parameters.isModified ? DarkroomColor.textPrimary : DarkroomColor.textTertiary)
            }
            .disabled(!parameters.isModified)

            if target.isVideo {
                Button("Exportieren") {
                    Task { await exportCurrentVideo() }
                }
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(DarkroomColor.accent)
                .foregroundStyle(DarkroomColor.canvas)
                .clipShape(Capsule())
                .disabled(isLoadingSource || isExporting || loadError != nil)
            } else {
                Menu {
                    Button {
                        Task { await exportCurrentPhoto(format: .jpeg) }
                    } label: {
                        Label("Als JPG in Fotos speichern", systemImage: "photo")
                    }
                    Button {
                        Task { await exportCurrentPhoto(format: .heic) }
                    } label: {
                        Label("Als HEIC in Fotos speichern", systemImage: "photo.stack")
                    }
                } label: {
                    Text("Exportieren")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(DarkroomColor.accent)
                        .foregroundStyle(DarkroomColor.canvas)
                        .clipShape(Capsule())
                }
                .disabled(isLoadingSource || isExporting || loadError != nil)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(DarkroomColor.surface)
        .overlay(alignment: .bottom) {
            Rectangle().fill(DarkroomColor.hairline).frame(height: 1)
        }
    }

    // MARK: - Canvases

    private var photoCanvas: some View {
        ZStack(alignment: .topLeading) {
            if let display = isShowingOriginal ? originalPreviewImage : previewImage {
                Image(uiImage: display)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(zoomScale)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        MagnificationGesture()
                            .onChanged { scale in
                                zoomScale = min(4.0, max(1.0, committedZoomScale * scale))
                            }
                            .onEnded { _ in
                                committedZoomScale = zoomScale
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.easeOut(duration: 0.18)) {
                            zoomScale = 1.0
                            committedZoomScale = 1.0
                        }
                    }
                    .onLongPressGesture(minimumDuration: 0.18, pressing: { pressing in
                        isShowingOriginal = pressing
                    }, perform: {})
            }

            if isShowingOriginal {
                Text("Original")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DarkroomColor.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(DarkroomColor.canvas.opacity(0.84))
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(DarkroomColor.hairline, lineWidth: 1))
                    .padding(12)
            }
        }
    }

    private var videoCanvas: some View {
        VStack(spacing: 0) {
            if let player {
                VideoPlayer(player: player)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            HStack(spacing: 12) {
                Button {
                    if isPlayingVideo {
                        player?.pause()
                        isPlayingVideo = false
                    } else {
                        player?.play()
                        isPlayingVideo = true
                    }
                } label: {
                    Image(systemName: isPlayingVideo ? "pause.fill" : "play.fill")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(DarkroomColor.textPrimary)
                }

                Text("Live-Vorschau mit aktivem Preset / LUT")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(DarkroomColor.textSecondary)

                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(DarkroomColor.surface)
        }
    }

    // MARK: - Tool Drawer

    private var toolDrawer: some View {
        VStack(spacing: 0) {
            Rectangle().fill(DarkroomColor.hairline).frame(height: 1)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 14) {
                    switch activeTab {
                    case .recipes:
                        recipesPanel
                    case .light:
                        lightPanel
                    case .color:
                        colorPanel
                    case .effects:
                        effectsPanel
                    case .crop:
                        cropPanel
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .frame(height: 220)
            .background(DarkroomColor.surface)
        }
    }

    private var recipesPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button {
                    showXMPImporter = true
                } label: {
                    Label(".xmp", systemImage: "doc.badge.plus")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(DarkroomColor.surfaceElevated)
                        .foregroundStyle(DarkroomColor.textPrimary)
                        .clipShape(Capsule())
                }

                Button {
                    showCubeImporter = true
                } label: {
                    Label(".cube LUT", systemImage: "cube")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(DarkroomColor.surfaceElevated)
                        .foregroundStyle(DarkroomColor.textPrimary)
                        .clipShape(Capsule())
                }

                Spacer()

                Button {
                    showSaveRecipeAlert = true
                } label: {
                    Label("Speichern", systemImage: "bookmark")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(DarkroomColor.surfaceElevated)
                        .foregroundStyle(DarkroomColor.accent)
                        .clipShape(Capsule())
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(presetStore.recipes) { recipe in
                        let isSelected = activeRecipeID == recipe.id
                        Button {
                            applyRecipe(recipe)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(recipe.name)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(isSelected ? DarkroomColor.canvas : DarkroomColor.textPrimary)
                                    .lineLimit(1)
                                Text(recipe.subtitle)
                                    .font(.system(size: 11, weight: .regular))
                                    .foregroundStyle(isSelected ? DarkroomColor.canvas.opacity(0.8) : DarkroomColor.textSecondary)
                                    .lineLimit(1)
                            }
                            .frame(width: 116, alignment: .leading)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 9)
                            .background(isSelected ? DarkroomColor.accent : DarkroomColor.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(isSelected ? DarkroomColor.accent : DarkroomColor.hairline, lineWidth: 1)
                            )
                        }
                    }
                }
            }

            if !presetStore.luts.isEmpty {
                HStack(spacing: 10) {
                    Menu {
                        Button("Keine Basis-LUT") {
                            commitUndoSnapshot()
                            parameters.baseLUTID = nil
                        }
                        ForEach(presetStore.luts) { lut in
                            Button(lut.name) {
                                commitUndoSnapshot()
                                parameters.baseLUTID = lut.id
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("Basis:")
                                .foregroundStyle(DarkroomColor.textSecondary)
                            Text(presetStore.lut(for: parameters.baseLUTID)?.name ?? "Keine")
                                .foregroundStyle(DarkroomColor.textPrimary)
                                .lineLimit(1)
                        }
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(DarkroomColor.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }

                    Menu {
                        Button("Keine Creative-LUT") {
                            commitUndoSnapshot()
                            parameters.creativeLUTID = nil
                        }
                        ForEach(presetStore.luts) { lut in
                            Button(lut.name) {
                                commitUndoSnapshot()
                                parameters.creativeLUTID = lut.id
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("Look:")
                                .foregroundStyle(DarkroomColor.textSecondary)
                            Text(presetStore.lut(for: parameters.creativeLUTID)?.name ?? "Keine")
                                .foregroundStyle(DarkroomColor.textPrimary)
                                .lineLimit(1)
                        }
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(DarkroomColor.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                }

                if parameters.creativeLUTID != nil {
                    PrecisionSlider(
                        label: "LUT-Intensität",
                        value: Binding(
                            get: { parameters.lutIntensity * 100 },
                            set: { parameters.lutIntensity = $0 / 100 }
                        ),
                        range: 0...100,
                        defaultValue: 100,
                        isBipolar: false,
                        unitSuffix: " %",
                        onEditingEnded: { commitUndoSnapshot() }
                    )
                }
            }
        }
    }

    private var lightPanel: some View {
        VStack(spacing: 12) {
            HStack {
                Spacer()
                Button(showToneCurve ? "Regler zeigen" : "Gradationskurve") {
                    withAnimation(.easeOut(duration: 0.16)) {
                        showToneCurve.toggle()
                    }
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(DarkroomColor.accent)
            }

            if showToneCurve {
                ToneCurveEditor(points: $parameters.toneCurve) {
                    commitUndoSnapshot()
                }
            } else {
                PrecisionSlider(label: "Belichtung", value: $parameters.exposure, range: -4...4, defaultValue: 0, unitSuffix: " EV", decimals: 2) { commitUndoSnapshot() }
                PrecisionSlider(label: "Kontrast", value: $parameters.contrast, range: -100...100, defaultValue: 0) { commitUndoSnapshot() }
                PrecisionSlider(label: "Lichter", value: $parameters.highlights, range: -100...100, defaultValue: 0) { commitUndoSnapshot() }
                PrecisionSlider(label: "Tiefen", value: $parameters.shadows, range: -100...100, defaultValue: 0) { commitUndoSnapshot() }
                PrecisionSlider(label: "Weiß", value: $parameters.whites, range: -100...100, defaultValue: 0) { commitUndoSnapshot() }
                PrecisionSlider(label: "Schwarz", value: $parameters.blacks, range: -100...100, defaultValue: 0) { commitUndoSnapshot() }
            }
        }
    }

    private var colorPanel: some View {
        VStack(spacing: 12) {
            Picker("Farbwerkzeug", selection: $colorSubTab) {
                ForEach(ColorSubTab.allCases) { sub in
                    Text(sub.rawValue).tag(sub)
                }
            }
            .pickerStyle(.segmented)

            switch colorSubTab {
            case .basic:
                PrecisionSlider(label: "Temperatur", value: $parameters.temperature, range: 2500...10500, defaultValue: 6500, isBipolar: true, unitSuffix: " K") { commitUndoSnapshot() }
                PrecisionSlider(label: "Tönung", value: $parameters.tint, range: -100...100, defaultValue: 0) { commitUndoSnapshot() }
                PrecisionSlider(label: "Dynamik", value: $parameters.vibrance, range: -100...100, defaultValue: 0) { commitUndoSnapshot() }
                PrecisionSlider(label: "Sättigung", value: $parameters.saturation, range: -100...100, defaultValue: 0) { commitUndoSnapshot() }

            case .hsl:
                HStack(spacing: 10) {
                    ForEach(HSLBand.allCases) { band in
                        let isSelected = selectedHSLBand == band
                        Button {
                            selectedHSLBand = band
                        } label: {
                            Circle()
                                .fill(Color(hexString: band.swatchHex))
                                .frame(width: 22, height: 22)
                                .overlay(
                                    Circle()
                                        .stroke(isSelected ? DarkroomColor.textPrimary : .clear, lineWidth: 2)
                                )
                        }
                    }
                    Spacer()
                    Text(selectedHSLBand.label)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DarkroomColor.textSecondary)
                }

                PrecisionSlider(
                    label: "Farbton",
                    value: Binding(
                        get: { parameters.hsl[selectedHSLBand].hue },
                        set: { parameters.hsl[selectedHSLBand].hue = $0 }
                    ),
                    range: -100...100,
                    defaultValue: 0
                ) { commitUndoSnapshot() }

                PrecisionSlider(
                    label: "Sättigung",
                    value: Binding(
                        get: { parameters.hsl[selectedHSLBand].saturation },
                        set: { parameters.hsl[selectedHSLBand].saturation = $0 }
                    ),
                    range: -100...100,
                    defaultValue: 0
                ) { commitUndoSnapshot() }

                PrecisionSlider(
                    label: "Luminanz",
                    value: Binding(
                        get: { parameters.hsl[selectedHSLBand].luminance },
                        set: { parameters.hsl[selectedHSLBand].luminance = $0 }
                    ),
                    range: -100...100,
                    defaultValue: 0
                ) { commitUndoSnapshot() }

            case .grading:
                PrecisionSlider(label: "Schatten Farbton", value: $parameters.colorGrading.shadowHue, range: 0...360, defaultValue: 0, isBipolar: false, unitSuffix: "°") { commitUndoSnapshot() }
                PrecisionSlider(label: "Schatten Sättigung", value: $parameters.colorGrading.shadowSaturation, range: 0...100, defaultValue: 0, isBipolar: false) { commitUndoSnapshot() }
                PrecisionSlider(label: "Lichter Farbton", value: $parameters.colorGrading.highlightHue, range: 0...360, defaultValue: 0, isBipolar: false, unitSuffix: "°") { commitUndoSnapshot() }
                PrecisionSlider(label: "Lichter Sättigung", value: $parameters.colorGrading.highlightSaturation, range: 0...100, defaultValue: 0, isBipolar: false) { commitUndoSnapshot() }
                PrecisionSlider(label: "Balance", value: $parameters.colorGrading.balance, range: -100...100, defaultValue: 0) { commitUndoSnapshot() }
            }
        }
    }

    private var effectsPanel: some View {
        VStack(spacing: 12) {
            PrecisionSlider(label: "Klarheit", value: $parameters.clarity, range: -100...100, defaultValue: 0) { commitUndoSnapshot() }
            PrecisionSlider(label: "Dunst entfernen", value: $parameters.dehaze, range: -100...100, defaultValue: 0) { commitUndoSnapshot() }
            PrecisionSlider(label: "Vignette", value: $parameters.vignette, range: -100...100, defaultValue: 0) { commitUndoSnapshot() }
            PrecisionSlider(label: "Filmkorn Stärke", value: $parameters.grainAmount, range: 0...100, defaultValue: 0, isBipolar: false) { commitUndoSnapshot() }
            PrecisionSlider(label: "Filmkorn Größe", value: $parameters.grainSize, range: 10...100, defaultValue: 35, isBipolar: false) { commitUndoSnapshot() }
            PrecisionSlider(label: "Schärfen", value: $parameters.sharpness, range: 0...100, defaultValue: 0, isBipolar: false) { commitUndoSnapshot() }
        }
    }

    private var cropPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            if target.isVideo {
                Text("Beschnitt gilt nur für Fotos. Videos werden im Original-Seitenverhältnis gerendert.")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(DarkroomColor.textSecondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(CropAspectRatio.allCases) { ratio in
                            let isSelected = parameters.aspectRatio == ratio
                            Button {
                                commitUndoSnapshot()
                                parameters.aspectRatio = ratio
                            } label: {
                                Text(ratio.rawValue)
                                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? DarkroomColor.canvas : DarkroomColor.textPrimary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(isSelected ? DarkroomColor.accent : DarkroomColor.surfaceElevated)
                                    .clipShape(Capsule())
                            }
                        }
                    }
                }

                PrecisionSlider(label: "Begradigen", value: $parameters.straightenDegrees, range: -45...45, defaultValue: 0, unitSuffix: "°", decimals: 1) {
                    commitUndoSnapshot()
                }
            }
        }
    }

    // MARK: - Bottom Tab Bar

    private var bottomTabBar: some View {
        HStack(spacing: 0) {
            ForEach(EditorToolTab.allCases) { tab in
                let isSelected = activeTab == tab
                Button {
                    activeTab = tab
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.symbolName)
                            .font(.system(size: 16, weight: .medium))
                        Text(tab.rawValue)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    }
                    .foregroundStyle(isSelected ? DarkroomColor.accent : DarkroomColor.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
            }
        }
        .background(DarkroomColor.surface)
        .overlay(alignment: .top) {
            Rectangle().fill(DarkroomColor.hairline).frame(height: 1)
        }
    }

    private var exportOverlay: some View {
        ZStack {
            DarkroomColor.canvas.opacity(0.78).ignoresSafeArea()
            VStack(spacing: 12) {
                if target.isVideo {
                    ProgressView(value: exportProgress)
                        .tint(DarkroomColor.accent)
                        .frame(width: 200)
                    Text("Rendere Video · \(Int((exportProgress * 100).rounded())) %")
                        .font(.system(size: 13, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(DarkroomColor.textPrimary)
                } else {
                    ProgressView()
                        .tint(DarkroomColor.accent)
                    Text("Entwickle volle RAW-Auflösung")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(DarkroomColor.textPrimary)
                }
            }
            .padding(20)
            .darkroomSurface(cornerRadius: 12)
        }
    }

    // MARK: - Pipeline Actions

    private func loadMedia() async {
        isLoadingSource = true
        loadError = nil

        if target.isVideo {
            let asset = AVURLAsset(url: target.localURL)
            // Preselect a base log LUT if user marked one
            if let defaultLogLUT = presetStore.luts.first(where: \.isBaseLogLUT) {
                parameters.baseLUTID = defaultLogLUT.id
            }
            videoRenderState.update(parameters: parameters, luts: presetStore.luts)
            do {
                let item = try await VideoExportPipeline.shared.makeLivePreviewPlayerItem(
                    asset: asset,
                    renderState: videoRenderState
                )
                self.player = AVPlayer(playerItem: item)
                self.isLoadingSource = false
            } catch {
                self.loadError = error.localizedDescription
                self.isLoadingSource = false
            }
            return
        }

        let sourceURL = target.localURL
        let dngOutURL = sourceURL.pathExtension.lowercased() == "gpr"
            ? tempCache.makeTempURL(filename: "\(sourceURL.deletingPathExtension().lastPathComponent).dng")
            : nil

        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                try ImageProcessingPipeline.shared.loadSourceImage(
                    from: sourceURL,
                    dngOutputURL: dngOutURL,
                    draftMode: true
                )
            }.value

            tempCache.refreshCacheSize()
            sourceCIImage = loaded.ciImage
            tempDNGURL = loaded.temporaryConvertedDNGURL
            isRAWSource = loaded.isRAW

            if let origCG = ImageProcessingPipeline.shared.renderCGImage(loaded.ciImage, maxDimension: 1800) {
                originalPreviewImage = UIImage(cgImage: origCG)
                previewImage = UIImage(cgImage: origCG)
            }
            histogramData = ImageProcessingPipeline.shared.computeHistogram(for: loaded.ciImage)
            isLoadingSource = false
        } catch {
            loadError = error.localizedDescription
            isLoadingSource = false
        }
    }

    private func scheduleRender(with newParams: EditParameters) {
        if target.isVideo {
            videoRenderState.update(parameters: newParams, luts: presetStore.luts)
            return
        }

        guard let sourceCIImage else { return }
        let lutsSnapshot = presetStore.luts
        renderTask?.cancel()
        renderTask = Task {
            let rendered = ImageProcessingPipeline.shared.render(
                source: sourceCIImage,
                parameters: newParams,
                luts: lutsSnapshot,
                includeCrop: true
            )
            let cgImg = ImageProcessingPipeline.shared.renderCGImage(rendered, maxDimension: 1800)
            let hist = ImageProcessingPipeline.shared.computeHistogram(for: rendered)
            guard !Task.isCancelled else { return }
            if let cgImg {
                self.previewImage = UIImage(cgImage: cgImg)
            }
            self.histogramData = hist
        }
    }

    private func applyRecipe(_ recipe: StudioRecipe) {
        commitUndoSnapshot()
        activeRecipeID = recipe.id
        var next = recipe.parameters
        if target.isVideo && next.baseLUTID == nil {
            next.baseLUTID = parameters.baseLUTID
        }
        parameters = next
    }

    private func commitUndoSnapshot() {
        if undoStack.last != parameters {
            undoStack.append(parameters)
            if undoStack.count > 30 {
                undoStack.removeFirst()
            }
            redoStack.removeAll()
        }
    }

    private func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(parameters)
        parameters = previous
    }

    private func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(parameters)
        parameters = next
    }

    private func resetAll() {
        commitUndoSnapshot()
        activeRecipeID = nil
        parameters = .neutral
    }

    private func exportCurrentPhoto(format: ExportImageFormat) async {
        isExporting = true
        do {
            try await PhotoLibraryExporter.shared.exportPhoto(
                sourceURL: target.localURL,
                parameters: parameters,
                luts: presetStore.luts,
                format: format,
                tempCache: tempCache,
                purgeSourceAfterExport: false
            )
            isExporting = false
            showConfirmation("Als \(format.rawValue) in Fotos gespeichert")
        } catch {
            isExporting = false
            loadError = error.localizedDescription
        }
    }

    private func exportCurrentVideo() async {
        player?.pause()
        isPlayingVideo = false
        isExporting = true
        exportProgress = 0
        do {
            try await VideoExportPipeline.shared.exportVideo(
                sourceURL: target.localURL,
                parameters: parameters,
                luts: presetStore.luts,
                tempCache: tempCache,
                purgeInputAfterExport: false,
                onProgress: { progress in
                    Task { @MainActor in
                        self.exportProgress = progress
                    }
                }
            )
            isExporting = false
            showConfirmation("Video in Fotos gespeichert")
        } catch {
            isExporting = false
            loadError = error.localizedDescription
        }
    }

    private func showConfirmation(_ message: String) {
        withAnimation(.easeOut(duration: 0.2)) {
            exportSuccessMessage = message
        }
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            withAnimation(.easeOut(duration: 0.2)) {
                exportSuccessMessage = nil
            }
        }
    }

    private func cleanupTempFilesOnExit() {
        var urls: [URL] = []
        if let tempDNGURL {
            urls.append(tempDNGURL)
        }
        if target.isTempCacheFile {
            urls.append(target.localURL)
        }
        tempCache.purge(urls: urls)
    }
}
