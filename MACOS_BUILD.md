# Side Effects — native arm64 macOS development build

## Library and Music Inbox increment (2026-12-02)

Development now takes place on `codex/library-inbox`, based on the preserved Side Effects baseline commit `f1b98e58c`. The new default **Side Effects Library** workspace and durable Music Inbox are implemented. Existing custom layouts remain selectable and are not replaced. This supersedes the earlier statement that library/search work was pending.

Fresh local validation: **759 passed, 1 skipped, 0 failed** out of **760** discovered tests. The existing Vorbis encoder test is skipped because that runtime encoder/profile is unavailable. All 17 new Side Effects tests passed, including real FFmpeg extraction and a real yt-dlp preview/download served from a temporary local HTTP server. The test server serves only a generated synthetic video. No personal media was used.

Installed intake tools: yt-dlp 2026.11.23, ffmpeg and ffprobe 9.0.2. Tool availability is reported in Inbox settings; site compatibility is not guaranteed by these local tests.

The complete suite finished in 21.90 seconds. After the final journal-display adjustment, all 17 Side Effects tests passed again in 8.06 seconds. A separate 50,000-track query/facet benchmark completed in 1,341 ms; this measures the asynchronous filter, not full-table rendering or scrolling.

Native validation used an isolated portable profile and generated WAV/MP4 fixtures: folder import completed, both tracks survived quit/reopen, saved search returned, typing a space in search did not start playback, and playing/rating/play-count columns fit the default table. The Inbox restored both jobs as Complete/100%. Quit exited cleanly. Directory discovery now has cancellation and shutdown guards, with regression coverage. Import/Columns popup menus could not be observed through the native automation bridge; file/folder entry points in the Inbox and File menu were exercised.

The clean app passed the dependency audit for **101 Mach-O files**, with no external/unresolved dependencies or unexpected executable-directory entries, followed by deep/strict ad-hoc signature verification. The app bundle is `build-macos-arm64/side-effects-release/Side Effects.app`; disposable test profiles remain under the ignored build directory. Source originals are hash-checked in the import tests. The clean app was opened in the normal profile and switched to Side Effects Library, with no test media added to that profile. This is a local development package, not notarized distribution.

For future builds, prefer the explicit signing helper after installation and audit:

```sh
cmake --build build-macos-arm64 -j 10
QT_QPA_PLATFORM=offscreen ctest --test-dir build-macos-arm64 --output-on-failure --no-tests=error -j 4
cmake --install build-macos-arm64 --prefix "$PWD/build-macos-arm64/side-effects-release"
python3 ci/macos-audit-bundle.py 'build-macos-arm64/side-effects-release/Side Effects.app'
python3 ci/macos-sign-local.py 'build-macos-arm64/side-effects-release/Side Effects.app'
```

Wait for each command to finish before starting the next. The signing helper signs real Mach-O files once, then enclosing frameworks and the app, and verifies deep/strict. It avoids relying on `codesign --deep` signing order for aliased libraries. Ad-hoc signing is only for local development, not notarized distribution.

The fork workflow is `.github/workflows/side-effects.yml`; its reproducible build/test entry point is `ci/side-effects-ci.sh`. Upstream-only release/translation/build jobs are guarded by repository identity.

## Earlier baseline (2026-11-05; historical results)

Native arm64 compilation/linking succeeds. Final CTest run: **742 passed, 1 skipped, 0 failed**, 743 discovered, 198.32 seconds. The skipped test is `FFmpegEncoderTest.EncodesVorbis` (runtime encoder/profile unavailable). Sensitive timing tests are disabled. All 29 repository test fixture SHA-256 hashes remain unchanged. No real music was accessed.

The user confirmed the synthetic track was visible and its three-second tone audible. The packaged smoke copy scanned its disposable WAV in 69 ms, persisted title/artist/album/duration, and initialized physical SDL default output at 44.1 kHz. The sample file's hash is unchanged. This verifies file opening into a playlist; recursive folder-library import has not been manually verified.

Side Effects now has separate Artist and Album columns, a visible Play Count column, and faint theme-aware cell boundaries. The app bundle, native menu, window title and About dialog display Side Effects; fooyin attribution and GPL notices remain. The exact old stock table is upgraded to the new columns while other custom column sequences are retained.

The targeted interface regression run passed all **171 tests** in 7.87 seconds. Native screenshot inspection confirmed the new name, distinct columns and grid in light appearance. Playback increased the displayed and persisted count from 2 to 3; the audio file's SHA-256 remained unchanged. Counts use fooyin's existing playback threshold and database storage; writing play counts to audio tags remains disabled by default.

The earlier shutdown fault is fixed: Qt's default message handler is restored after the event loop exits. Normal menu Quit completed with exit code 0 while Qt plugin debug logging was enabled. Track metadata, playlist order, saved layout and settings survived reopening in the portable test profile.

