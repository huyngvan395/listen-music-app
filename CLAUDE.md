# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

SoundWave (package `listen_music_app`) is a Flutter music streaming app for Android, iOS, Windows and Web. It has no backend of its own: the catalog and audio come from SoundCloud and Audius, and lyrics from LRCLIB, NetEase and Lyrics.ovh. The only server code is two Vercel functions in `api/` that proxy requests for the web build. UI strings are in Vietnamese, as are many of the code comments.

## Commands

CI and Vercel pin Flutter 3.38.5.

```bash
flutter pub get
flutter analyze
flutter test                                              # all Dart tests
flutter test test/lyrics_service_test.dart                # one file
flutter test test/lyrics_service_test.dart --plain-name "a cached miss can be evicted"   # one test

# The proxy tests are plain Node and are not run by `flutter test`
node --test test/sc_proxy_test.cjs test/lyrics_proxy_test.cjs

# Tests against the real SoundCloud/Audius APIs, skipped by default
flutter test test/music_providers_live_test.dart --dart-define=RUN_MUSIC_LIVE_TESTS=true

flutter run                                               # mobile/desktop
flutter build apk --release --android-skip-build-dependency-validation
flutter build web --release --no-wasm-dry-run
```

The web build calls `/api/sc` and `/api/lyrics` on its own origin, and `flutter run -d chrome` does not serve them. For local web work, pass `--dart-define=WEB_API_BASE_URL=<origin that serves api/>`.

## Deployment

- Every push to `main` or `master` runs `.github/workflows/build-apk.yml`, which builds the APK and overwrites the public GitHub release tagged `latest`. The workflow runs no tests or analysis.
- Vercel builds the web app with `scripts/vercel_build.sh`. `vercel.json` rewrites every path outside `/api/` to `index.html`, because the app uses path URLs.
- Android release builds are signed with the debug key.

## Architecture

### Startup wiring

`lib/main.dart` creates `SharedPreferences` and `AppAudioHandler` before `runApp`, then injects them by overriding `sharedPreferencesProvider` and `audioHandlerProvider`, which throw if not overridden. The audio handler does not know about Riverpod or the repository. `main()` connects them through three callbacks: `resolveAudio`, `preloadAudio` and `onTrackStarted`.

Most state providers are in `core/audio/player_providers.dart`, mainly `StreamProvider`s over the handler's streams. The Dio and repository providers are at the bottom of `core/data/music_repository.dart`.

### From search result to playing audio

1. `MusicRepository` is the facade for the UI. It ranks and deduplicates results, builds the catalog, and stores favorites, playlists, history and saved tracks in `SharedPreferences`. `RemoteMusicService` sends queries to `SoundCloudService` and `AudiusService`. "Charts" are mostly preset SoundCloud searches, not a chart API.
2. A `Track` holds a *stream identity*, not a playable URL. SoundCloud tracks carry transcoding endpoints that must be resolved to signed URLs at play time. `Track.hasStreamIdentity` tells you whether a track is directly playable.
3. Tracks without a stream identity (source `Danh mục`, from `CuratedCatalog` or old saved data) are matched to a SoundCloud track by title, artist and duration in `FullAudioResolver`.
4. `FullAudioResolver.resolve` returns a lazy `Stream<ResolvedAudio>` of candidates: progressive before HLS for SoundCloud, successive hosts for Audius.
5. `AppAudioHandler` pulls candidates one at a time, trying at most 3 per play. It rejects streams much shorter than expected, since those are previews. If playback fails midway, it continues with the next candidate from the same position.

SoundCloud has no official API key here. The client ID is scraped from the site's JS assets, cached, and rediscovered on a 401 or 403. This logic exists twice, in `soundcloud_service.dart` for native and `api/sc.js` for web, so change both together.

### AppAudioHandler concurrency

Each play, stop or cancelled load increments `_playRequest`. After every `await`, code must check that its request is still current before changing state. Native player calls that load, stop or switch sources go through `_runNative`, which serializes them and skips stale requests. `TrackLoadState` is the app's own load state, separate from just_audio's `ProcessingState`.

A loaded track keeps the original queue item's `id` even when the audio came from a matched track, so favorites and history stay valid.

### Playback clock

The progress bar, synced lyrics and mix chapters all read `smoothPositionProvider`. Do not use `_player.positionStream` in the UI: it caused jumping progress and lyrics drift. The handler interpolates between real positions with an anchor and a ticker of about 80 ms.

On web, just_audio's position is not accurate enough, so the clock reads `HTMLAudioElement.currentTime` directly:

- `AppAudioHandler._load` adds the URL fragment `#soundwave-main` or `#soundwave-main-hls`.
- `web/soundwave_hls.js` patches the audio element's `src` setter, uses the fragment to pick out the main player (the ambient mixer has its own `AudioPlayer`s), and attaches hls.js where the browser lacks native HLS.
- It exposes `window.__soundwaveReadClock()`, which returns a `|`-separated string parsed by `WebAudioClockSnapshot`. `web_audio_clock.dart` selects the web or stub implementation by conditional import.

The fragments and the string format must match on the Dart and JS sides.

### Lyrics

`LyricsService` tries LRCLIB, then NetEase and Lyrics.ovh, stopping early once it has a synced match whose length is close to the playing track. Uploaded titles are messy, so `TrackMetadataCleaner` first extracts a title and artist, plus an alternate reading with the two swapped.

`scoreCandidate` is deliberately strict, because showing the wrong song's lyrics is considered worse than showing none. It uses symmetric title similarity rather than substring matching, and checks Vietnamese diacritic conflicts, artist and duration. A separate guard rejects lyrics in the wrong language. `lyrics_service_test.dart` has regression cases for real mismatches; add one when changing the matching rules.

LRC timestamps are only valid for the recording they were written for, and uploads often have a different intro or tempo. When the lengths differ by more than 0.6 s, `LyricsAligner` looks on SoundCloud for a recording as long as the lyrics and compares its waveform with the playing track's (`WaveformAligner`, tempo and offset), then the timestamps are remapped. Points to keep in mind:

- References include official preview-only tracks: they cannot be played, but their waveform covers the whole song. That is why `searchRecordings` does not apply the filters of `searchTracks`.
- Covers, remixes and other altered versions are excluded as references unless the lyrics carry the same tags, because one of matching length by chance gives a confident but wrong offset.
- The score thresholds were measured on real tracks: different songs reach at most about 0.23 at equal tempo and 0.31 in the tempo search. The best position must also clearly beat the runner-up, since loop-based songs fit in several places.
- LRCLIB durations can be wrong: the same timestamps are uploaded with different lengths, some shorter than the last line. `_correctDurations` takes the length most entries agree on.
- `LyricsTiming.unverified` means no evidence of sync was found. The UI then shows static text instead of following the music.

For mashups and long mixes, the lyrics view shows a tracklist instead. `currentTrackMixProvider` builds it from timestamps in the description, then from SoundCloud comments, then by estimating from the title.

### Web versus native

Native code calls providers directly. With `kIsWeb`, SoundCloud, NetEase and Lyrics.ovh go through the `api/` proxies because of CORS, while LRCLIB and Audius are still called directly. The proxies accept only fixed upstream hosts and validated parameters, so they cannot be used as open proxies. Keep that when adding actions.

### Text matching

Use `VietnameseNormalizer` (`normalize`, `matchScore`) for any comparison of titles, artists or queries. Search must work without diacritics and tolerate small typos.
