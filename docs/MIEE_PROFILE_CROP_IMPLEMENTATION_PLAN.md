# MIEE Profile Picture Crop Editor — Minimal Implementation Plan

> **Status:** Proposed plan only (not yet implemented per investigation-only constraint).
> **Packages retained:** `image_picker: ^1.1.2`, `image: ^4.8.0` (no new dependencies required).

## 1. Fix Preview Aspect-Ratio & `InteractiveViewer` Constraints
- **File:** [profile_picture_crop_dialog.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/profile/presentation/widgets/profile_picture_crop_dialog.dart)
- Set `constrained: false` on `InteractiveViewer` (line 314) so `SizedBox(width: _layoutWidth, height: _layoutHeight)` is **not** squashed to `targetViewportSize × targetViewportSize`.
- Replace `BoxFit.fill` (line 327) with `BoxFit.contain` (or `BoxFit.cover` inside the aspect-matched `_layoutWidth × _layoutHeight` box) so the rendered widget never stretches the decoded image.
- Remove `boundaryMargin: EdgeInsets.all(targetViewportSize * 0.4)` (use `EdgeInsets.zero`) so the image cannot be panned off-edge to expose `#140D0F` black gaps.

## 2. Fix `_calculateLayout` Initialization & `setState`
- **File:** [profile_picture_crop_dialog.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/profile/presentation/widgets/profile_picture_crop_dialog.dart)
- Track layout readiness with `_hasCalculatedLayoutForSize` (or `double? _lastLayoutViewportSize`) instead of comparing against the `300.0` default, so a `300.0` viewport still computes `_layoutWidth` and `_layoutHeight`.
- Trigger `setState(() { ... })` when `_layoutWidth` and `_layoutHeight` update so `InteractiveViewer`'s child `SizedBox` immediately rebuilds to the true aspect-ratio dimensions.

## 3. Align Circular Guide with Export Crop Region & Prevent Non-Square Clamping
- **File:** [profile_picture_crop_dialog.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/profile/presentation/widgets/profile_picture_crop_dialog.dart)
- **Preview-export parity:** Either crop the inscribed square of the circular guide (`[0.04 * viewportSize, 0.96 * viewportSize]`, matching `holeRadius: viewportSize * 0.46`) OR set `holeRadius: viewportSize * 0.50` so the circular guide touches the full `viewportSize × viewportSize` crop bounds.
- **Square-preserving bounds clamp in `_executeCrop`:**
  - Clamp `cropX` to `[0, image.width - 1]` and `cropY` to `[0, image.height - 1]`.
  - Compute `maxSquare = min(image.width - cropX, image.height - cropY)` and clamp `squareSize = min(squareSize, maxSquare)` so `cropW == cropH` **always** holds before `img.copyResize(cropped, width: 512, height: 512)`.
- **Off-thread export:** Run `_executeCrop` via `compute(_executeCrop, cropParams)` in `_handleSave` so UI remains responsive.

## 4. Optional Follow-up (Storage Cache-Busting)
- **File:** [profile_image_service.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/profile/data/profile_image_service.dart)
- Append `?t=${DateTime.now().millisecondsSinceEpoch}` to `publicUrl` after `upsert: true` upload so `Image.network` refreshes immediately, and support explicit clearing of `avatarUrl` in `UserProfile` on photo removal.

## 5. Risks & Mitigations
- **Risk:** Changing `boundaryMargin` to `EdgeInsets.zero` with `constrained: false` could prevent panning if `_layoutWidth == viewportSize` (e.g. square image at 1.0x zoom). **Mitigation:** That is desired at 1.0x zoom for a square image; once zoomed (`scale > 1.0`), `InteractiveViewer` automatically allows panning across the scaled overflow.
- **Risk:** Aligning `holeRadius` vs crop rect changes the exported framing by ~4% per edge compared to the old 92%-vs-100% mismatch. **Mitigation:** Verify with pixel-quadrant parity tests in `MIEE_PROFILE_CROP_REGRESSION_TESTS.md`.
