# Side Effects for iPhone

A native iPhone player for the library organized in Side Effects on the Mac. It plays music stored on the phone, with no account and no internet connection. The code is new and is not a port of the desktop app.

## Put it on your iPhone

1. Install **Xcode** from the Mac App Store and open it once. When it asks which platforms you want, choose iOS.
2. In Xcode, choose Settings > Accounts and add your Apple account.
3. Open `ios/SideEffects.xcodeproj`. Select the **SideEffects** project, then the **SideEffects** target, then **Signing & Capabilities**, and choose your name as the Team. If Xcode says the bundle identifier is taken, change it to something of your own and keep that name from then on.
4. Connect the iPhone with a cable, unlock it and tap Trust.
5. On the iPhone, open Settings > Privacy & Security > Developer Mode and turn it on. The iPhone restarts. The setting appears only after the iPhone has been connected to Xcode.
6. Choose your iPhone at the top of the Xcode window and press Run.
7. The first time, the iPhone may ask you to trust the app: Settings > General > VPN & Device Management.

With a free Apple account the app stops opening after 7 days. Your music stays, as long as you don't delete the app. This Mac can renew it for you:

```
python3 ios/tools/renew_app.py setup --team YOUR_TEAM_ID
```

That installs the app and then checks every 2 hours whether it needs renewing. It renews when 4 days or less are left. The Mac has to be on and awake, with the iPhone within reach on the same Wi-Fi. `status` shows the expiry date and `stop` turns it off. Keep this folder where it is, because renewals build from it. A paid Apple Developer membership makes each install last up to a year.

## Bring your music over

1. Quit Side Effects on the Mac and run:

   ```
   python3 ios/tools/export_library.py
   ```

   It makes a `Side Effects Library` folder on the Desktop. It only reads your library and never changes your music. Add `--convert` to turn formats an iPhone can't play into AAC, which needs `ffmpeg`.
2. Get the folder to the iPhone in one of two ways:
   - **Cable:** in Finder, select the iPhone, then Files, and drag the folder onto Side Effects. In the app, open Inbox and choose *Import Music Copied with Finder*.
   - **iCloud Drive:** move the folder there. In the app, open Inbox and choose *Import Mac Library*.

Run it again whenever the Mac library changes. New songs are added and corrected details are updated. Favorites and plays from the phone are kept.

## Try these by hand

These can't be tested in a simulator: play with the phone locked, take a phone call, unplug headphones, use Bluetooth and its buttons, turn on airplane mode, and close and reopen the app.

## Code

- `SideEffects/Model`: library, import, queue and playback
- `SideEffects/Views`: screens
- `SideEffectsTests`: queue, import, library and playback tests with generated tones
- `SideEffectsUITests`: a walk through every screen, with screenshots
- `tools`: the Mac exporter, automatic renewal and their tests

The `iPhone app` GitHub workflow builds and tests all of it. Music, exported libraries and databases are ignored by git and must never be committed.
