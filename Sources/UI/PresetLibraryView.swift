import SwiftUI
import UniformTypeIdentifiers

struct PresetLibraryView: View {
    @Environment(PresetStore.self) private var presetStore

    @State private var showXMPImporter = false
    @State private var showCubeImporter = false
    @State private var renamingRecipe: StudioRecipe?
    @State private var renameText = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(DarkroomColor.statusDestructive)
                    }
                }

                Section {
                    ForEach(presetStore.recipes) { recipe in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(recipe.name)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(DarkroomColor.textPrimary)
                                Text(recipe.subtitle)
                                    .font(.system(size: 12, weight: .regular))
                                    .foregroundStyle(DarkroomColor.textSecondary)
                            }

                            Spacer()

                            if recipe.parameters.creativeLUTID != nil || recipe.parameters.baseLUTID != nil {
                                Text("LUT")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(DarkroomColor.accent)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(DarkroomColor.surfaceElevated)
                                    .clipShape(Capsule())
                            }
                        }
                        .contentShape(Rectangle())
                        .swipeActions(edge: .trailing) {
                            if recipe.isRemovable {
                                Button("Löschen", role: .destructive) {
                                    presetStore.deleteRecipe(recipe)
                                }
                            }
                            Button("Duplizieren") {
                                presetStore.duplicateRecipe(recipe)
                            }
                            .tint(DarkroomColor.accent)
                        }
                        .contextMenu {
                            Button("Duplizieren") {
                                presetStore.duplicateRecipe(recipe)
                            }
                            if recipe.isRemovable {
                                Button("Umbenennen") {
                                    renameText = recipe.name
                                    renamingRecipe = recipe
                                }
                                Button("Löschen", role: .destructive) {
                                    presetStore.deleteRecipe(recipe)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Film-Rezepte & XMP-Presets")
                }

                Section {
                    if presetStore.luts.isEmpty {
                        Text("Noch keine .cube LUTs importiert. Perfekt für GP-Log2 Konvertierung oder Fuji-Simulationen.")
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(DarkroomColor.textSecondary)
                    } else {
                        ForEach(presetStore.luts) { lut in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(lut.name)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(DarkroomColor.textPrimary)
                                    Text("\(lut.dimension)×\(lut.dimension)×\(lut.dimension) 3D LUT")
                                        .font(.system(size: 12, weight: .regular))
                                        .monospacedDigit()
                                        .foregroundStyle(DarkroomColor.textSecondary)
                                }

                                Spacer()

                                Button {
                                    presetStore.toggleBaseLogFlag(for: lut)
                                } label: {
                                    Text(lut.isBaseLogLUT ? "Basis-Log" : "Creative")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(lut.isBaseLogLUT ? DarkroomColor.statusRaw : DarkroomColor.textSecondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(DarkroomColor.surfaceElevated)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .swipeActions(edge: .trailing) {
                                Button("Löschen", role: .destructive) {
                                    presetStore.deleteLUT(lut)
                                }
                            }
                        }
                    }
                } header: {
                    Text("3D-LUTs (.cube)")
                }
            }
            .scrollContentBackground(.hidden)
            .background(DarkroomColor.canvas)
            .navigationTitle("Rezepte & LUTs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            showXMPImporter = true
                        } label: {
                            Label(".xmp Preset importieren", systemImage: "doc.badge.plus")
                        }

                        Button {
                            showCubeImporter = true
                        } label: {
                            Label(".cube 3D-LUT importieren", systemImage: "cube")
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(DarkroomColor.accent)
                    }
                }
            }
            .fileImporter(
                isPresented: $showXMPImporter,
                allowedContentTypes: [UTType(filenameExtension: "xmp") ?? .xml],
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result {
                    for url in urls {
                        do {
                            try presetStore.importXMP(from: url)
                            errorMessage = nil
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                }
            }
            .fileImporter(
                isPresented: $showCubeImporter,
                allowedContentTypes: [UTType(filenameExtension: "cube") ?? .plainText],
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result {
                    for url in urls {
                        do {
                            try presetStore.importCubeLUT(from: url)
                            errorMessage = nil
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                }
            }
            .alert("Rezept umbenennen", isPresented: Binding(
                get: { renamingRecipe != nil },
                set: { if !$0 { renamingRecipe = nil } }
            )) {
                TextField("Name", text: $renameText)
                Button("Speichern") {
                    if let recipe = renamingRecipe {
                        presetStore.renameRecipe(recipe, to: renameText)
                    }
                    renamingRecipe = nil
                }
                Button("Abbrechen", role: .cancel) {
                    renamingRecipe = nil
                }
            }
        }
    }
}
