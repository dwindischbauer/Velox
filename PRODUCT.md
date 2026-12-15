# Velox — Product Context

## Purpose
Velox is a native iOS darkroom and wireless GoPro offload studio designed for the **GoPro MISSION 1 PRO** (and modern OpenGoPro-compatible cameras). It replaces the cluttered GoPro Quik + manual Lightroom mobile round-trip with a single zero-double-storage pipeline.

## Core User Workflow
1. **Connect via BLE + Wi-Fi (or USB-C):** Discover the GoPro over BLE (`FEA6`), enable its Wi-Fi Access Point (`03 17 01 01`), read SSID & password (`GPAPC`), and browse the SD card contact sheet (`/gopro/media/list` + `/gopro/media/thumbnail`).
2. **Streamed Offload (Zero Double Storage):** Only selected `.GPR` RAW photos, `.JPG` files, or `.MP4` (`GP-Log2`) videos are streamed directly into a temporary cache (`Caches/VeloxTemp/`).
3. **Fujifilm-Style Recipes, `.xmp` & `.cube` LUTs:** Apply built-in film recipes (*Classic Chrome*, *Portra 400*, *Acros B&W*, *CineStill 800T*, *GP-Log2 Natural*), imported Adobe Lightroom `.xmp` presets, or `.cube` 3D LUTs alongside full non-destructive RAW & Log controls (Light, Tone Curve, 8-band HSL, Color Grading, Clarity, Dehaze, Grain, Vignette, Crop).
4. **Export & Immediate Purge:** Render finished JPG/HEIC or LUT-graded MP4 straight into the iOS Photos Library (`PHPhotoLibrary`) and immediately purge temporary `.gpr`/`.dng`/`.mp4` files. Originals remain safely on the GoPro SD card.

## Distribution & Constraints
- Built via **Codemagic** (`mac_mini_m2`) as an unsigned `.ipa` (`build/Velox-unsigned.ipa`) for **AltStore / SideStore** sideloading with a free Apple ID.
- Strictly avoids paid-only entitlements (`NEHotspotConfiguration`, iCloud, Push).
- Language: German UI copy (concise, precision-oriented, no filler).