Current deliverable location: `build-macos-arm64/side-effects-release/Side Effects.app`. Final packaging completed. The independent-identity bundle passed the audit for 101 Mach-O files and deep/strict ad-hoc signature verification. The last automated reopen attempt was blocked by the native Computer Use connection failing to start; the identical UI/table behavior and clean quit had already been verified before the final identity-only change. The app is ad-hoc signed for local development, not notarized.

Side Effects uses application name `Side Effects` and bundle ID `local.sideeffects.player`. Normal-mode data therefore has its own Qt/macOS application-data locations, avoiding launch forwarding or a shared database with a separately running fooyin. Existing fooyin profiles are not deleted or automatically imported. Portable test profiles retain compatible internal database/settings filenames. No real music or personal library was migrated.

The earlier missing-search observation is a remaining layout request; a full Classic Library layout/search/browser redesign is not included in this focused increment. Full dark-mode/Retina testing and recursive folder-library import remain separate manual checks.

## Checkout and changes

Initial checkout: clean `macos-personal`, commit `d03527070`, version 0.14.1. Working branch: `feature/classic-library-macos`. No pushes, commits, resets or overwritten pre-existing changes.

- `src/app/main.cpp`: restore Qt's default message handler after the event loop, avoiding queued GUI logging during static destruction.
- `cmake/modules/FindTaglib.cmake`: expose both TagLib include directories; `<taglib/...>` headers otherwise fail with Homebrew.
- `tests/CMakeLists.txt`: keep macOS test executables and test plugin outside the `.app`, preventing accidental packaging/profile sharing.
- `cmake/FooyinMacIcu.cmake`: preserve ICU ABI-versioned names; Homebrew's unversioned symlinks previously caused the bundle to omit the versioned data library required at runtime.
- `CMakeLists.txt` and `cmake/FooyinMacBundleFixup.cmake.in`: include an available SDL3 runtime when building SDL on macOS; Homebrew sdl2-compat loads it dynamically, so macdeployqt alone misses it.
- `ci/macos-audit-bundle.py`: check dependency resolution for packaged Mach-O files and reject unexpected executable-directory entries. Ignore LC_ID_DYLIB identities when checking dependencies; explicitly check sdl2-compat's dlopen dependency.
- `docs/CLASSIC_LIBRARY_PLAN.md`: phased scope, reuse opportunities, risks and acceptance gates.

GPL-3.0-or-later notices remain intact. Upstream does not accept AI-assisted contributions; these changes stay in this personal checkout.

## Prerequisites and tested host

Host: Apple Silicon arm64, macOS 27.0 (26A428), Apple Clang 21.0.0, Command Line Tools at `/Library/Developer/CommandLineTools`.

| Dependency | Local version/configuration |
| --- | --- |
| CMake / Ninja | 4.3.4 / 1.13.2 |
| C++ | C++23, Apple Clang with explicit SDK libc++ headers |
| Qt | 6.12.0, Core/Gui/Widgets/Sql/Concurrent/Network/Svg/Test/LinguistTools |
| TagLib | 2.3.2 |
| FFmpeg | 9.0.2 |
| ICU | 78.3 for fooyin; some Homebrew dependencies also bundle ICU 79 |
| zlib | SDK 1.2.12 |
| libarchive | 3.8.10 |
| SDL2 | Homebrew sdl2-compat 2.32.74, SDL output plugin |
| GoogleTest | 1.18.0 |
| KDSingleApplication / QCoro | CMake fetches pinned v1.2.0 / v0.12.0 |

Actual project minimums: CMake 3.19 (BUILD.md says 3.18), C++23, Qt 6.4 on macOS, TagLib 1.12, FFmpeg 4.4 according to BUILD.md. Do not infer that every newer dependency combination works from these minimums.

After approval, executed:

```sh
HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 brew install qt taglib googletest
```

This installed the Qt metapackage and its transitive dependencies, including an OpenSSL upgrade from 4.0.3 to 4.1.0. No LLVM was installed: automatic approval review rejected its installation for lack of explicit authorization. Instead, the existing SDK passed a C++23 std::expected/ranges probe with the header flag below. No system compiler files were modified.

Upstream `ci/macos-build.sh` uses Homebrew LLVM, ICU 78 and deployment target 14.0. This machine's Homebrew media libraries require **macOS 27.0**, so this build does not claim support for older macOS. Older OS support requires appropriately built dependencies.

## Reproduce the local development build

Run from the repository root. These commands reproduce the final configuration; initial failed attempts are recorded below. Installing prerequisites or allowing network/GUI access requires user/environment approval.

