# MIEE Profile Picture Crop Editor — Regression Test Plan

> **Current Coverage:** [profile_picture_crop_and_avatar_test.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/test/profile_picture_crop_and_avatar_test.dart) has 8 tests, but **none** invoke `Save Photo` / `_executeCrop`, test portrait/landscape/square aspect ratios in the dialog, test EXIF orientations, or verify preview-vs-export pixel parity.

## Proposed Regression Test Cases

Use deterministic 4-quadrant color-coded JPEG/PNG fixtures (Top-Left=Red, Top-Right=Green, Bottom-Left=Blue, Bottom-Right=Yellow) so exported `512×512` pixels can be asserted directly.

### A. Aspect Ratio & Resolution Parity
1. **Square (1:1, `600×600`) default crop:** Open `ProfilePictureCropDialog`, tap `Save Photo`, decode returned `Uint8List`, assert `512×512` and all 4 quadrant colors in their expected corners.
2. **Portrait (9:16, `540×960`) default crop:** Assert `InteractiveViewer` child `SizedBox` has `width == viewportSize` and `height > viewportSize`; tap `Save Photo`; assert `512×512` output and center-band pixels (top/bottom edges cropped without vertical squash).
3. **Landscape (16:9, `960×540`) default crop:** Assert `InteractiveViewer` child `SizedBox` has `height == viewportSize` and `width > viewportSize`; tap `Save Photo`; assert `512×512` output and center-band pixels (left/right edges cropped without horizontal squash).
4. **Low-res (`128×128`) & High-res (`2400×1600`) images:** Verify clean upscale/downscale to `512×512` valid JPEG.
5. **Extreme aspect ratios (`100×1200`, `1200×100`):** Verify `512×512` output with zero out-of-bounds exceptions and preserved square aspect ratio.

### B. EXIF Orientation & Error States
6. **EXIF Orientation 6 (90° CW), 3 (180°), and 8 (270° CW):** Verify `img.bakeOrientation` and preview layout match upright orientation and export upright `512×512` quadrants.
7. **Corrupted/non-image bytes:** Assert error banner renders and `Save Photo` button is disabled (`onPressed == null`).

### C. Zoom, Pan, Reset & Boundary Clamping
8. **Zoom controls (`+`/`-` buttons and `Slider`):** Verify `±0.25` increments, clamping to `[1.0, 3.5]`, and center-relative zoom at `2.0x` cropping the inner 50% of the source image.
9. **Pan-to-quadrant parity:** Zoom to `2.5x`, drag `InteractiveViewer` onto Top-Left (Red) quadrant, tap `Save Photo`, assert exported center pixel is predominantly Red.
10. **Edge/boundary clamping:** Drag to edge limits and verify `cropW == cropH` is preserved (no aspect-ratio stretching into `512×512`) and no `#140D0F` gaps are exposed.
11. **Reset button (`Icons.restart_alt_rounded`):** Verify zoom resets to `1.0` and pan re-centers.

### D. Lifecycle & Responsive Sizing
12. **Cancel vs. Barrier tap:** Verify `barrierDismissible: false` and `Cancel` returns `null`.
13. **Mobile (`360×640`) vs. Desktop (`1280×800`) viewports (including `targetViewportSize == 300.0`):** Verify `_calculateLayout` executes for `300.0` and no overflow occurs.
