# Miee (`v3.0.0`)

A minimalist, cross-platform music player built with Flutter, combining local audio playback, online discovery, synchronized lyrics, and real-time **Listen Together** rooms.

---

## Features

- **Local & Online Audio Playback**
  - Local device library indexing via `on_audio_query` alongside online streaming (`youtube_explode_dart`).
  - Background playback, lock-screen media controls, and audio-session handling powered by `just_audio`, `audio_service`, and `just_audio_media_kit` (Windows/desktop).
- **Recording-Aware Search & Version Identification**
  - Distinguishes recording variants (`Original`, `Official Audio`, `Official Video`, `Acoustic`, `Unplugged`, `Live`, `Cover`, `Remix`, `Instrumental`, `Slowed`, `Sped Up`) with conservative metadata-based language certainty.
  - Recording-specific deduplication and playback source resolution.
- **Synchronized Lyrics & Instrumental Indicators**
  - Supports plain lyrics, standard LRC line timestamps, Enhanced LRC word-level timestamps, and YouTube caption offsets/durations via LRCLIB and local LRC files.
  - Conservative metadata-first instrumental and interlude indicators (`Intro`, `Instrumental`, `Interlude`, `Outro`).
- **Listen Together Rooms**
  - Host or join private synchronized listening rooms (`1–5` participants) with host playback authority, automatic drift correction, and in-room chat backed by Supabase.
- **Appearance & Themes**
  - **Nordic Cobalt** (Light) and **Midnight Obsidian** (Dark) themes with System / Light / Dark switching.
- **Library, Mixes & Utilities**
  - Liked Songs, custom & collaborative playlists, Daily Mixes, playback history, sleep timer, and Music Drop.

---

## Tech Stack

| Layer | Libraries |
|---|---|
| **Framework** | Flutter (Dart SDK `>=3.0.0 <4.0.0`) |
| **State & Routing** | `flutter_riverpod`, `go_router` |
| **Audio Engine** | `just_audio`, `audio_service`, `audio_session`, `just_audio_media_kit`, `on_audio_query` |
| **Backend & Auth** | `supabase_flutter` |
| **Local Storage** | `hive`, `hive_flutter`, `shared_preferences` |
| **Networking & Media** | `dio`, `youtube_explode_dart`, `connectivity_plus` |
| **UI & Typography** | `google_fonts`, custom `Satoshi` font, `MieeSemanticColors` |

---

## Architecture

Miee follows a **Feature-First Layered Architecture** powered by **Riverpod** (`flutter_riverpod`) and **GoRouter** (`go_router`):

```mermaid
flowchart LR
    UI["Presentation (Pages & Widgets)"] --> Prov["Providers (Riverpod State)"]
    Prov --> Dom["Domain (Models, Classifiers, Deduplicator)"]
    Prov --> Data["Data (Repositories & API/Local Sources)"]
    Data --> Core["Core Services (AudioHandler, YouTubeAudioService, Hive, Dio)"]
    Core --> Ext["External / Platform (just_audio, Supabase, YouTube, LRCLIB)"]
```

### Layer Breakdown

- **`lib/app/` — Application Shell**
  - `app.dart`: Root app configuration and theme/router wiring.
  - `router/`: Declarative routing via `go_router`.
  - `theme/`: Design tokens (`AppColors`, `MieeSemanticColors` for Nordic Cobalt Light & Midnight Obsidian Dark, spacing, typography, and radii).
- **`lib/features/<feature>/` — Feature-First Modules**
  Each feature (e.g. `search`, `youtube`, `lyrics`, `rooms`, `player`, `playlists`, `library`, `artwork`, `metadata`) is self-contained across four layers:
  - `data/`: Repositories, API clients, and local/Hive caches.
  - `domain/`: Immutable domain models, version/language classifiers, and deduplication logic.
  - `providers/`: Riverpod providers, state notifiers, and controllers.
  - `presentation/`: Screens, overlays, and feature-specific widgets.
- **`lib/core/` — Cross-Cutting Infrastructure**
  - `audio/`: `PlayerController`, `AudioHandler` (`audio_service` + `just_audio`), and `YouTubeAudioService`.
  - `network/`, `storage/`, `sync/`, `utils/`, `widgets/`: Shared networking, Hive persistence, room sync, and utilities.
- **`lib/shared/` — Shared Contracts & UI**
  - Common models (`Track`, `MusicItem`) and shared UI widgets used across features.
- **`supabase/migrations/` — Backend Schema**
  - Postgres tables, storage buckets, and policies for profiles, avatars, and **Listen Together** rooms.

### Core Data Pipelines

1. **Search & Playback:** `SearchRepository` / `YouTubeRepository` → `SearchDeduplicator` → `YouTubeVideo.toTrack()` → `PlaybackSourceResolver` → `PlayerController` / `AudioHandler` → `YouTubeAudioService` (`just_audio`).
2. **Synchronized Lyrics:** `LyricsRepository` (LRCLIB, YouTube captions, local LRC, Hive cache) → `LyricsData` (`LyricLine`, `LyricsWord`, `InstrumentalSegment`) → `LyricsOverlay` driven by `PlayerController` position.
3. **Listen Together:** `RoomController` ↔ Supabase Realtime & Postgres → `AudioHandler` host-authoritative sync and drift correction.

---

## Project Structure

```text
lib/
├── app/            # App entry, router (go_router), and theme tokens
├── core/           # Audio handler, YouTube audio service, networking, storage
├── features/       # Feature-first modules (home, search, player, lyrics, rooms,
│                   # playlists, library, youtube, metadata, artwork, auth, settings, etc.)
└── shared/         # Shared models (Track, MusicItem) and reusable widgets
supabase/
└── migrations/     # Database migrations (profiles, rooms, avatars, etc.)
test/               # Unit and widget tests
```

---

## Getting Started

1. **Verify Flutter toolchain:**
   ```bash
   flutter --version
   ```
2. **Install dependencies:**
   ```bash
   flutter pub get
   ```
3. **Run the app:**
   ```bash
   flutter run
   ```
4. **Run tests & static analysis:**
   ```bash
   flutter analyze
   flutter test
   ```
5. **Build Android Release APK:**
   ```bash
   flutter build apk --release
   ```

---

## License

Licensed under the MIT License — see [LICENSE](LICENSE) for details.
