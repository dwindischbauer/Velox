import SwiftUI

enum AppTab: Hashable {
    case camera
    case recipes
}

struct RootView: View {
    @Environment(GoProBLEManager.self) private var bleManager
    @Environment(TempCacheManager.self) private var tempCache
    @Environment(PresetStore.self) private var presetStore

    @State private var selectedTab: AppTab = .camera
    @State private var httpClient = GoProHTTPClient()
    @State private var activeEditorTarget: EditorLaunchTarget?
    @State private var incomingAlertMessage: String?

    var body: some View {
        TabView(selection: $selectedTab) {
            CameraBrowserView(httpClient: httpClient) { target in
                activeEditorTarget = target
            }
            .tabItem {
                Label("Kamera", systemImage: "camera.aperture")
            }
            .tag(AppTab.camera)

            PresetLibraryView()
                .tabItem {
                    Label("Rezepte", systemImage: "slider.horizontal.3")
                }
                .tag(AppTab.recipes)
        }
        .tint(DarkroomColor.accent)
        .fullScreenCover(item: $activeEditorTarget) { target in
            StudioEditorView(target: target)
                .environment(tempCache)
                .environment(presetStore)
        }
        .onOpenURL { url in
            handleIncomingFileURL(url)
        }
        .alert("Datei importiert", isPresented: Binding(
            get: { incomingAlertMessage != nil },
            set: { if !$0 { incomingAlertMessage = nil } }
        )) {
            Button("OK", role: .cancel) {
                incomingAlertMessage = nil
            }
        } message: {
            Text(incomingAlertMessage ?? "")
        }
    }

    private func handleIncomingFileURL(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "xmp":
            do {
                let recipe = try presetStore.importXMP(from: url)
                selectedTab = .recipes
                incomingAlertMessage = "Preset \"\(recipe.name)\" wurde importiert."
            } catch {
                incomingAlertMessage = error.localizedDescription
            }
        case "cube":
            do {
                let lut = try presetStore.importCubeLUT(from: url)
                selectedTab = .recipes
                incomingAlertMessage = "3D-LUT \"\(lut.name)\" wurde importiert."
            } catch {
                incomingAlertMessage = error.localizedDescription
            }
        case "gpr", "dng", "jpg", "jpeg", "heic", "mp4", "mov":
            if let cached = try? tempCache.copyIntoTempCache(from: url) {
                let isVid = (ext == "mp4" || ext == "mov")
                activeEditorTarget = EditorLaunchTarget(
                    localURL: cached,
                    displayTitle: url.lastPathComponent,
                    isVideo: isVid,
                    isTempCacheFile: true
                )
            }
        default:
            break
        }
    }
}