```sh
cmake -S . -B build-macos-arm64 -G Ninja \
  -DCMAKE_BUILD_TYPE=Debug \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=27.0 \
  -DCMAKE_OSX_SYSROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk \
  '-DCMAKE_CXX_FLAGS=-isystem /Library/Developer/CommandLineTools/SDKs/MacOSX.sdk/usr/include/c++/v1' \
  '-DCMAKE_PREFIX_PATH=/opt/homebrew/opt/qt;/opt/homebrew/opt/icu4c@78' \
  -DICU_ROOT=/opt/homebrew/opt/icu4c@78 \
  -DLibArchive_ROOT=/opt/homebrew/opt/libarchive \
  -DBUILD_TESTING=ON -DBUILD_CCACHE=OFF -DFETCH_PROJECTM=OFF \
  '-DPLUGIN_SELECTION=sdl,tageditor' -DINSTALL_FHS=OFF \
  -DCMAKE_INSTALL_PREFIX="$PWD/build-macos-arm64/side-effects-release"
cmake --build build-macos-arm64 --target fooyin_macos_icon
cmake --build build-macos-arm64 -j 10
QT_QPA_PLATFORM=offscreen ctest --test-dir build-macos-arm64 \
  --output-on-failure --no-tests=error -j 4
```

The explicit C++ header path addresses this CLT installation's default search path missing `<expected>`; `-isysroot` alone did not fix it. Confirm the SDK path with `xcrun --show-sdk-path` on another host. First configuration requires network access to fetch the pinned dependencies; cached sources permit subsequent local builds. Homebrew itself is not locked, so preserve this version inventory.

In this environment `iconutil` failed under sandboxing but succeeded with approved outside-sandbox execution. Run the **CMake icon target** outside the sandbox when approved so Ninja records its completion. The initial test linker also hit a sandbox write restriction in the `.app`; moving tests to `build-macos-arm64/tests/run` avoids bundling them. Never elevate an entire install to `/usr/local`.

## Bundle and audit

Keep the build bundle free of portable profiles and test files before installing; CMake copies the bundle contents. Test a separate copy.

```sh
cmake --install build-macos-arm64 --prefix "$PWD/build-macos-arm64/side-effects-release"
python3 ci/macos-audit-bundle.py 'build-macos-arm64/side-effects-release/Side Effects.app'
codesign --force --deep --sign - 'build-macos-arm64/side-effects-release/Side Effects.app'
codesign --verify --deep --strict 'build-macos-arm64/side-effects-release/Side Effects.app'
file 'build-macos-arm64/side-effects-release/Side Effects.app/Contents/MacOS/Side Effects'
```

The existing deployment script relocates Qt/media dependencies, explicitly includes SDL3 when available for sdl2-compat, and copies ICU with ABI-versioned names. This can take several minutes without output. Run the audit after packaging: it checks actual load-command resolution, the known SDL3 dynamic dependency, and stray executable-directory contents. This is not a proof of every possible dynamically loaded library.

Ad-hoc signing is a separate local development step after relocation and must be repeated after reinstalling. It does not provide Developer ID/notarization. Do not change Gatekeeper or quarantine settings.

## Isolated smoke launch

Create a new disposable bundle copy and place `PORTABLE` beside its executable. Upstream `src/utils/fypaths.cpp` then stores config/data/cache beside the executable. Do not add the marker to the clean deliverable or test executable directory.

```sh
mkdir -p build-macos-arm64/side-effects-manual
cp -R 'build-macos-arm64/side-effects-release/Side Effects.app' build-macos-arm64/side-effects-manual/
touch 'build-macos-arm64/side-effects-manual/Side Effects.app/Contents/MacOS/PORTABLE'
codesign --force --deep --sign - 'build-macos-arm64/side-effects-manual/Side Effects.app'
env -u QT_PLUGIN_PATH -u QT_QPA_PLATFORM -u QT_QPA_PLATFORM_PLUGIN_PATH \
  -u DYLD_LIBRARY_PATH -u DYLD_FRAMEWORK_PATH \
  'build-macos-arm64/side-effects-manual/Side Effects.app/Contents/MacOS/Side Effects' \
  "$PWD/build-macos-arm64/fixtures/import/test.wav"
```

GUI launch requires the environment's permission. Close any other Side Effects test instance first so single-instance forwarding cannot target another test profile. A normal Finder launch of the clean deliverable uses its separate macOS app-data directory. Opening a file into a playlist does not verify recursive library-folder import.

## Fixture safety and actual evidence

Synthetic audio: FFmpeg lavfi `sine=frequency=440:duration=3`, PCM s16le WAV, title `Synthetic Smoke Test`, artist `Local Test`, album `Disposable Fixtures`. Created under `build-macos-arm64/fixtures/baseline/test.wav`, then copied to `fixtures/import/test.wav`. Both SHA-256: `cccc2095b5a7878f37d1cadb2742ad555c65a5ebb2c68a9b001614290a23883b`.

