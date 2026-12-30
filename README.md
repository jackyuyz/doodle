# Doodle

Phase 1 is underway. [M9](docs/M9.md) adds verified relay address changes and backup tools. [M8](docs/M8.md) adds iPad writing tools and movable text boxes on both devices. [M7](docs/M7.md) adds offline downloads and PDF workbooks. [M6](docs/M6.md) adds notebook management and separate pages. [M5](docs/M5.md) covers incremental ink edits, tiled rendering, spatial selection, undo, checkpoint recovery and device measurements. See the [benchmark guide](tools/phase1/README.md) to reproduce the results.

Native iPad and Mac notebook experiment. See the [Phase 0 acceptance summary](docs/Phase0.md). [M1](docs/M1.md) covers local editing. [M2](docs/M2.md) covers live sync and offline merging for P0-3 and P0-4 of the [specification](SPEC.md). [M3](docs/M3.md) adds OpenAI key setup and selected-ink explanations for P0-5 and P0-6. [M4](docs/M4.md) adds anchored explanations and editable formulas for P0-7.

Doodle uses English on both platforms. Notes can contain text in any language.

Open `Doodle.xcodeproj` in Xcode 27.3 and select **DoodlePad** (iPadOS 27+) or **DoodleMac** (macOS 27+). Run with ⌘R. For a physical iPad choose a signing team on DoodlePad. The checked-in project is generated from `project.yml` with XcodeGen 2.46.0. Regeneration is only needed for project configuration changes. Local signing choices may need to be reapplied after regeneration.

- Type in the top block. On iPad, write below it with a Pencil or finger, pan with two fingers and pinch to zoom. Use the lasso, whole-stroke eraser and ink undo/redo. The zoom percentage resets to 100%.
- The page menu includes a synthetic parabola, stroke IDs and native ink file transfer. Export a drawing on one device and import it on the other to append the ink. The ink file omits text, AI notes and history. Mac displays ink and supports typed edits.
- Open the library from the notebook title at the top left. Choose **New Notebook** or **New Page**. Use the row menu to rename, reorder or move an item to **Trash**. Use **Restore** there to bring it back. The footer arrows turn pages.
- Wait for **Saved locally** before terminating. Each device keeps its own local library. Pairing opens a separate shared library. Neither path requires an OpenAI key.

## Writing and placing text

- On iPad, choose **Pen** or **Highlighter**. Tap the color dot or tap the active tool again. Choose a swatch or use the color picker, select a width and tap **Done**. Each brush remembers its own settings on this iPad.
- On either device, choose **Text** (Aa). Tap or click the writing area to place a text box, or select an existing one. Drag the four-way arrow to move it and the horizontal arrows to change its width. Use the checkmark to finish or the trash icon to delete. Select **Page Options → Restore Text Box** to recover deleted text on that page.
- On Mac, press **⇧⌘T** for Text, **⌥⌘L** for Lasso and **Esc** to finish a text box. The original text area above the canvas remains editable. Update both clients before using text boxes in a shared notebook, including for export.

## PDF workbooks and offline copies

Choose the library at the top left, then **Import PDF**. Each source page becomes a page in a new notebook. The original remains unchanged. Importing into **Shared Library** sends the full file to the paired relay. Use **Local Library** for a device-only copy. Update both clients before testing shared PDFs.

In the shared library, select a notebook and choose **Download for Offline** on each device where you need it. Wait for **Available offline** and **Synced** before disconnecting. Use **Refresh Offline Copy** after edits to other pages on another device. **Stop Auto-Download** keeps downloaded content. See [M7](docs/M7.md) for the file limits, test fixture and current limitations.

Pinch on iPad or use **+** and **−** on either device to zoom. Tap the percentage to return to 100%. Select the page counter or **Page Options → Browse Pages…** to open the thumbnail grid. Pick a page or enter its position in the notebook and choose **Go**.

Use **Page Options → Export PDF…** to save the current page or the entire notebook. The copy includes handwriting, typed text and numbered references to saved AI notes. Full explanations and formulas follow their source page. Download all pages before exporting an entire shared notebook. The original remains editable in Doodle.

