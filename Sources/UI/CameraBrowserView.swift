import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

enum MediaFilter: String, CaseIterable, Identifiable {
    case all = "Alle"
    case raw = "RAW"
    case video = "Video"
    case photo = "Foto"

    var id: String { rawValue }
}

struct EditorLaunchTarget: Identifiable {
    let id = UUID()
    let localURL: URL
    let displayTitle: String
    let isVideo: Bool
    let isTempCacheFile: Bool
}

struct CameraBrowserView: View {
    @Environment(GoProBLEManager.self) private var bleManager
    @Environment(TempCacheManager.self) private var tempCache
    @Environment(PresetStore.self) private var presetStore

    let httpClient: GoProHTTPClient
    let onOpenEditor: (EditorLaunchTarget) -> Void

    @State private var mediaItems: [CameraMediaItem] = []
    @State private var isLoadingMedia = false
    @State private var isCameraReachable = false
    @State private var errorMessage: String?

    @State private var selectedFilter: MediaFilter = .all
    @State private var isSelectionMode = false
    @State private var selectedIDs: Set<String> = []

    @State private var showConnectionDrawer = false
    @State private var showBatchSheet = false
    @State private var showFileImporter = false
    @State private var selectedPhotoPickerItem: PhotosPickerItem?

    @State private var activeDownloadItem: CameraMediaItem?
    @State private var downloadProgress: Double = 0
    @State private var customHostText: String = "10.5.5.9"

    private let columns = [
        GridItem(.flexible(), spacing: DarkroomSpacing.gridGutter),
        GridItem(.flexible(), spacing: DarkroomSpacing.gridGutter),
        GridItem(.flexible(), spacing: DarkroomSpacing.gridGutter)
    ]

