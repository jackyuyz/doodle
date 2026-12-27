# Doodle

Native iPad and Mac notebook experiment. [M1](docs/M1.md) covers local editing. [M2](docs/M2.md) covers live sync and offline merging for P0-3 and P0-4 of the [specification](SPEC.md).

Doodle uses English on both platforms. Notes can contain text in any language.

Open `Doodle.xcodeproj` in Xcode 27.3 and select **DoodlePad** (iPadOS 27+) or **DoodleMac** (macOS 27+). Run with ⌘R. For a physical iPad choose a signing team on DoodlePad. The checked-in project is generated from `project.yml` with XcodeGen 2.46.0. Regeneration is only needed for project configuration changes. Local signing choices may need to be reapplied after regeneration.

- Type in the top block. On iPad, write below it with a Pencil or finger, pan with two fingers and pinch to zoom. Use the lasso, whole-stroke eraser and ink undo/redo. The zoom percentage resets to 100%.
- The page menu includes a synthetic parabola, stroke IDs and native ink file transfer. Export a drawing on one device and import it on the other to append the ink. The ink file omits text and history. Mac displays ink and supports typed edits.
- Wait for **Saved locally** before terminating. Each app keeps its own local page. Pairing opens a separate shared page. Neither path requires an OpenAI key.

## Sync a page over Wi-Fi

Use a trusted private network, Node.js 22.18+ and OpenSSL with `-addext` support on the Mac. Start the development relay from the repository root.

```sh
npm --prefix services/sync-server ci
npm --prefix services/sync-server run lan
```

1. Keep the Mac awake and the relay running. It binds to the private IPv4 address of the default interface. For a VPN, set `DOODLE_HOST` to the Mac's Wi-Fi IPv4 address.
2. Use Finder’s **Go to Folder** to open `~/Library/Application Support/DoodleSync`. Transfer **Doodle.doodlepair** privately to the iPad. Anyone with this file can read and edit the shared notebook. Keep the whole directory private.
3. On each device, choose **Sync → Import Invitation…** and select that file. Alternatively paste its contents into **Pairing code** and choose **Connect**. Allow local network access. Both devices should show **Shared Page** and **Synced**.
4. Write on the iPad and type on the Mac. **Saved locally** confirms local storage. **Synced** means the relay acknowledged the changes. Other devices catch up when connected. **Page Sync → Open Local Page** returns to your previous note.
5. A lost connection retries automatically. For a deliberate pause choose **Work Offline**, then **Resume Sync**. A pause survives relaunch. Restart the relay with the same command and directory. If the IP address changes, import the updated invitation on both devices.

Use only synthetic notes for this Phase 0 experiment. See [M2](docs/M2.md) for limits, conflict cases and the physical-device checks.

## Tests

Run the two Xcode schemes with ⌘U and the package tests separately. The UI test is calibrated for the 11-inch iPad Pro simulator in portrait with a full-size window.

```sh
swift test --package-path packages/DoodleKit
xcodebuild -project Doodle.xcodeproj -scheme DoodleMac -destination 'platform=macOS' test
xcodebuild -project Doodle.xcodeproj -scheme DoodlePad -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)' -parallel-testing-enabled NO test
```

With relay dependencies installed, run the server checks and the full Swift package suite with an isolated loopback relay. The script stops and restarts its own relay during the test. The regular Swift package command skips the live test.

```sh
npm --prefix services/sync-server run check
npm --prefix services/sync-server test
sh services/sync-server/integration.sh
```
