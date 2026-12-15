import SwiftUI

struct BatchExportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(TempCacheManager.self) private var tempCache
    @Environment(PresetStore.self) private var presetStore

    let items: [CameraMediaItem]
    let httpClient: GoProHTTPClient
    let onComplete: () -> Void

    @State private var selectedRecipeID: UUID?
    @State private var selectedBaseLogLUTID: UUID?
    @State private var imageFormat: ExportImageFormat = .jpeg
    @State private var purgeAfterEachItem = true

    @State private var isRunning = false
    @State private var completedCount = 0
    @State private var currentItemName = ""
    @State private var currentPhaseText = ""
    @State private var currentItemProgress: Double = 0
    @State private var statusError: String?
    @State private var didFinish = false

    private var hasVideos: Bool {
        items.contains(where: \.isVideo)
    }

    private var hasPhotos: Bool {
        items.contains(where: { !$0.isVideo })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Auswahl") {
                    HStack {
                        Text("Dateien")
                        Spacer()
                        Text("\(items.count)")
                            .monospacedDigit()
                            .foregroundStyle(DarkroomColor.textSecondary)
                    }
                }

                Section("Rezept anwenden") {
                    Picker("Film-Rezept", selection: $selectedRecipeID) {
                        Text("Neutral").tag(Optional<UUID>.none)
                        ForEach(presetStore.recipes) { recipe in
                            Text(recipe.name).tag(Optional(recipe.id))
                        }
                    }

                    if hasVideos && !presetStore.luts.isEmpty {
                        Picker("Basis-LUT für Log-Videos", selection: $selectedBaseLogLUTID) {
                            Text("Keine").tag(Optional<UUID>.none)
                            ForEach(presetStore.luts) { lut in
                                Text(lut.name).tag(Optional(lut.id))
                            }
                        }
                    }
                }

                Section("Export & Speicher") {
                    if hasPhotos {
                        Picker("Foto-Format", selection: $imageFormat) {
                            ForEach(ExportImageFormat.allCases) { fmt in
                                Text(fmt.rawValue).tag(fmt)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    Toggle("Temp-RAW sofort nach Export löschen", isOn: $purgeAfterEachItem)

                    HStack {
                        Text("Aktueller Cache")
                        Spacer()
                        Text(tempCache.formattedCacheSize)
                            .monospacedDigit()
                            .foregroundStyle(DarkroomColor.textSecondary)
                    }
                }

                if isRunning || didFinish {
                    Section("Fortschritt") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(didFinish ? "Abgeschlossen" : currentItemName)
                                    .font(.system(size: 13, weight: .semibold))
                                    .lineLimit(1)
                                Spacer()
                                Text("\(completedCount)/\(items.count)")
                                    .font(.system(size: 13, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(DarkroomColor.accent)
                            }

                            ProgressView(value: Double(completedCount) + currentItemProgress, total: Double(max(items.count, 1)))
                                .tint(DarkroomColor.accent)

                            if !currentPhaseText.isEmpty {
                                Text(currentPhaseText)
                                    .font(.system(size: 12, weight: .regular))
                                    .foregroundStyle(DarkroomColor.textSecondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                if let statusError {
                    Section {
                        Text(statusError)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(DarkroomColor.statusDestructive)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(DarkroomColor.canvas)
            .navigationTitle("Batch-Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(didFinish ? "Schließen" : "Abbrechen") {
                        dismiss()
                    }
                    .disabled(isRunning)
                }

                ToolbarItem(placement: .confirmationAction) {
                    if didFinish {
                        Button("Fertig") {
                            onComplete()
                            dismiss()
                        }
                        .fontWeight(.semibold)
                    } else {
                        Button("Starten") {
                            Task { await runBatch() }
                        }
                        .fontWeight(.semibold)
                        .disabled(isRunning || items.isEmpty)
                    }
                }
            }
            .onAppear {
                if selectedRecipeID == nil {
                    selectedRecipeID = presetStore.recipes.first?.id
                }
                if selectedBaseLogLUTID == nil {
                    selectedBaseLogLUTID = presetStore.luts.first(where: \.isBaseLogLUT)?.id
                }
            }
        }
    }

    private func runBatch() async {
        isRunning = true
        didFinish = false
        statusError = nil
        completedCount = 0

        let params = presetStore.recipes.first(where: { $0.id == selectedRecipeID })?.parameters ?? .neutral
        let lutsSnapshot = presetStore.luts

        for item in items {
            currentItemName = item.preferredDownloadFilename
            currentItemProgress = 0
            currentPhaseText = "Lade von GoPro"

            let targetURL = tempCache.makeTempURL(filename: item.preferredDownloadFilename)
            do {
                _ = try await httpClient.downloadFile(
                    directory: item.directory,
                    filename: item.preferredDownloadFilename,
                    destinationURL: targetURL,
                    onProgress: { p in
                        Task { @MainActor in
                            self.currentItemProgress = p * 0.5
                        }
                    }
                )
                tempCache.refreshCacheSize()

                if item.isVideo {
                    currentPhaseText = "Rendere Video mit Preset"
                    var videoParams = params
                    if videoParams.baseLUTID == nil {
                        videoParams.baseLUTID = selectedBaseLogLUTID
                    }
                    try await VideoExportPipeline.shared.exportVideo(
                        sourceURL: targetURL,
                        parameters: videoParams,
                        luts: lutsSnapshot,
                        tempCache: tempCache,
                        purgeInputAfterExport: purgeAfterEachItem,
                        onProgress: { p in
                            Task { @MainActor in
                                self.currentItemProgress = 0.5 + p * 0.5
                            }
                        }
                    )
                } else {
                    currentPhaseText = "Entwickle RAW und speichere in Fotos"
                    try await PhotoLibraryExporter.shared.exportPhoto(
                        sourceURL: targetURL,
                        parameters: params,
                        luts: lutsSnapshot,
                        format: imageFormat,
                        tempCache: tempCache,
                        purgeSourceAfterExport: purgeAfterEachItem
                    )
                }

                completedCount += 1
                currentItemProgress = 0
            } catch {
                tempCache.purge(urls: [targetURL])
                statusError = "\(item.preferredDownloadFilename): \(error.localizedDescription)"
                isRunning = false
                return
            }
        }

        currentPhaseText = "Alle Dateien in Fotos gesichert"
        isRunning = false
        didFinish = true
    }
}
