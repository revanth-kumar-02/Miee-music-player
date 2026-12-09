# MIEE Profile Picture Crop Editor — Root Cause Report

> **Scope:** Investigation-only report. No source files, dependencies, storage schemas, or user data were modified.

## 1. Executive Summary
The profile-picture crop editor (`ProfilePictureCropDialog` in [profile_picture_crop_dialog.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/profile/presentation/widgets/profile_picture_crop_dialog.dart)) exhibits **confirmed geometric distortion and preview-vs-export mismatch** caused by `InteractiveViewer` running with default `constrained: true` inside a tight `Stack(fit: StackFit.expand)` paired with `BoxFit.fill`, compounded by `_calculateLayout` state bugs, permissive `boundaryMargin`, independent `cropW`/`cropH` clamping during export, and a 92%-vs-100% circular guide mismatch.

---

## 2. Confirmed Findings vs. Hypotheses

### Confirmed Findings

1. **Preview forces non-square images into a 1:1 square (`BoxFit.fill` + `InteractiveViewer(constrained: true)`):**
   - In [profile_picture_crop_dialog.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/profile/presentation/widgets/profile_picture_crop_dialog.dart#L288-L331), `SizedBox(width: targetViewportSize, height: targetViewportSize)` -> `LayoutBuilder` -> `Stack(fit: StackFit.expand)` passes **tight** square constraints to `InteractiveViewer`.
   - `InteractiveViewer` (line 314) leaves `constrained` at its default `true`, so it forces its child `SizedBox(width: _layoutWidth, height: _layoutHeight)` (lines 322–324) to `targetViewportSize × targetViewportSize`, ignoring `_layoutWidth` and `_layoutHeight`.
   - `Image.memory(..., fit: BoxFit.fill)` (line 327) then stretches/squashes any landscape or portrait photo into a 1:1 square in the preview.

2. **`_calculateLayout` skipped at `300.0` and missing `setState()`:**
   - `_viewportSize`, `_layoutWidth`, and `_layoutHeight` all initialize to `300.0` (lines 47–49).
   - `LayoutBuilder` (line 304) only schedules `_calculateLayout(targetViewportSize)` when `_viewportSize != targetViewportSize`. On screens where `targetViewportSize == 300.0`, `_calculateLayout` never executes.
   - Even when it does run (lines 109–126), `_calculateLayout` mutates `_layoutWidth` and `_layoutHeight` without calling `setState()`, and `_onTransformChanged` (lines 65–73) skips `setState()` because `|1.0 - 1.0| <= 0.02`.

3. **Mismatched initial translation & permissive `boundaryMargin` expose `#140D0F` black regions:**
   - `_calculateLayout` computes `initialTx = (viewportSize - _layoutWidth) / 2` (negative for landscape) and `initialTy = (viewportSize - _layoutHeight) / 2` (negative for portrait). Because `InteractiveViewer` actually clamps the child to `targetViewportSize × targetViewportSize`, applying `initialTx < 0` shifts the image off-edge and exposes the `#140D0F` container background.
   - `boundaryMargin: EdgeInsets.all(targetViewportSize * 0.4)` (line 321) allows panning up to 40% of the viewport past any edge, exposing `#140D0F` black bars above/below or left/right.

4. **Export bounds clamping breaks 1:1 aspect ratio before `copyResize(512, 512)`:**
   - In `_executeCrop` ([profile_picture_crop_dialog.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/profile/presentation/widgets/profile_picture_crop_dialog.dart#L569-L637)), lines 595–597 enforce `cropW = cropH = min(cropW, cropH)`, but lines 600–607 then clamp `cropX`, `cropY`, `cropW`, and `cropH` **independently** (`if (cropX + cropW > image.width) cropW = image.width - cropX;`).
   - When panned near/past an edge, `cropW != cropH`, and `img.copyResize(cropped, width: 512, height: 512)` (lines 628–633) stretches that non-square region into `512 × 512`.

5. **Circular crop guide (92%) vs. exported square (100%) mismatch:**
   - `_CircularHoleMaskPainter` (lines 337–341, 488–536) draws a circular hole with `holeRadius: targetViewportSize * 0.46` (diameter = `92%` of viewport).
   - `_executeCrop` (lines 577–587) crops `[0, viewportSize]` (`100%` of viewport), including the 4% darkened border on every side.

6. **ProfileAvatar display introduces no distortion; secondary storage/sync issues exist:**
   - [profile_avatar.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/shared/widgets/profile_avatar.dart#L44-L128) renders a `size × size` circle with `BoxFit.cover`, which displays `512 × 512` JPEGs without distortion.
   - [profile_image_service.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/profile/data/profile_image_service.dart#L139-L151) uploads to static `'avatar_${authUser.uid}.jpg'` without a cache-busting query parameter, and `removeProfilePicture` (line 220) calls `existingCloud.copyWith(avatarUrl: null)` which does not clear `avatarUrl` because `UserProfile.copyWith` uses `avatarUrl ?? this.avatarUrl`.

7. **Synchronous UI-thread crop execution & missing interactive rotation:**
   - `_handleSave` (line 190) calls `_executeCrop` synchronously on the UI thread instead of `compute()`.
   - `InteractiveViewer` has no rotation gesture/control (only EXIF `img.bakeOrientation` on decode).

### Hypotheses
- **Why black bars appear above/below at rest in the user screenshot:** Under the current `BoxFit.fill` + `constrained: true` code, a landscape image is stretched vertically at rest with a right-side gap, while vertical black bars appear on vertical pan due to `boundaryMargin`. Seeing black bars above and below *at rest* on a landscape photo would additionally occur if the source photo itself contains baked-in letterboxing or if an earlier/alternate `BoxFit.contain` configuration was active when the screenshot was captured.