    var body: some View {
        VStack(spacing: 0) {
            topHeaderBar

            if showConnectionDrawer {
                connectionDrawer
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            filterStrip

            ZStack {
                DarkroomColor.canvas.ignoresSafeArea()

                if filteredItems.isEmpty {
                    emptyStateView
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: DarkroomSpacing.gridGutter) {
                            ForEach(filteredItems) { item in
                                MediaGridCell(
                                    item: item,
                                    thumbnailURL: httpClient.thumbnailURL(for: item),
                                    isSelected: selectedIDs.contains(item.id),
                                    isSelectionMode: isSelectionMode
                                )
                                .onTapGesture {
                                    handleTap(on: item)
                                }
                            }
                        }
                        .padding(.bottom, isSelectionMode && !selectedIDs.isEmpty ? 84 : 16)
                    }
                    .refreshable {
                        await loadMediaList()
                    }
                }

                if let activeItem = activeDownloadItem {
                    downloadOverlay(item: activeItem, progress: downloadProgress)
                }
            }

            if isSelectionMode && !selectedIDs.isEmpty {
                batchActionBar
            }
        }
        .background(DarkroomColor.canvas)
        .sheet(isPresented: $showBatchSheet) {
            BatchExportSheet(
                items: selectedItems,
                httpClient: httpClient,
                onComplete: {
                    selectedIDs.removeAll()
                    isSelectionMode = false
                }
            )
            .environment(tempCache)
            .environment(presetStore)
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [
                UTType(filenameExtension: "gpr") ?? .data,
                .rawImage,
                .image,
                .movie,
                .mpeg4Movie
            ],
            allowsMultipleSelection: false
        ) { result in
            handleImportedLocalFile(result)
        }
        .onChange(of: selectedPhotoPickerItem) { _, newValue in
            guard let newValue else { return }
            Task {
                await importFromPhotosPicker(newValue)
            }
        }
        .task {
            customHostText = httpClient.config.host
            await refreshReachabilityAndMedia()
        }
    }

    // MARK: - Top Header

    private var topHeaderBar: some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    showConnectionDrawer.toggle()
                }
            } label: {
                HStack(spacing: 7) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 8, height: 8)

                    Text(connectionTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(DarkroomColor.textPrimary)
                        .lineLimit(1)

                    Image(systemName: showConnectionDrawer ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(DarkroomColor.textSecondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(DarkroomColor.surfaceElevated)
                .clipShape(Capsule())
            }

            Spacer()

            // Temp Cache Pill
            Menu {
                Text("Temporärer Cache: \(tempCache.formattedCacheSize)")
                Button("Cache jetzt leeren", role: .destructive) {
                    tempCache.purgeAll()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "internaldrive")
                        .font(.system(size: 11, weight: .medium))
                    Text(tempCache.formattedCacheSize)
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                }
                .foregroundStyle(tempCache.totalCacheBytes > 0 ? DarkroomColor.textPrimary : DarkroomColor.textSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(DarkroomColor.surfaceElevated)
                .clipShape(Capsule())
            }

            // Local file / Photos import
            Menu {
                Button {
                    showFileImporter = true
                } label: {
                    Label("Datei (.GPR / .DNG / .MP4) öffnen", systemImage: "folder")
                }

                PhotosPicker(selection: $selectedPhotoPickerItem, matching: .any(of: [.images, .videos])) {
                    Label("Aus Fotos-Mediathek öffnen", systemImage: "photo.on.rectangle")
                }
            } label: {
                Image(systemName: "plus.circle")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(DarkroomColor.textPrimary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(DarkroomColor.surface)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(DarkroomColor.hairline)
                .frame(height: 1)
        }
    }

    // MARK: - BLE & Wi-Fi Connection Drawer

    private var connectionDrawer: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("GoPro Verbindung")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(DarkroomColor.textPrimary)
                    Text(bleManager.state.statusText)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(DarkroomColor.textSecondary)
                }

                Spacer()

                if case .scanning = bleManager.state {
                    Button("Stopp") {
                        bleManager.stopScan()
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DarkroomColor.textSecondary)
                } else {
                    Button("BLE-Scan") {
                        bleManager.startScan()
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DarkroomColor.accent)
                }
            }

            if !bleManager.discoveredCameras.isEmpty {
                VStack(spacing: 6) {
                    ForEach(bleManager.discoveredCameras) { cam in
                        Button {
                            bleManager.connect(to: cam)
                        } label: {
                            HStack {
                                Image(systemName: "camera")
                                    .font(.system(size: 13, weight: .medium))
                                Text(cam.name)
                                    .font(.system(size: 13, weight: .medium))
                                Spacer()
                                Text("\(cam.rssi) dBm")
                                    .font(.system(size: 11, weight: .regular))
                                    .monospacedDigit()
                                    .foregroundStyle(DarkroomColor.textTertiary)
                                Text("Koppeln")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(DarkroomColor.accent)
                            }
                            .foregroundStyle(DarkroomColor.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(DarkroomColor.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
            }

            if !bleManager.wifiSSID.isEmpty || !bleManager.wifiPassword.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("WLAN: \(bleManager.wifiSSID.isEmpty ? "GoPro AP" : bleManager.wifiSSID)")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(DarkroomColor.textPrimary)
                            if !bleManager.wifiPassword.isEmpty {
                                Text("Passwort: \(bleManager.wifiPassword)")
                                    .font(.system(size: 12, weight: .regular))
                                    .monospacedDigit()
                                    .foregroundStyle(DarkroomColor.textSecondary)
                            }
                        }

                        Spacer()

                        if !bleManager.wifiPassword.isEmpty {
                            Button(bleManager.passwordCopiedBanner ? "Kopiert" : "Kopieren") {
                                bleManager.copyPasswordToClipboard()
                            }
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(DarkroomColor.surfaceElevated)
                            .foregroundStyle(DarkroomColor.textPrimary)
                            .clipShape(Capsule())
                        }

                        Button("WLAN öffnen") {
                            bleManager.openSystemWiFiSettings()
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(DarkroomColor.accent)
                        .foregroundStyle(DarkroomColor.canvas)
                        .clipShape(Capsule())
                    }
                }
            }

            // Host / USB-C Endpoint + Refresh
            HStack(spacing: 8) {
                TextField("10.5.5.9", text: $customHostText)
                    .font(.system(size: 13, weight: .regular))
                    .monospacedDigit()
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(DarkroomColor.canvas)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(DarkroomColor.hairline, lineWidth: 1)
                    )

                Button("SD-Karte laden") {
                    httpClient.config = GoProEndpointConfig(host: customHostText, port: 8080)
                    Task {
                        await loadMediaList()
                    }
                }
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(DarkroomColor.surfaceElevated)
                .foregroundStyle(DarkroomColor.accent)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
        .padding(14)
        .background(DarkroomColor.surface)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(DarkroomColor.hairline)
                .frame(height: 1)
        }
    }

    // MARK: - Filter Strip

    private var filterStrip: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(MediaFilter.allCases) { filter in
                        let isActive = selectedFilter == filter
                        Button {
                            selectedFilter = filter
                        } label: {
                            Text(filter.rawValue)
                                .font(.system(size: 13, weight: isActive ? .semibold : .medium))
                                .foregroundStyle(isActive ? DarkroomColor.canvas : DarkroomColor.textSecondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(isActive ? DarkroomColor.textPrimary : DarkroomColor.surfaceElevated)
                                .clipShape(Capsule())
                        }
                    }
                }
            }

            Spacer()

            if !filteredItems.isEmpty {
                Button(isSelectionMode ? "Fertig" : "Auswählen") {
                    isSelectionMode.toggle()
                    if !isSelectionMode {
                        selectedIDs.removeAll()
                    }
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DarkroomColor.accent)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(DarkroomColor.canvas)
    }

    // MARK: - Empty State

    private var emptyStateView: some View {
        VStack(spacing: 14) {
            Image(systemName: isLoadingMedia ? "arrow.triangle.2.circlepath" : "camera.viewfinder")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(DarkroomColor.textTertiary)

            VStack(spacing: 4) {
                Text(isLoadingMedia ? "Lade Medienliste" : (isCameraReachable ? "Keine passenden Dateien" : "Mit GoPro verbinden"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(DarkroomColor.textPrimary)

                Text(errorMessage ?? "Starte den BLE-Scan oben, verbinde das GoPro-WLAN und ziehe nur die gewünschten RAWs oder Videos aufs iPhone.")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(DarkroomColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }

            HStack(spacing: 10) {
                Button("Verbinden") {
                    withAnimation(.easeOut(duration: 0.2)) {
                        showConnectionDrawer = true
                    }
                    bleManager.startScan()
                }
                .font(.system(size: 14, weight: .semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(DarkroomColor.accent)
                .foregroundStyle(DarkroomColor.canvas)
                .clipShape(Capsule())

                Button("Lokal öffnen") {
                    showFileImporter = true
                }
                .font(.system(size: 14, weight: .medium))
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(DarkroomColor.surfaceElevated)
                .foregroundStyle(DarkroomColor.textPrimary)
                .clipShape(Capsule())
            }
            .padding(.top, 4)
        }
        .padding(24)
    }

    // MARK: - Download Overlay & Batch Bar

    private func downloadOverlay(item: CameraMediaItem, progress: Double) -> some View {
        ZStack {
            DarkroomColor.canvas.opacity(0.78).ignoresSafeArea()

            VStack(spacing: 12) {
                Text("Lade \(item.preferredDownloadFilename)")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DarkroomColor.textPrimary)
                    .lineLimit(1)

                ProgressView(value: progress)
                    .tint(DarkroomColor.accent)
                    .frame(width: 220)

                Text("\(Int((progress * 100).rounded())) % · \(item.formattedSize)")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(DarkroomColor.textSecondary)
            }
            .padding(20)
            .darkroomSurface(cornerRadius: 12)
        }
    }

    private var batchActionBar: some View {
        HStack {
            Text("\(selectedIDs.count) ausgewählt")
                .font(.system(size: 14, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(DarkroomColor.textPrimary)

            Spacer()

            Button("Rezept & Exportieren") {
                showBatchSheet = true
            }
            .font(.system(size: 14, weight: .semibold))
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(DarkroomColor.accent)
            .foregroundStyle(DarkroomColor.canvas)
            .clipShape(Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(DarkroomColor.surface)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(DarkroomColor.hairline)
                .frame(height: 1)
        }
    }

    // MARK: - Logic

    private var filteredItems: [CameraMediaItem] {
        switch selectedFilter {
        case .all:
            return mediaItems
        case .raw:
            return mediaItems.filter { $0.kind == .rawPhoto }
        case .video:
            return mediaItems.filter { $0.kind == .video }
        case .photo:
            return mediaItems.filter { $0.kind == .photo || $0.kind == .rawPhoto }
        }
    }

    private var selectedItems: [CameraMediaItem] {
        filteredItems.filter { selectedIDs.contains($0.id) }
    }

    private var statusDotColor: Color {
        if isCameraReachable { return DarkroomColor.statusConnected }
        if case .ready = bleManager.state { return DarkroomColor.statusRaw }
        return DarkroomColor.textTertiary
    }

    private var connectionTitle: String {
        if isCameraReachable {
            return "MISSION 1 PRO · \(mediaItems.count)"
        }
        if case .ready(let name) = bleManager.state {
            return "\(name) (BLE)"
        }
        return "GoPro verbinden"
    }

    private func handleTap(on item: CameraMediaItem) {
        if isSelectionMode {
            if selectedIDs.contains(item.id) {
                selectedIDs.remove(item.id)
            } else {
                selectedIDs.insert(item.id)
            }
            return
        }

        Task {
            await pullAndOpenInStudio(item)
        }
    }

    private func refreshReachabilityAndMedia() async {
        let reachable = await httpClient.pingCamera()
        isCameraReachable = reachable
        if reachable {
            await loadMediaList()
        }
    }

    private func loadMediaList() async {
        isLoadingMedia = true
        errorMessage = nil
        do {
            let items = try await httpClient.fetchMediaList()
            mediaItems = items
            isCameraReachable = true
        } catch {
            isCameraReachable = false
            errorMessage = error.localizedDescription
        }
        isLoadingMedia = false
    }

    private func pullAndOpenInStudio(_ item: CameraMediaItem) async {
        activeDownloadItem = item
        downloadProgress = 0
        errorMessage = nil

        let targetName = item.preferredDownloadFilename
        let dest = tempCache.makeTempURL(filename: targetName)

        do {
            _ = try await httpClient.downloadFile(
                directory: item.directory,
                filename: targetName,
                destinationURL: dest,
                onProgress: { fraction in
                    Task { @MainActor in
                        self.downloadProgress = fraction
                    }
                }
            )
            tempCache.refreshCacheSize()
            activeDownloadItem = nil
            onOpenEditor(
                EditorLaunchTarget(
                    localURL: dest,
                    displayTitle: targetName,
                    isVideo: item.isVideo,
                    isTempCacheFile: true
                )
            )
        } catch {
            activeDownloadItem = nil
            tempCache.purge(urls: [dest])
            errorMessage = error.localizedDescription
        }
    }

    private func handleImportedLocalFile(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        do {
            let cachedURL = try tempCache.copyIntoTempCache(from: url)
            let ext = cachedURL.pathExtension.lowercased()
            let isVid = (ext == "mp4" || ext == "mov")
            onOpenEditor(
                EditorLaunchTarget(
                    localURL: cachedURL,
                    displayTitle: url.lastPathComponent,
                    isVideo: isVid,
                    isTempCacheFile: true
                )
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func importFromPhotosPicker(_ item: PhotosPickerItem) async {
        defer { selectedPhotoPickerItem = nil }
        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
        let tempURL = tempCache.makeTempURL(filename: "import.\(ext)")
        do {
            try data.write(to: tempURL)
            tempCache.refreshCacheSize()
            let isVid = (ext.lowercased() == "mp4" || ext.lowercased() == "mov")
            onOpenEditor(
                EditorLaunchTarget(
                    localURL: tempURL,
                    displayTitle: tempURL.lastPathComponent,
                    isVideo: isVid,
                    isTempCacheFile: true
                )
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct MediaGridCell: View {
    let item: CameraMediaItem
    let thumbnailURL: URL?
    let isSelected: Bool
    let isSelectionMode: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottomLeading) {
                AsyncImage(url: thumbnailURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    default:
                        Rectangle()
                            .fill(DarkroomColor.surfaceElevated)
                            .overlay {
                                Image(systemName: item.isVideo ? "video" : "photo")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(DarkroomColor.textTertiary)
                            }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.width)
                .clipped()

                // Subtle bottom legibility gradient only behind badges
                LinearGradient(
                    colors: [.clear, Color.black.opacity(0.65)],
                    startPoint: .center,
                    endPoint: .bottom
                )

                HStack(spacing: 4) {
                    if let badge = item.kind.badgeText {
                        Text(badge)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(DarkroomColor.canvas)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(DarkroomColor.statusRaw)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }

                    Spacer()

                    if let dur = item.formattedDuration {
                        Text(dur)
                            .font(.system(size: 10, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(DarkroomColor.textPrimary)
                    }
                }
                .padding(5)

                if isSelectionMode {
                    VStack {
                        HStack {
                            Spacer()
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20, weight: .medium))
                                .foregroundStyle(isSelected ? DarkroomColor.accent : DarkroomColor.textPrimary)
                                .padding(6)
                        }
                        Spacer()
                    }
                }
            }
            .overlay(
                Rectangle()
                    .stroke(isSelected ? DarkroomColor.accent : .clear, lineWidth: 2)
            )
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