Repository tag tests use temporary fixture copies. The 29 source fixtures were hashed before/after tests; none changed. For future metadata edits compare decoded audio hashes separately, because legitimate tag edits change whole-file hashes.

Actual command history/results:

1. Inspected Git status/branch/log/remotes/submodules, README/BUILD/CONTRIBUTING, CMake/presets/vcpkg, macOS CI, platform paths/bundling and test definitions; created feature branch.
2. Initial configure failed at missing Qt6. Build had no build.ninja; CTest correctly errored with no tests. Prerequisites installed after approval.
3. C++23 probe failed under default include search; explicit SDK headers compiled and ran successfully.
4. Configure then failed on sandbox DNS during FetchContent; approved retry succeeded.
5. Compile exposed TagLib include path issue; fixed and rebuilt. Iconutil needed approved execution. Changed deployment target 14.0 to 27.0 to match dependencies.
6. Native app/plugins linked; completed test linking with approval. First test run: 742 passed/1 skipped in 135.58 s. Rebuilt with tests outside app; final run: same result in 198.32 s.
7. First bundle install was stopped after prolonged silence. Fresh approved deployment succeeded; process sampling showed active library relocation. User confirmed development window appeared. UI inspection tool timed out twice.
8. Packaged launch with Qt/DYLD overrides unset failed on missing versioned ICU data library. Fixed ABI names; rebuild and dependency audit passed.
9. Runtime sampling found startup blocked in an SDL compatibility error dialog: missing dynamically loaded SDL3. Added SDL3 to packaging, rebuilt successfully, and extended the audit. The extended audit correctly rejects the previous bundle. Runtime sample import/display/audio succeeded after including SDL3.
10. User quit exposed a shutdown SIGSEGV in MessageHandler during Qt static plugin unloading. Added teardown fix, rebuilt/repackaged, signed and audited. Reopened the saved profile without file arguments; database and saved settings/layout remain intact. Normal menu quit was verified with exit code 0 in the Side Effects build.

Logs and diagnostics are in the ignored `build-macos-arm64` directory: `build.log`, `build-final.log`, `build-tests-separated.log`, `build-icu-fix.log`, `ctest-final.log`, `package-final.log`, `bundle-launch.log`, `fixture-hashes-before.json`, `bundle-audit-before-fix.json`. The current clean deliverable is `side-effects-release/Side Effects.app`; `package-final` is an older fooyin-named build. Other package/stage/smoke directories are diagnostic artifacts or disposable profiles. The persistence check uses `smoke-restart` with copied saved test state. Additional evidence: `restart-check.log`, `persistence-before-restart.json`, `persistence-after-restart.json`, `bundle-audit-release.json`, and `package-shutdown-fix.log`.

## Remaining Phase 1 manual checks

- [ ] Inspect fonts, Retina scaling, icons and light/dark appearance.
- [ ] Import only disposable fixture folders and confirm displayed metadata/counts.
- [x] Confirm physical SDL output: user heard the synthetic tone; pause/seek/volume controls still need manual coverage.
- [x] Saved track, playlist/order, settings and layout data persist across reopening; folder-library state and visual restoration still need manual coverage.
- [x] Final packaged copy starts with development Qt/DYLD overrides cleared.
- [x] Synthetic source/import hashes unchanged after playback; all 29 repository fixtures unchanged after tests.
- [x] Normal menu Quit exits with code 0 after the teardown fix, including plugin-debug shutdown logging.

The user subsequently authorized the focused Side Effects name/grid/column/play-count increment. The remaining Classic Library redesign, spreadsheet-editing extensions and XML importer are not implemented.

## Side Effects increment evidence

Builds: `build-side-effects-final.log`, `build-side-effects-identity.log`. Tests: `ctest-side-effects.log` (171/171 passed). Packaged UI/runtime: `side-effects-launch.log`; verification snapshot: `side-effects-verification.json` (play count 3, columns `8:132|0:2|1|2|5|7:2|6:2`, normal exit 0). Final identity package log: `package-side-effects-release.log`.

The added macOS name does not rename fooyin's namespaces, plugin API, compatible database format or GPL copyright notices. The About dialog identifies the app as based on fooyin.

Final verification (2026-11-05): `audit-side-effects-release.json` reports 101 Mach-O files, zero unresolved/external development dependencies and no unexpected executable-directory entries. `codesign --verify --deep --strict` succeeded. Bundle/executable/display name is Side Effects and bundle ID is `local.sideeffects.player`. Final native reopen inspection was blocked by `Sky Computer Use native pipe startup failed`; this is an automation limitation, not a captured application crash. Open the clean app in Finder for the remaining final-identity smoke check. The test profile under `side-effects-final-smoke` contains only the synthetic track with saved play count 3.
