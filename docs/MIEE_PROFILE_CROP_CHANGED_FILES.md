# MIEE Profile Picture Crop Editor — Inspected & Planned Files

> **Note:** This was an investigation-only task. No source files, dependencies, storage schemas, or user data were modified.

## Inspected Files
| File | Role in Investigation |
| --- | --- |
| [profile_picture_crop_dialog.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/profile/presentation/widgets/profile_picture_crop_dialog.dart) | Crop dialog UI, `InteractiveViewer`, `_CircularHoleMaskPainter`, `_calculateLayout`, `_setZoom`, `_executeCrop`. |
| [profile_image_service.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/profile/data/profile_image_service.dart) | Image picking (`image_picker`), byte validation, crop dialog invocation, local file/data-URI persistence, Supabase `avatars` upload. |
| [settings_page.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/settings/presentation/settings_page.dart) | Settings avatar tile, `_showAvatarOptions`, `_pickSettingsProfileImage`. |
| [profile_page.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/profile/presentation/profile_page.dart) | Secondary caller of `ProfileImageService.selectAndCropProfilePicture`. |
| [profile_avatar.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/shared/widgets/profile_avatar.dart) | Circular avatar display widget (`BoxShape.circle`, `BoxFit.cover`). |
| [profile_controller.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/profile/presentation/profile_controller.dart) | Local profile state update (`profilePicturePath`). |
| [supabase_user_profile_repository.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/profile/data/supabase_user_profile_repository.dart) | Cloud `profiles.avatar_url` persistence and Hive caching. |
| [hive_profile_repository.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/profile/data/hive_profile_repository.dart) | Local Hive profile persistence. |
| [profile_picture_crop_and_avatar_test.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/test/profile_picture_crop_and_avatar_test.dart) | Existing avatar and crop test coverage. |
| [pubspec.yaml](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/pubspec.yaml) | Confirmed `image_picker: ^1.1.2` and `image: ^4.8.0`. |

## Planned Files for Future Implementation
- **Primary fix:** [profile_picture_crop_dialog.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/profile/presentation/widgets/profile_picture_crop_dialog.dart)
- **Optional cache-busting / removal sync:** [profile_image_service.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/profile/data/profile_image_service.dart), [user_profile.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/profile/domain/user_profile.dart)
- **Regression tests:** [profile_picture_crop_and_avatar_test.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/test/profile_picture_crop_and_avatar_test.dart)
