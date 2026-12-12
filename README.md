# delivery

Rider app for the Delivery Management system (ERPNext / ledgerctrl backend).

## Running the app

The backend URL and the Google Maps key come from build configuration, never
from the code.

```bash
flutter pub get
flutter run \
  --dart-define=API_BASE_URL=http://127.0.0.1:8010 \
  --dart-define=GOOGLE_MAPS_KEY=<your Maps key>
```

- `API_BASE_URL`: the ERPNext site. Use your machine's LAN IP (not `127.0.0.1`)
  when running on a phone or the Android emulator.
- `GOOGLE_MAPS_KEY`: used for the route line on the job screen (Directions API).
  Without it the map shows the markers but no route.

**Android** also needs the key for the map itself. Add this line to
`android/local.properties` (not committed):

```properties
MAPS_API_KEY=<your Maps key>
```

or pass it as a Gradle property (`-PMAPS_API_KEY=...`, or `MAPS_API_KEY=...` in
`~/.gradle/gradle.properties`). Without it the app builds, but the map stays blank.

**iOS** doesn't set a Maps key yet (see `BACKLOG.md`).

Tests: `flutter test`. Lints: `flutter analyze`.
