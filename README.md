# Instagram Square Resize

Native macOS app for preparing image folders for Instagram feed upload.

It processes every supported image in a folder and writes the results into an `ins` subfolder next to the originals.

## What It Does

- Converts images to RGB-compatible JPEG output
- Resizes each image to fit inside a `1080 x 1080` square
- Centers the resized image on a white `1080 x 1080` canvas
- Saves as `.jpg` with the same base filename
- Starts at JPEG quality `100`
- Lowers quality one step at a time until the file is strictly under `1,048,576` bytes

## Supported Input Formats

- `.jpg`
- `.jpeg`
- `.png`
- `.bmp`
- `.gif`
- `.tif`
- `.tiff`
- `.webp`
- `.heic`
- `.heif`

## Usage

### Open The App

Launch:

- [build/Instagram Square Resize.app](</Users/max/Documents/Instagram/build/Instagram Square Resize.app>)

### Process A Folder

Use either of these:

1. Drag a folder anywhere into the app window
2. Drag a folder onto the app icon in Finder
3. Click `Choose Folder`

The app starts processing immediately after a folder is dropped or selected.

Output is written to:

- `your-folder/ins`

## Build

Rebuild the app with:

```bash
./build_app.sh
```

This creates:

- `build/Instagram Square Resize.app`

## Project Files

- [InstagramImagePrep.swift](/Users/max/Documents/Instagram/InstagramImagePrep.swift): native macOS app source
- [build_app.sh](/Users/max/Documents/Instagram/build_app.sh): app build script
- [assets/app-icon.png](/Users/max/Documents/Instagram/assets/app-icon.png): source icon artwork
- [build/Instagram Square Resize.app](</Users/max/Documents/Instagram/build/Instagram Square Resize.app>): built app bundle

## Git Notes

Recommended files to track:

- `InstagramImagePrep.swift`
- `build_app.sh`
- `assets/app-icon.png`
- `README.md`

Recommended files to ignore:

- `.DS_Store`
- `build/`
- temporary output folders such as `ins/`