**Local database compatibility.** Before opening a legacy journal, Doodle creates a verified copy under `Application Support/Doodle/Backups/Before-P1-5/` inside the app container. Once history is compressed, earlier development builds cannot open the upgraded database. Keep the backup and preserve any newer edits before a downgrade. The sync protocol is unchanged. See [device migration and rollback](docs/M5.md#device-migration-checks).

## Sync a library over Wi-Fi

Use a trusted private network, Node.js 22.18+ and OpenSSL with `-addext` support on the Mac. Start the development relay from the repository root.

```sh
npm --prefix services/sync-server ci
npm --prefix services/sync-server run lan
```

1. Keep the Mac awake and the relay running. It binds to the private IPv4 address of the default interface. For a VPN, set `DOODLE_HOST` to the Mac's Wi-Fi IPv4 address.
2. Use Finder’s **Go to Folder** to open `~/Library/Application Support/DoodleSync`. Transfer **Doodle.doodlepair** privately to the iPad. Anyone with this file can read and edit the entire shared library. Keep the whole directory private.
3. On each device, choose **Sync → Import Invitation…** and select that file. Alternatively paste its contents into **Pairing code** and choose **Connect**. Allow local network access. Verify **Synced** and open the title to check for **Shared Library**.
4. Open the same page on both devices. Write on the iPad and type on the Mac. **Saved locally** confirms local storage. **Synced** means the relay acknowledged the changes. Other pages fetch remote content on open or offline download. **Page Sync → Open Local Library** returns to your private notes.
5. A lost connection retries automatically. For a deliberate pause choose **Work Offline**, then **Resume Sync**. A pause survives relaunch. After an IP change, restart the relay with the original directory on the new trusted interface. On each device choose **Page Sync → Change Address**, enter the new host and port and choose **Verify & Save**. Doodle verifies the catalog and page with the saved invitation. Upgrade the relay before importing an invitation or changing its address.

For a stable Mac name on a trusted LAN, use `npm --prefix services/sync-server run lan:stable` instead of `run lan`. This writes the Mac’s `.local` name into the invitation. Existing devices can enter that name once in **Change Address**. The relay still needs to be restarted after an interface change. See [M9](docs/M9.md) for private DNS, backup and recovery.

Use synthetic notes for this development experiment. Upgrade the relay and both apps together for [multi-page sync](docs/M6.md). The original page retains its journal and sync history. See [M2](docs/M2.md) for the original pairing checks.

## Interactive Mac builds

Use a separate build directory for the app that holds your local test key. Quit the interactive app before rebuilding it. With `DEVELOPMENT_TEAM` set to your local Apple Development team ID, run the following from the repository root.

```sh
sh tools/build-mac.sh
open .build/MacRun/Build/Products/Debug/DoodleMac.app
```

Keep Xcode tests in their default DerivedData directory or a separate test directory. Replacing the bundle underneath a running process can cause Keychain error `-67034`. Quit with ⌘Q, reopen the signed app from the path above and try **Test Connection** again. A previously saved item may require a macOS access prompt. Check the requesting app and item before authorizing access. Leave the existing key in place during diagnosis.

## Ask about handwriting or a PDF

1. In **Page Options (…) → Settings → OpenAI**, optionally name your key and enter it in the masked field. **Remember API key on this device** defaults to on. Choose **Save Key**, or turn remembering off and choose **Use for Session**. **Test Connection** sends a fixed prompt without notebook content. Each request may incur API charges.
2. For handwriting, choose **Lasso** and draw around the strokes. For a printed problem, choose **Select PDF** (dashed rectangle) and drag across the question in either direction. Choose **Ask AI** to review the outgoing image, question and tutor instructions. If the box intersects handwriting, **Include handwriting** is on by default. Turn it off to preview the original PDF alone. Anything already printed or scanned into the PDF remains visible. Typed notes and AI pins stay out of the crop. Close and redraw to change the selection.
3. Choose **Send to OpenAI** to request an explanation. Markdown and formulas render locally. Expand the question row to compare the original selection. **Edit Question** returns to the prompt. **Done** closes the answer without changing the page.
4. **Add Key** creates another entry and activates it. Switch accounts under **Active key**. Check the key name in **Ask AI** before sending. **Replace Key** updates the selected entry. **Remove Key** removes it locally. Revoke it separately in OpenAI if needed.

Configure iPad and Mac independently. An existing saved key appears as **Default**. Turning off remembering for a saved key removes its Keychain copy after confirmation. Keep a separate copy if needed. A session key lasts until Doodle quits or the OS ends its process. If it was active, choose another key before sending again. Both devices can edit and sync without a key.

This is a private development experiment. It sends requests directly from the device to OpenAI. Use a restricted test key and synthetic notes. Review [credential risks and release limits](docs/M3.md) before testing. Never share a key through chat, source files or the notebook.

## Add an explanation or formula

1. In the answer, choose **Attach Explanation** for the full response or **Insert Formula** for a single typeset expression. Use the arrows to choose among multiple formulas. The formula action appears only when supported math was found.
2. Check the preview and highlighted position. **Back** returns to the answer. **Add to Note** saves the item to the open page. On a shared page, the accepted content syncs to the other device.
3. Open a card or sparkle pin to read the full note. A PDF pin stays with the printed region when you move handwriting or reorder pages. On either device, edit the **LaTeX** of a formula without surrounding delimiters, check the rendering and choose **Save Changes**. No API key is required to read or edit saved notes. **Page Options → AI Notes** lists the items.
4. Use **Undo** to reverse your last ink or AI note change. **Remove from Note** targets a specific card. Both keep the original handwriting. If a peer has changed that same item, reopen it to review the newer content.

## Tests

Run the two Xcode schemes with ⌘U and the package tests separately. The UI test is calibrated for the 11-inch iPad Pro simulator in portrait with a full-size window.

```sh
swift test --package-path packages/DoodleKit
xcodebuild -project Doodle.xcodeproj -scheme DoodleMac -destination 'platform=macOS' test
xcodebuild -project Doodle.xcodeproj -scheme DoodlePad -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)' -parallel-testing-enabled NO test
```

With relay dependencies installed, use `sh tools/test-annotations.sh` for the Mac host suite including live two-client AI note and library sync checks on a separate loopback service. Use `sh tools/test-pad-relay.sh` to include the iPad simulator pairing and address change check. Both scripts use temporary relay identities.

Run the server checks and the full Swift package suite with an isolated loopback relay. The script stops its own relay, restores a snapshot into a fresh directory and reconnects both clients. The regular Swift package command skips the live test.

```sh
npm --prefix services/sync-server run check
npm --prefix services/sync-server test
sh services/sync-server/integration.sh
```
