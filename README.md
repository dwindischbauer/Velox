# Velox

Native iOS-App für die **GoPro MISSION 1 PRO** (und neuere OpenGoPro-Kameras): **WLAN/BLE-Direktzugriff + Lightroom-Darkroom + Fujifilm-Presets & `.cube` LUTs** ohne doppelten Speicherverbrauch durch GoPro Quik.

Repository: https://github.com/dwindischbauer/Velox

## Features
- **OpenGoPro BLE + WLAN-Workflow:** GoPro per Bluetooth aufwecken, WLAN-SSID & Passwort automatisch auslesen und die SD-Karte direkt durchsuchen (`/gopro/media/list` + Thumbnails).
- **Zero-Double-Storage:** Nur ausgewählte `.GPR` RAWs oder `.MP4` (`GP-Log2`) Clips werden in den temporären App-Cache gestreamt, entwickelt, direkt in Apple Fotos gespeichert und sofort aus dem Cache gelöscht.
- **Natives `.GPR` RAW Decoding:** Bindet GoPros Open-Source-SDK (`gopro/gpr` mit ARM NEON) direkt in iOS ein (`GPR` → temporäres `DNG` → `CIRAWFilter`).
- **Lightroom `.xmp` + `.cube` 3D-LUTs:**
  - Importiert Adobe Lightroom `.xmp`-Presets (inkl. Belichtung, Kontrast, Lichter/Tiefen, 8-Kanal HSL-Mixer, Gradationskurve, Split Toning/Grading, Korn).
  - Lädt `.cube` 3D-LUTs (z. B. *GP-Log2 → Rec.709* Basis-LUT + kreative Film-LUTs) mit Live-Vorschau für Fotos **und** Videos.
  - 5 vorinstallierte Rezepte: *Classic Chrome*, *Portra 400*, *Acros B&W*, *CineStill 800T*, *GP-Log2 Natural*.

## Mit Codemagic als unsignierte `.ipa` bauen (AltStore / SideStore)

1. Dieses Projekt als eigenes GitHub-Repository pushen.
2. In **Codemagic** das Repository verbinden und den Workflow **`ios-sideload-unsigned`** (`codemagic.yaml`) auswählen.
3. Build starten — Codemagic kompiliert automatisch `gopro/gpr` für iOS `arm64`, generiert das Xcode-Projekt per `xcodegen` und erzeugt **`build/Velox-unsigned.ipa`**.
4. Die fertige `Velox-unsigned.ipa` am iPhone herunterladen und über **AltStore** oder **SideStore** (mit kostenloser Apple-ID) installieren.

> **Hinweis zu kostenlosen Apple-IDs:** Das Projekt nutzt bewusst **keine** kostenpflichtigen Entitlements (`NEHotspotConfiguration`, iCloud etc.). Beim Verbinden kopiert die App das GoPro-WLAN-Passwort automatisch in die Zwischenablage und öffnet die iOS-WLAN-Einstellungen.
