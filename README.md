# R50 Rapid

Native iPhone app for pulling photos and videos from a **Canon EOS R50** onto an **iPhone X** (iOS 16.0–16.7.16) in real time. It is built for free sideloading from a Windows PC with SideStore or Sideloadly. There are no paywalls and no paid Apple Developer entitlements.

Canon Camera Connect now requires a newer iOS than the iPhone X can run. R50 Rapid talks to the camera directly over PTP/IP (Wi-Fi, TCP port 15740) and, optionally, over USB with a Lightning camera adapter.

## What you get

- Real-time **Auto-Pull**: new shots are detected with Canon `GetEvent` (`ObjectAddedEx`, `ObjectAddedEx64`, `RequestObjectTransfer`, and standard PTP `ObjectAdded`) and downloaded once
- Fast gallery with JPEG / CR3 / MP4 badges, star ratings, multi-select, a swipeable lightbox, and CR3 embedded JPEG previews
- Chunked, resumable downloads that stream to disk (4K clips over 4 GB use `GetPartialObject64` and are never held entirely in RAM)
- PTP/IP sockets stay on Wi-Fi even when Cellular Data is on, so `192.168.1.2` is not routed through the cell modem
- Original JPEG, CR3, and MP4/MOV files saved into a Photos album (default **Canon R50**) with no recompression
- Demo R50 mode so you can try the UI before the camera is in hand
- USB import tab for large clips over a Lightning-to-USB-C cable
- OLED dark layout sized for the iPhone X, plus a Diagnostics log with one-tap Copy

## 1. Download the IPA

1. Open the GitHub repository **Actions** tab.
2. Open the latest **Build IPA** workflow run.
3. Download the **R50Rapid-unsigned** artifact and unzip it. You want `R50Rapid-unsigned.ipa`.
4. Tagged `v*` releases also attach the same IPA on the Releases page.

The IPA is unsigned on purpose. SideStore or Sideloadly signs it with your free Apple ID when you install it.

## 2. Sideload onto the iPhone X from Windows

The iPhone X must stay on iOS 16.7.16 or earlier. Use a data-capable Lightning cable.

### SideStore (recommended)

SideStore can refresh the 7-day free Apple ID signature on the phone itself.

1. On Windows, install [SideStore](https://sidestore.io/) and follow its Windows pairing steps (iTunes / Apple Devices + iCloud components as SideStore documents).
2. Trust the computer on the iPhone if prompted.
3. In SideStore on the iPhone, sign in with a free Apple ID.
4. Install `R50Rapid-unsigned.ipa` from the SideStore file picker, or share the IPA to SideStore.
5. On the iPhone open **Settings → General → VPN & Device Management** and trust the developer certificate for your Apple ID.
6. Leave SideStore installed so it can refresh R50 Rapid before the 7-day signature expires.

### Sideloadly

1. Install [Sideloadly](https://sideloadly.io/) on Windows, plus Apple’s iTunes / iCloud packages if Sideloadly asks for them.
2. Connect the iPhone X, unlock it, and tap **Trust**.
3. Drag `R50Rapid-unsigned.ipa` into Sideloadly.
4. Enter your free Apple ID and click **Start**.
5. Trust the developer certificate under **Settings → General → VPN & Device Management**.
6. Free Apple ID installs expire after 7 days. Re-run Sideloadly to refresh, or use SideStore for on-device refresh.

R50 Rapid only uses standard Info.plist permission strings:

- Local Network (`NSLocalNetworkUsageDescription`)
- Bonjour services `_ptp._tcp` and `_http._tcp`
- Photo Library read/add

It does **not** require Hotspot Configuration, Push Notifications, iCloud, or App Groups, so a free Apple ID can sign it.

When iOS asks for Local Network and Photos access, allow both.

## 3. Connect the Canon EOS R50 over Wi-Fi

R50 Rapid uses the camera’s **EOS Utility / PTP/IP** mode, not Camera Connect.

1. On the R50, press **MENU**, open the yellow **Communication** tab, and choose **Connect to EOS Utility**.
2. Choose **Add a device to connect to**.
3. Note the SSID and password on the camera screen. For a direct link, stay in **Camera access point mode**.
4. On the iPhone X, open **Settings → Wi-Fi** and join the R50 network. Leave Cellular Data on. R50 Rapid pins the PTP/IP socket to Wi-Fi so iOS 16 does not send `192.168.1.2` over the cell modem. Airplane Mode is not required.
5. Open **R50 Rapid**. Leave Demo R50 off. Tap **Connect** (SSDP discovery, last-known IP, or the default `192.168.1.2`).
6. The first time, confirm the pairing prompt on the camera. The client name is `R50 Rapid iPhone X`. The app stores a 16-byte GUID so later reconnects skip pairing.
7. Turn on **Real-Time Auto-Pull**. New JPEG, CR3, and MP4 files download into the Photos album.

Home Wi-Fi also works: put the R50 on the same network, then discover it or type its IP in Settings.

Keep the screen awake during a shoot (Settings → Keep screen awake). The app also sends Canon `KeepDeviceOn` heartbeats so the body does not sleep mid-transfer.

### Optional USB import

1. Connect the R50 to the iPhone X with an Apple Lightning to USB 3 Camera Adapter (powered) or a compatible Lightning-to-USB-C cable such as the Anker 514.
2. Turn the camera on and open the **USB** tab.
3. Select files and import them into the same Photos album. This path is useful for large 4K clips.

## Demo mode

On the Live tab, enable **Demo R50** and tap **Connect**. The in-process mock camera serves JPEG, CR3, and MP4 items, fires simulated new-shot events, and shows chunked transfer speed with pause/resume.

## Build from source (Mac)

Requirements: Xcode 15+, XcodeGen, iOS 16 SDK.

```bash
python3 scripts/generate-icon.py
brew install xcodegen
cd Packages/R50Core && swift test
cd ../..
./scripts/build-ipa.sh
```

`scripts/generate-icon.py` writes the 1024×1024 `AppIcon.png` with the Python standard library. The GitHub Actions workflow `.github/workflows/build-ipa.yml` runs that script before XcodeGen, then builds an unsigned Release `.app` with warnings as errors and packages `Payload/R50Rapid.app` as `R50Rapid-unsigned.ipa`.

## Project layout

- `Packages/R50Core` — PTP/IP packets, handshake, Canon event parser, CR3 preview extractor, resumable transfer engine, demo camera. Unit-tested with `swift test` on Linux or macOS.
- `App/R50Rapid` — SwiftUI app (Live, Gallery, USB, Settings) targeting iOS 16.0.
- `project.yml` — XcodeGen spec.

## iPhone X notes

The iPhone X has 3 GB of RAM. Thumbnails are downsampled with ImageIO, caches are cleared on a memory warning, downloads stream to `.part` files, and CR3 previews are extracted from partial reads so RAW files show a sharp JPEG without pulling the whole CR3 first. Settings includes a Diagnostics log of discovery, the handshake, transfer speeds, and camera error codes.
