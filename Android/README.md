# Chess Best Next Move for Android

The Android phone and tablet app uses Jetpack Compose and the same Swift board
detection, orientation, position validation, and move notation as the iOS app.
It runs the shipping piece classifier with ONNX Runtime and links the vendored
Stockfish 19 engine through the existing C bridge. Android uses the shared
coordinate-shape and chess evidence. The Apple Vision text fallback is
platform-specific.

- Pick a screenshot with the system Photo Picker or share an image to the app.
- Use **Take Photo** to open the device camera. Face a monitor straight on and
  include the whole chessboard. Confirm the pieces and side to move in **Check
  Position** before running the analysis. Camera captures use temporary private
  storage and are removed after import or cancellation.
- Link a local Screenshots folder to enable **Analyze Latest Screenshot**.
  **Analyze on Open** checks that folder when the app returns to the foreground.
  Repeated checks of the same file are skipped. A no-board result leaves the
  current screen in place during an automatic check.
- Confirm an uncertain board, change the side to move, edit pieces or castling
  rights, or load a position from FEN. Tap a result board to play the move.
- Choose a think time from 0.5 to 30 seconds, request the strongest move or vary
  the recommendation, and choose words, chess notation, or both.
- Reopen, search, and delete the last 500 saved analyses. A repeated screenshot
  or confirmed position can reuse its result. Original images are not saved,
  and the app requests neither network nor all-photo permissions.

The Android interface is available in English. Analysis runs locally. Three
successful analyses of distinct chess positions are free. Reanalyzing a recent
placement, fixing the side to move or castling rights, and unsuccessful imports
do not spend another analysis. Clearing your history does not reset the allowance.
Android Settings links to the
[Android privacy policy](https://chessbestnextmove.com/android/privacy.html)
and to the source tag for the installed build.

### Pro on Google Play

The U.S. catalog matches the iOS prices. Google Play supplies prices shown in
the app and handles purchases and restores. Purchases are for the Google Play
account that made them. Apple purchases are managed through the App Store.

| Plan | Google Play product | Plan or purchase option ID | U.S. price |
| --- | --- | --- | --- |
| Pro Lifetime | `pro_lifetime` | `buy` | $49.99 once |
| Pro Yearly | `pro` | `yearly` | $24.99 per year |
| Pro Weekly | `pro` | `weekly` | $2.99 per week |

When Play returns the eligible seven-day introductory offer `trial-7d`, the
checkout shows the trial and the standard yearly renewal price. Review and
validate the paid catalog with a Google Play license tester before production.
Steps include using the fourth distinct position to open checkout, completing
and canceling a test purchase, restoring a purchase, and confirming that
Google Play has acknowledged it. Lifetime receipts are verified with the
app’s Google Play public licensing key and can be used offline. Subscription
access is checked through Google Play. The app never consumes Pro Lifetime.

## Build

Use JDK 17, Android SDK Platform 36, Python with `numpy` and `onnx`, Swift.org
6.4.3 with its Android SDK, and Android NDK r30. Set `ANDROID_HOME`,
`ANDROID_NDK_HOME`, and `CHESS_ANDROID_SWIFT` (the Swift.org binary).
`CHESS_ANDROID_SWIFT_SDKS` and `CHESS_ANDROID_PYTHON` can override the default
SDK and Python locations. Follow the Swift SDK instructions to connect the NDK
to the SDK before building. [Swift SDK for Android](https://www.swift.org/documentation/articles/swift-sdk-for-android-getting-started.html)

From the repository root:

```sh
./Android/gradlew -p Android :app:assembleDebug -PchessAbis=arm64-v8a
```

The APK is written to `Android/app/build/outputs/apk/debug/app-debug.apk`.
Omit `-PchessAbis` for an ARM64 and x86-64 debug build. Use Android 8.0 (API 26)
or later. The build exports the ONNX model directly from the checked-in
shipping Core ML graph and validates its weight hash. It copies the existing
NNUE network, brand assets, fonts, and corresponding notices into the
generated assets folder.

## Google Play internal testing

Build an ARM64 release bundle, then sign it with the app's registered upload key.
For the first release, use the upload key selected when setting up Play App
Signing. Store the keystore and password file outside the repository.

```sh
./Android/gradlew -p Android :app:bundleRelease -PchessAbis=arm64-v8a
jarsigner -keystore "$CHESS_UPLOAD_KEYSTORE" -storetype PKCS12 \
  -storepass:file "$CHESS_UPLOAD_PASSWORD_FILE" -signedjar "$SIGNED_BUNDLE" \
  Android/app/build/outputs/bundle/release/app-release.aab "$CHESS_UPLOAD_KEY_ALIAS"
jarsigner -verify "$SIGNED_BUNDLE"
bundletool validate --bundle="$SIGNED_BUNDLE"
```

For the first upload, use Play Console for `com.motomatic.chessbestmove`. Use
the **Internal testing** track and verify the release version and tester opt-in
link after rollout. Keep the bundle checksum and the Git revision with the
release record so testers can receive the corresponding source for that build.
[Google Play internal testing](https://support.google.com/googleplay/android-developer/answer/9845334)

## Google Play production

Use the same signed release bundle workflow. Before submitting, verify the
production listing, country availability, privacy policy, content declarations,
and authentic screenshots from the version being released. Run
`python3 Android/tools/render_play_artwork.py ANALYSIS_CAPTURE OUTPUT_DIRECTORY`
with Pillow and `rsvg-convert` to render the listing icon and feature graphic.
Use a native 9:16 Android analysis capture. Run
`python3 Android/tools/export_source.py REVISION NEW_DIRECTORY` to export the
build inputs from the exact release revision. Publish the snapshot with the immutable tag
`android-v<VERSION_NAME>-build.<VERSION_CODE>` so the in-app source link works.

## Verify

Run the on-device recognition, search, and special-move tests on a connected
Android emulator or phone:

```sh
./Android/gradlew -p Android :app:connectedDebugAndroidTest -PchessAbis=arm64-v8a
```

On macOS, install `onnxruntime` and Pillow to compare the export with the Core ML
classifier on 512 representative cells:

```sh
python3 Android/tools/check_classifier.py Android/app/build/generated/chess/classifier/PieceClassifier.onnx
```

Stockfish and the linked application are distributed under GNU GPL version 3.
The vendored engine notices and the SIL Open Font License for each shipped font
are included in the Android assets.
