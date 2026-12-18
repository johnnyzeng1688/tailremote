# TailRemote Viewer for iPhone and iPad

A small native iOS app for viewing and controlling a TailRemote host from an iPhone or iPad,
with a real iOS keyboard. It works with the normal, unmodified TailRemote host (macOS, Windows
or Linux).

- Connect by address (`https://<host>.<tailnet>.ts.net:7443` or a Direct Network LAN address
  like `192.168.1.20:7444`), or scan the QR code the host shows.
- Recent hosts are saved, and their access tokens are remembered. Swipe a row to delete it, long-press it to rename it.
- The remote screen, touch, trackpad mode, mouse dock, pinch zoom and file transfer all come
  from the host's own viewer page.
- **Keyboard:** the keyboard button raises the iOS keyboard. Typed text, Backspace and Return
  are sent to the host. A key bar above the keyboard has Esc, Tab, arrows, Delete, Home/End,
  Page Up/Down and F1–F12, plus ⌃ ⌥ ⌘ ⇧ toggles and ⌘C / ⌘V. On Windows and Linux hosts the
  bar shows Ctrl / Alt / Win (Super) / Shift instead.
  - Tap a modifier once: it applies to the next key (highlighted).
  - Tap it again: it stays held down (outlined) until you tap it a third time. Use this for
    things like ⌘-Tab-Tab.
  - With a modifier active, letters, digits and punctuation are sent as real key presses, so
    ⌘ then `c` is Cmd+C.
- **Hardware keyboard** (Magic Keyboard, Bluetooth): when the keyboard button is on, every key
  goes to the host as a raw key press, including shortcuts, arrows, function keys and held
  modifiers. When it is off, the viewer page handles the hardware keyboard itself, as in Safari.
- **Several displays:** the display button in the bottom bar lists the host's screens and
  switches between them.

- **Language:** Simplified Chinese by default, whatever the phone's language is. Tap the globe at
  the top right of the host list to switch to English. The host's viewer page follows the app.

Requirements: iOS 17 or later. No Xcode needed: GitHub Actions builds the app.

## Install without Xcode (Windows or Mac)

Every push to the `ios-viewer` branch builds an unsigned `.ipa` in GitHub Actions
(`.github/workflows/ios-viewer.yml`). You sign it with your own Apple ID when you sideload it.

