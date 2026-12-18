# Backlog

Known gaps to pick up later.

- No single-job endpoint; 409 handling uses the job in the error body and then refreshes the list (ask ERP for `rider_api.get_job` if needed).
- iOS location: no usage text and no background mode, so no location is sent on iOS. Add NSLocationWhenInUseUsageDescription, the `location` background mode and `allowBackgroundLocationUpdates`.
- Delivery-code countdowns (expiry, resend) compare server times (Nairobi, UTC+3) with the phone's clock; a phone with the wrong time shows wrong countdowns. The server still enforces the real limits. Fix if the contract adds a server `now`.
- Android can kill the app while the camera is open, which loses the Complete delivery flow in progress; recover it with `ImagePicker.retrieveLostData` (later feature).
- Photo/signature uploads have no idempotency key: retrying after a timeout can leave a duplicate upload on the server (it counts towards the 10-per-arrival limit; unused uploads are deleted after 7 days).
- **Rotate the Google Maps key.** The old key was hard-coded (routing_service.dart and AndroidManifest.xml) and is still in git history: create a new restricted key (Android app + Directions API), revoke the old one, and set the new one via `--dart-define=GOOGLE_MAPS_KEY` and `MAPS_API_KEY` (see README).
- iOS has no Google Maps key (AppDelegate never calls `GMSServices.provideAPIKey`), so the job map can't work on iOS. Add it from an uncommitted xcconfig/build setting.
- Restrict the Firebase API keys in `lib/firebase_options.dart` and `android/app/google-services.json` in the Firebase/Google Cloud console (app and API restrictions). They're public identifiers, so they stay in the code.
- Location sharing stops if the rider swipes the app away or Android kills it (geolocator's foreground service lives with the app). Surviving that needs a headless background-location package (e.g. flutter_background_geolocation, licensed for Android release) and possibly "Allow all the time" with the Google Play background-location declaration; both skipped for now.
- Queue location points while offline once the contract adds `recorded_at`, `client_point_id`, a batch form and the delivery window (C1–C4); until then a point that can't be sent is dropped.
- Queued job actions are discarded at logout and at the next login (privacy rule). If a session expires while actions are still queued, they're lost when the rider logs back in; consider keeping the current rider's rows across a re-login of the same user.
