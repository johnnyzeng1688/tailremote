# TailRemote Viewer for iPhone and iPad

A small native iOS app for viewing and controlling a TailRemote host from an iPhone or iPad,
with a real iOS keyboard. It works with the normal, unmodified TailRemote host (macOS, Windows
or Linux).

- Connect by address (`https://<host>.<tailnet>.ts.net:7443` or a Direct Network LAN address
  like `192.168.1.20:7444`), or scan the QR code the host shows.
- Recent hosts are saved. Swipe a row to delete it, long-press it to rename it.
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

Requirements: iOS 17 or later, Xcode 15 or later.

## Build, sign and install

1. Open `ios/TailRemoteViewer.xcodeproj` in Xcode.
2. In the project navigator select **TailRemoteViewer** (the blue project icon), then the
   **TailRemoteViewer** target, then **Signing & Capabilities**.
3. Keep **Automatically manage signing** checked and pick your **Team**. A free Personal Team
   from your Apple ID works. If you have not added your Apple ID yet, use
   *Xcode › Settings › Accounts › +*.
4. Change **Bundle Identifier** from `com.example.tailremote.viewer` to something only you use,
   for example `com.yourname.tailremote.viewer`. Apple IDs can't share bundle ids, so Xcode
   shows a signing error until you change it.
5. Plug in your iPhone (or pair it over Wi-Fi), unlock it and tap **Trust** if asked. On the
   iPhone, turn on *Settings › Privacy & Security › Developer Mode* and restart when prompted
   (the switch shows up after the phone has been connected to Xcode once).
6. Choose your iPhone as the run destination in the Xcode toolbar and press **Run** (⌘R).
7. The first time, iOS will refuse to open an app from an unknown developer. Go to
   *Settings › General › VPN & Device Management*, tap your Apple ID under Developer App and
   tap **Trust**. Then open TailRemote from the Home Screen.

Apps signed with a free Personal Team stop launching after 7 days. Press Run in Xcode again to
renew it. A paid Apple Developer membership extends this to a year.

## Connecting

- **Tailscale:** with Tailscale running on the iPhone, enter the host's Tailscale address,
  for example `mymac.tail1234.ts.net:7443`. `https://` is added for `.ts.net` names.
- **Direct Network (LAN / VPN):** turn on Direct Network on the host and either scan its QR
  code (QR button next to the address field) or type the link it shows
  (`http://192.168.1.20:7444/t/<token>`). The token is swapped for a login cookie on the first
  visit; only `http://192.168.1.20:7444` is saved in the recent list. If the cookie is lost the
  page asks for the access token again.
- The first connection asks for **Local Network** access. Allow it, otherwise LAN addresses
  can't be reached. You can change it later in *Settings › TailRemote*.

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
    Hosts/                        Host list, recent hosts, QR scanner
    Viewer/                       Web view + bridge, bottom bar, key bar
    Input/                        Keyboard capture, key maps, wire-format sender
    Resources/bridge.js           Script injected into the host's viewer page
```

If you add files and use XcodeGen, run `xcodegen generate` in `ios/` to regenerate the project.
Otherwise add them in Xcode as usual.
