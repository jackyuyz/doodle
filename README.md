# Doodle

Native iPad and Mac notebook experiment. [M1 validation notes](docs/M1.md) track P0-1 and P0-2 of the [specification](SPEC.md).

Doodle uses English on both platforms. Notes can contain text in any language.

Open `Doodle.xcodeproj` in Xcode 27.3 and select **DoodlePad** (iPadOS 27+) or **DoodleMac** (macOS 27+). Run with ⌘R. For a physical iPad choose a signing team on DoodlePad. The checked-in project is generated from `project.yml` with XcodeGen 2.46.0. Regeneration is only needed for project configuration changes. Local signing choices may need to be reapplied after regeneration.

- Type in the top block. On iPad, write below it with a Pencil or finger, pan with two fingers and pinch to zoom. Use the lasso, whole-stroke eraser and ink undo/redo. The zoom percentage resets to 100%.
- The page menu includes a synthetic parabola, stroke IDs and native ink file transfer. Export a drawing on one device and import it on the other to append the ink. Text and history stay local. Mac displays ink and supports typed edits.
- Wait for **Saved locally** before terminating. Each app has a separate local page. M1 has no server, account, API key or AI dependency.

Run the two Xcode schemes with ⌘U and the package tests separately. The UI test is calibrated for the 11-inch iPad Pro simulator in portrait with a full-size window.

```sh
swift test --package-path packages/DoodleKit
xcodebuild -project Doodle.xcodeproj -scheme DoodleMac -destination 'platform=macOS' test
xcodebuild -project Doodle.xcodeproj -scheme DoodlePad -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)' -parallel-testing-enabled NO test
```