1. **Download the app:**
   [TailRemoteViewer.ipa](https://github.com/johnnyzeng1688/tailremote/releases/download/ios-viewer-latest/TailRemoteViewer.ipa)
   (from the rolling `ios-viewer-latest` prerelease). Each workflow run also keeps a copy as an
   artifact.
2. **Install Sideloadly** from <https://sideloadly.io>. On Windows, also install iTunes and
   iCloud from Apple's website (not the Microsoft Store versions), because Sideloadly needs
   their drivers.
3. Connect the iPhone by USB, unlock it and tap **Trust** if asked.
4. In Sideloadly, drag in `TailRemoteViewer.ipa`, pick your iPhone, enter your Apple ID and
   click **Start**. Sign in with the Apple ID password (and the 2FA code if asked). A free
   Apple ID works. If Sideloadly complains that the bundle id is taken, set a custom one in its
   Advanced Options, for example `com.yourname.tailremote.viewer`.
5. **Turn on Developer Mode** on the iPhone: *Settings › Privacy & Security › Developer Mode*,
   then restart when asked. The switch only appears after an app has been sideloaded once.
6. **Trust the developer profile:** *Settings › General › VPN & Device Management*, tap your
   Apple ID under Developer App, then tap **Trust**.
7. Open TailRemote from the Home Screen.

With a free Apple ID the app stops launching after **7 days**. Run Sideloadly again with the same
`.ipa` to re-sign it. To keep your saved hosts and tokens, use the same Apple ID and bundle id and
install over the existing app; don't delete it first. Updates work the same way. Sideloadly can also refresh it automatically
over Wi-Fi while its helper runs. A paid Apple Developer account extends this to a year. AltStore
or SideStore work the same way if you prefer them.

## Alternative: build with Xcode (Mac)

Requires Xcode 15 or later.

1. Open `ios/TailRemoteViewer.xcodeproj` in Xcode.
2. Select the **TailRemoteViewer** project, then the **TailRemoteViewer** target, then
   **Signing & Capabilities**.
3. Keep **Automatically manage signing** checked and pick your **Team** (*Xcode › Settings ›
   Accounts* to add your Apple ID; a free Personal Team works).
4. Change **Bundle Identifier** from `com.example.tailremote.viewer` to one only you use.
5. Connect the iPhone, enable Developer Mode on it (see above), choose it as the run destination
   and press **Run** (⌘R).
6. Trust the developer profile in *Settings › General › VPN & Device Management* the first time.

The same 7-day limit applies to free Personal Team builds; press Run again to renew.

## Connecting

- **Tailscale:** with Tailscale running on the iPhone, enter the host's Tailscale address,
  for example `mymac.tail1234.ts.net:7443`. `https://` is added for `.ts.net` names.
- **Direct Network (LAN / VPN):** turn on Direct Network on the host and either scan its QR
  code (QR button next to the address field) or type the link it shows
  (`http://192.168.1.20:7444/t/<token>`). The app remembers the token, so this is needed only once.
- The first connection asks for **Local Network** access. Allow it, otherwise LAN addresses
  can't be reached. You can change it later in *Settings › TailRemote*.

### When the app asks for a token again

The host's login cookie has no expiry date, so iOS drops it whenever the app is closed. The app
keeps the access token in the iOS Keychain and signs in again by itself. You only need to scan
the QR code or enter the token again if:

- you updated from version 1.0, which did not store tokens (once per host);
- the token was changed on the host. The app says so and offers to scan the new QR code; it tries
  a refused token once and then deletes it;
- the host's address or port changed, for example a new IP address from the router. Tokens belong
  to one exact address and are never sent to another;
- you removed the host from the recent list, which deletes its token (the list keeps the 12 most
  recent), or deleted and reinstalled the app;
- a Linux host runs in direct-only mode without a fixed token, because it makes a new one at
  every start.

In the viewer, the bottom bar has: disconnect (×), displays, a connection dot (green when input
is connected), reload, hide bar (˅), and the keyboard button. While the keyboard is up, the bar
is hidden to save space; the ⌄ key on the key bar closes the keyboard.

## How it works

The app is a thin native shell around the host's own web viewer, so it speaks exactly the same
protocol and needs no host changes:

- A `WKWebView` loads the host's viewer page (`web/` in this repo, served by the host). The page
  handles auth, `/api/offer` WebRTC signaling, video, touch and mouse input as it does in
  Safari.
- `TailRemoteViewer/Resources/bridge.js` is injected at document start. It notes the page's
  reliable WebRTC data channel (`pc.createDataChannel('input')` in `web/session.js`) and
  exposes `window.__trNative`, with helpers to send keys, send text, read `/api/status` and
  switch displays.
- Access tokens are stored only in the Keychain, on this device only (not synced, not moved to
  another device by a backup), and only after the host accepts them, including a token typed into
  the page's own form. When the host answers 401, `bridge.js` asks the app for the token, posts it
  to the host's `/api/auth` and repeats the request. Direct Network is plain HTTP, so use it only
  on networks you trust.
- The page's language comes from `navigator.languages`, which the bridge sets to the app's
  language. The app supplies its bundled copy of `web/i18n/zh-Hans.json` as the page's cached
  translations, so Chinese also works without internet access.
- The keyboard is a hidden native `UITextField`. Its input goes over that data channel in the
  host's own wire format (the same bytes `web/input-sender.js` and `web/input-touch.js` send):
  - keys: a binary frame `[0x05 down | 0x06 up, modifiers, repeat, length, UTF-8 DOM code]`,
    for example `KeyC`, `Enter`, `ArrowLeft`, `MetaLeft`. Modifier bits are 1 Shift, 2 Ctrl,
    4 Alt/Option, 8 Cmd/Win, 16 Caps Lock.
  - text: JSON `{"type":"text","text":"…"}`, which the host types as Unicode. This works for any
    language, emoji, and IME input (Chinese, Japanese, Korean) once it is committed.
- Displays come from `/api/status`. Switching pushes `/display/<id>`, the same route the page
  uses, so the running session switches screens without reconnecting.

The field keeps the keyboard up while you tap and drag on the remote screen, and autocorrect,
smart quotes and predictive text are turned off for it.

### Known limits

- Some error texts come from the host in English and are shown as they are.
- The camera and Local Network prompts are in Chinese and English together, because iOS picks
  their language from the phone's settings, not from the app.
- The ⌃⌥⌘⇧ toggles apply to keys only, not to taps on the screen, so Cmd-click and
  Shift-click from the toggles are not supported in this version.
- Like Safari, the app has no camera or microphone access for WebRTC, so it relies on the
  host's ICE candidates. That's what the web viewer already does over Tailscale and LAN.

## Project layout

```
ios/
  TailRemoteViewer.xcodeproj      Xcode project (with a shared scheme)
  project.yml                     Optional XcodeGen spec for the same project
  TailRemoteViewer/
    TailRemoteViewerApp.swift     App entry
    Info.plist                    ATS (local http), camera and local-network prompts
    Assets.xcassets               App icon, accent color
    Localization/                 Chinese and English text, language choice
    Hosts/                        Host list, recent hosts, token storage, QR scanner
    Viewer/                       Web view + bridge, bottom bar, key bar
    Input/                        Keyboard capture, key maps, wire-format sender
    Resources/bridge.js           Script injected into the host's viewer page
  TailRemoteViewerTests/          Simulator tests: tokens, Keychain, reconnecting to a mock host
  ScriptTests/                    bridge.js and translation tests (`node --test ios/ScriptTests/*.test.mjs`)
```

If you add files and use XcodeGen, run `xcodegen generate` in `ios/` to regenerate the project.
Otherwise add them in Xcode as usual.
