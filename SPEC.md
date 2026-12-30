# Doodle — AI-Native Notebook
## Product and Technical Specification

**Version:** 0.2 (MVP scope and Phase 0 validation plan)\
**Date:** December 27, 2026  
**Project name:** Doodle  
**Recommended GitHub repository:** `doodle`  
**Primary platforms:** iPadOS and macOS  
**Status:** [Phase 0](docs/Phase0.md) complete. Phase 1 is underway with [M5 ink performance and local recovery](docs/M5.md), [M6 notebook management and multi-page sync](docs/M6.md), [M7 offline copies and PDF workbooks](docs/M7.md), [M8 writing tools and text boxes](docs/M8.md) and [M9 relay continuity and recovery](docs/M9.md).

> An AI-native, local-first notebook where people and AI agents can read, write, and think together.

This document is self-contained. It is intended to provide a human developer or Coding Agent with the product context, functional requirements, architectural direction, and development priorities needed to begin the project without access to the original brainstorming conversation.

---

## 1. Vision

Doodle is a native digital notebook that combines natural Apple Pencil handwriting, efficient desktop text editing, real-time cross-device collaboration, and AI agents that can understand and manipulate the actual contents of a notebook.

Doodle should not merely be another handwriting app with a chatbot or an OCR feature. Its central differentiator is an **agent-native document architecture**: both users and authorized agents can read, reference, annotate, and modify individual semantic and visual objects on a notebook page.

A student should be able to write a formula on an iPad, see the ink appear on a Mac, type a related explanation on the Mac, circle the formula on the iPad, and ask an AI to explain it. The AI can then insert a clearly identified annotation, a correctly rendered formula, or an explanatory graph into the same notebook. Each device sees the accepted changes without having to reload the entire document.

### Primary users

- University and school students who combine handwritten mathematics, diagrams, PDFs and typed lecture notes.
- Researchers and engineers who take technical notes and sketch ideas.
- Professionals who combine meeting recordings, handwritten observations, typed notes and action items.
- People who work across iPad and Mac and want a dependable local-first workspace.

### Product principles

1. **Ink first:** handwriting must be responsive and natural even if AI or the network is unavailable.
2. **AI-native, not AI-added:** design the document model and editing operations around human and agent collaboration from the beginning.
3. **Local-first:** create, read and edit locally; synchronize incrementally and recover from disconnections.
4. **Non-destructive assistance:** preserve user ink and source documents, distinguish AI-generated content, and make changes reversible.
5. **Native Apple experience:** adapt each platform to its input methods rather than making both use the same generic UI.
6. **Portable and extensible:** provide a documented, versioned schema, readable exports and a future Agent API/MCP integration.
7. **Privacy by design:** minimize uploaded context, require appropriate permissions, and make cloud AI and recording behavior transparent.
8. **Observable quality:** measure real-device rendering, recognition accuracy, synchronization and conflict handling before claiming production performance.

---

## 2. Product Requirements

### 2.0 MVP release scope

The first release serves one person studying a technical subject across an iPad and a Mac. The core workflow is **write, sync, ask, and insert**. Write a derivation on iPad, add typed context on Mac, select a step, ask OpenAI for an explanation and keep an editable answer beside the original work.

English is the primary interface language for both clients, including menus, accessibility labels, status messages and errors. Preserve user-authored text and handwriting in their original languages.

This section defines the Phase 1 release boundary. Section 10 defines the smaller Phase 0 experiment. The remaining product sections describe the longer-term design where they extend beyond this table.

| Area | Required for Phase 1 MVP | Deferred beyond MVP |
|---|---|---|
| Notebook | Create, rename, reopen and delete notebooks and pages with recovery, navigate and reorder pages, export a readable PDF | Folders, advanced templates, full-text search, Markdown and lossless interchange |
| Canvas | Fixed pages, zoom/pan, iPad pen and highlighter, whole-stroke eraser, lasso, move, editable plain text blocks on both devices, undo/redo | Partial stroke erasure, rich text, flowing Document Mode, full drawing tools on Mac |
| PDF | Import a multi-page PDF as immutable backgrounds, annotate separately, select a region for AI, export annotated pages without changing the source | Scanning, exam reset, editing original PDF content |
| Continuity | Local use without sign-in, offline reopen/edit of local content, visible save/sync status, opt-in authenticated sync between one user's devices, automatic reconnect | Multi-user sharing, live cursors, in-progress stroke streaming, companion mode |
| AI | OpenAI with multiple local user-supplied keys, one active key per device and optional session-only use, explicit selection and question, preview, dismiss or insert an anchored explanation or editable LaTeX formula, attribution and selective undo | Other providers, managed credits, proactive AI, automatic edits, charts, cross-notebook retrieval, full semantic ink pipeline |
| Later workflows | No additional release requirements | Recording, transcription, study aids, external agents, MCP and Web client |

**Release check.** A user can complete the core workflow on blank paper and an imported PDF, edit an inserted formula from the other device, undo an AI insertion without losing unrelated work, and reopen the notebook offline. A second device without an API key can display and edit accepted content. Without any key, all non-AI features remain available.

### 2.1 Notebook and library

- Create, rename, organize, search, duplicate and delete notebooks and pages.
- Support notebook metadata, folders and page ordering.
- Allow a combination of handwriting, typed text, mathematical expressions, shapes, images, PDF pages, audio references, highlights and annotations.
- A note can be reopened and edited without Internet access; provide clear local-save and sync status.
- Offer page templates (blank, lined, grid, dotted) and standard editing tools.
- Support import/export of PDF, images, and Markdown where appropriate; provide a lossless Doodle document export in a future stable schema.
- Include page navigation, zoom/pan, undo/redo and basic object selection.

### 2.2 iPadOS experience

- Apple Pencil first: responsive pen, pencil/highlighter tools, colors, widths, eraser, lasso, zoom and pan.
- Preserve visual quality, pressure/size and other available ink attributes.
- Allow typed text boxes and rich text alongside handwriting.
- Import PDFs and annotate independent layers; scan paper documents.
- Offer an explicit lasso-based **Ask AI** action and eventually an optional natural pen-circle gesture.
- Keep recognition, network synchronization and AI processing off the latency-critical drawing path.

### 2.3 macOS experience

- Native keyboard/mouse/trackpad input, selection, shortcuts, multi-window support and efficient text editing.
- Render the same iPad handwriting and annotations at matching page coordinates.
- Allow editing text blocks, shapes, comments and other objects without rasterizing or destroying existing handwriting.
- Support importing PDFs and images, notebook search and AI interactions.
- Support desktop drawing/selection when useful through a suitable native renderer or input view.
- Do not assume UIKit's entire PencilKit canvas interaction is available as an AppKit view. Validate native platform API availability; share model/rendering logic where feasible and use platform-specific editor views.

### 2.4 Canvas Mode and Document Mode

Doodle should eventually support both:

| Mode | Interaction | Typical use |
|---|---|---|
| Canvas Mode | Spatial placement on a page, handwriting, text boxes, shapes, arrows and sticky notes | Lectures, mathematical derivations, diagrams, brainstorming |
| Document Mode | Flow-based text and blocks, keyboard navigation, reflow and embedded handwritten objects | Meeting summaries, technical writing, organized study notes |

Both modes must use a shared underlying object model. They are different editing/layout experiences, not separate document formats that silently overwrite one another.

For MVP, prioritize a fixed-page canvas with editable text blocks. A full flow-based Document Mode is a later feature. A page-level layout mode and explicit anchors prevent text reflow from moving unrelated handwriting. Anchored comments and AI annotations follow their target object rather than memorizing device screen pixels.

### 2.5 Dual-device workflow

- iPad is the handwriting and sketching surface; Mac is the typing, searching and review surface.
- Both devices can edit the same notebook concurrently.
- Optionally designate a device as a companion view showing the current page, original PDF, typed content or AI explanation.
- Future: follow-page mode, cross-device handoff and synchronized audio playback.
- A user should not need to export from one app and manually import into the other.

---

## 3. AI-Native Document Architecture (Core Differentiator)

### 3.1 Format decision

**Use a structured, versioned hybrid document model. Do not use PDF, PNG, Markdown alone, or a monolithic PencilKit blob as the sole canonical representation of a collaborative document.**

| Format | Strength | Role in Doodle |
|---|---|---|
| Markdown | Readable by humans and language models; portable | Generated semantic view, text export/import, retrieval context |
| JSON | Structured objects, IDs, coordinates and relationships | Logical schema, API payloads, debugging and interchange |
| SVG | Vector shapes, curves and diagrams | Rendering/interchange for suitable structured graphics |
| PDF | Universal printed/page representation | Import/export and read-only background assets |
| InkML | Standard for stylus/ink exchange | Reference for representing and exchanging ink |
| PencilKit drawing data | Native Apple drawing fidelity | Ink payloads/snapshots and Apple-specific rendering |
| CRDT state and changes | Incremental collaboration and offline merging | Runtime collaborative state and persistence format |

JSON is the logical model, not a requirement to send every coordinate as uncompressed JSON or serialize the entire notebook on every keystroke. Choose compact binary ink encodings and CRDT persistence where appropriate.

### 3.2 Three-layer model

**Visual layer (source content):**
- Raw stroke geometry and available ink attributes, timestamps, color and width.
- Page size and page-local coordinates, typed text, original PDF/image/audio assets.
- Structural vector shapes and rendered objects.
- Preserve original source material; never replace it with OCR text automatically.

**Structural layer (editable object graph):**
- Stable object IDs, notebook/page IDs, type, bounds, transforms, order, layer, relationships and provenance.
- Individual strokes or logical ink objects, text blocks, formulas, diagrams, annotations, highlights, audio anchors and assets.
- References between a semantic block and the source strokes or object ranges that support it.

**Semantic layer (derived understanding):**
- Recognized handwriting text, language, LaTeX, types and classes of content.
- Spatial grouping, reading order, diagram nodes/edges and topic labels where inferable.
- Recognition confidence when the recognizer supplies it; otherwise unknown, not fabricated.
- Recognition engine/version, source revision or hash, sources and timestamps.
- Search index and optional embeddings.

The authoritative document contains authored objects and user-approved edits. Semantic analysis is derived and may be rebuilt. A detected formula is initially a semantic view of raw ink, not a duplicate visibly rendered object. Create a new rendered formula only when requested or accepted. User-corrected semantic labels are authored data and must not be silently overwritten by re-recognition.

**State ownership and identity**

- The versioned document model defines the editing rules. Its durable collaborative state and referenced immutable assets together are authoritative. Persist local commits before acknowledging a save. Preserve the original ink payload and a stable mapping to its strokes across reloads and devices.
- The CRDT represents the editable state. SQLite can persist changes, asset manifests, the outbox and rebuildable indexes. Native drawing views and JSON/Markdown projections must never evolve into competing editable copies.
- A stroke is the smallest independently addressable ink unit in the MVP. A group references strokes for selection and movement. A semantic region may reference any subset of strokes across groups. Regrouping or re-recognition must preserve stroke identity and existing references.
- Use page-local logical units, top-left origin, positive x right and y down. Store page size and object transforms. Apply zoom, pan, display scale and PDF rotation/crop transforms at the view boundary. A PDF-only selection can anchor to a source asset, page and page-local region without any stroke IDs.
- Distinguish content changes from placement changes. Moving a target moves its annotation. Changing referenced content marks the explanation stale. Deleting the target leaves a recoverable detached annotation, and restoring the same target restores the link after revalidation. Never silently attach it to nearby ink.

### 3.3 Example document objects

Illustrative schema sketch (not yet a frozen wire format):

```json
{
  "schemaVersion": 1,
  "notebookId": "notebook_probability",
  "page": {
    "id": "page_003",
    "size": {"width": 768, "height": 1024},
    "layoutMode": "canvas"
  },
  "objects": [
    {
      "id": "ink_101",
      "type": "ink",
      "pageId": "page_003",
      "bounds": {"x": 120, "y": 320, "width": 240, "height": 85},
      "strokeIds": ["stroke_101", "stroke_102", "stroke_103"],
      "inkPayloadRef": "ink_asset_101",
      "author": {"kind": "human", "id": "user_1"},
      "revision": "rev_1"
    },
    {
      "id": "semantic_formula_001",
      "type": "semantic_region",
      "pageId": "page_003",
      "sourceObjectIds": ["ink_101"],
      "sourceRevision": "rev_1",
      "semantic": {
        "kind": "math",
        "latex": "P(A\\mid B)=\\frac{P(A\\cap B)}{P(B)}",
        "topic": "Conditional Probability",
        "confidence": null
      },
      "recognitionVersion": "example-engine-version"
    },
    {
      "id": "annotation_001",
      "type": "annotation",
      "pageId": "page_003",
      "anchor": {"objectId": "ink_101", "side": "right"},
      "style": "sticky_note",
      "content": "This formula requires P(B) > 0.",
      "author": {"kind": "ai", "id": "agent_1"},
      "status": "proposed"
    }
  ]
}
```

The production document should additionally define:
- IDs and versioning/migration rules.
- Object lifetime, deletion/tombstones where necessary, split/merge of strokes, ordering and grouping.
- Page coordinates independent of zoom, device pixel density and viewport.
- Anchors to object IDs, stable text positions/ranges, stroke IDs or page-local fallback bounds.
- Rich text representation supporting concurrent edits.
- Asset checksum, MIME type, size, encryption/access metadata as applicable.
- Provenance, revisions, transactions, ownership and permissions.
- Clear distinction between durable authored state, derived semantic caches and ephemeral UI state.

### 3.4 Semantic Ink Engine

For Phase 0 and the MVP, a selected visual crop and the user's question are sufficient to request an explanation. Keep source IDs, revisions and geometry locally for validation. Include selected typed text or existing recognition results when available. The complete pipeline below is a Phase 2 enhancement.

Implement a module that converts raw ink and other note content into meaningful semantic objects and maintains references back to the source.

Pipeline:

1. Capture native ink as strokes/objects.
2. Commit durable edits and group related strokes (spatially and temporally).
3. On pause or selection, schedule recognition off the rendering path.
4. Recognize text, equations, diagrams or other content from ink, rendered crops, and neighboring context.
5. Normalize outputs to structured text, LaTeX and graph/shape information.
6. Store semantic results keyed by source revision/hash; discard or refresh stale results.
7. Update local full-text indexing, and optionally embedding/retrieval indexes.
8. Expose simplified object views and rendered regions to the Agent API.

Prefer on-device recognition for ordinary handwriting when high quality and available. The June 2026 PencilKit updates include APIs for handwriting recognition, stable stroke identity, selection, and stroke editing, including `PKStrokeRecognizer`. Verify the exact SDK, platform, OS and hardware requirements using Xcode and Apple documentation before compiling against them. Provide fallbacks (application-owned stable IDs, custom lasso, Vision or cloud recognition as appropriate) on older supported versions. Do not promise reliable conversion of every handwritten formula, technical diagram or language without benchmarks.

For advanced math and diagram semantics, investigate MyScript iink SDK/JIIX and multimodal models. Use them selectively when on-device transcription is insufficient; evaluate integration complexity, privacy, license cost and recognition quality before committing to a vendor.

### 3.5 AI context representation

For the MVP, default to the explicit selection only. Render selected objects in isolation or mask outside the selected region. Let the user inspect the actual outgoing image and text before sending. Expanding the selection requires a user action. The broader retrieval capabilities below are for later phases.

Give an agent a compact context package rather than raw full-document drawings:

- Notebook/page identifier and user-selected object IDs.
- Markdown projection of the relevant text, mathematical expressions and ordered semantic blocks.
- Structured JSON object records with stable IDs, bounds, relationships and provenance.
- A cropped visual image of selected ink or page region for visual verification.
- Relevant nearby context and retrieved passages from other permitted pages.
- Source revisions and current editor selection; optional transcript intervals.

Use page/region retrieval and progressively load context. Do not send unrelated private pages or entire recordings by default. Embedding search is a derived retrieval mechanism, not authoritative document state.

### 3.6 Relevant standards and implementation references

- [Apple PencilKit](https://developer.apple.com/documentation/pencilkit/) and [PencilKit updates](https://developer.apple.com/documentation/updates/pencilkit): native stroke capture, editing, recognition and stroke-level APIs.
- [tldraw Agent Starter Kit](https://tldraw.dev/starter-kits/agent) / [AI integrations](https://tldraw.dev/docs/ai): structured canvas observations, screenshots and typed actions for agents. A strong architectural reference; not a requirement to embed its Web canvas in the native apps.
- [JSON Canvas specification](https://jsoncanvas.org/spec/1.0/): stable IDs, spatial nodes and edges.
- [MyScript Developer](https://developer.myscript.com/): interactive ink recognition, mathematical/diagram semantics, JIIX exchange format.
- [JIIX format reference](https://developer.myscript.com/docs/cloud/4.5/reference/jiix/): structured ink semantics and bounding boxes.
- [W3C InkML](https://www.w3.org/TR/InkML/): stylus ink interchange reference.

These are implementation and design references rather than a claim that one library already implements all Doodle requirements. Verify licenses and SDK compatibility. In particular, tldraw production use requires the appropriate license under its current terms; [license documentation](https://tldraw.dev/community/license).

---

## 4. Agent Runtime and Document Editing

### 4.1 Agent design

Treat an AI agent as an authorized document collaborator with a limited set of typed, validated operations. Agents should not mutate raw document files, bypass sync, or overwrite arbitrary JSON supplied by a model.

For Phase 0 and Phase 1, expose only the current selection as input and allow proposals for `add_annotation` and `insert_formula`. The client binds the response to the original selection. Only the user can authorize insertion. Transaction application is internal to Doodle. The tables below describe the wider tool catalog for future expansion.

Read tools:

| Tool | Purpose |
|---|---|
| `get_page(pageId)` | Retrieve page structure and recognized content |
| `get_selection()` | Retrieve selected IDs, bounds, recognized content |
| `get_object(objectId)` | Retrieve a specific object and provenance |
| `render_region(pageId, bounds)` | Inspect a visual crop |
| `search_notes(query, scope)` | Retrieve permitted relevant note passages |
| `get_transcript(audioId, interval)` | Retrieve relevant transcript segments |

Write/proposal tools:

| Tool | Purpose |
|---|---|
| `add_highlight(targetId, style)` | Create a reversible, anchored highlight |
| `add_annotation(targetId, content, style)` | Attach an explanatory note |
| `insert_text(pageId, anchor, content)` | Add a typed content block |
| `insert_formula(pageId, anchor, latex)` | Add a safely rendered equation |
| `draw_shape(pageId, geometry, style)` | Insert a vector shape, arrow or allowed path |
| `insert_chart(pageId, chartSpec)` | Render a chart or mathematical plot |
| `propose_edit(targetId, change, baseRevision)` | Request a modification for review |
| `apply_transaction(proposalId, expectedState)` | Apply previously authorized operations atomically |

Illustrative action:

```json
{
  "action": "add_annotation",
  "targetId": "formula_001",
  "style": "sticky_note",
  "content": "This formula requires P(B) > 0.",
  "baseRevision": "rev_1"
}
```

A tool invocation must go through a shared transaction service:
1. Validate the tool's typed schema, IDs, permissions, input limits, coordinate system and base revision.
2. Resolve anchors, check target existence/current revision, and calculate layout without covering important content where possible.
3. Provide previews/confirmation when needed and attribute the edit to the AI.
4. Apply the authorized transaction to the same collaborative document as human edits.
5. Persist locally/server-side as appropriate, synchronize changes, and record enough history for undo and review.
6. If a user changed or deleted the target during inference, rebase/revalidate or mark the proposal stale instead of silently applying it.

AI charts and equations should use structured function expressions, LaTeX or typed chart/shape specifications rendered deterministically. Avoid relying on an LLM to generate thousands of raw pressure points or accurate mathematical graphics from a freehand description. For freehand sketches, use validated vector paths and bounded animations.

### 4.2 Circle to Ask AI

MVP interaction:
1. Lasso handwriting or use **Select PDF** to draw a rectangle on an imported page on either device. Capture the source IDs or the immutable PDF digest, original page index and writing-area rectangle. A PDF selection includes the clipped Doodle ink inside that rectangle by default. Offer **Include handwriting** in the preview so the user can send the printed exercise alone. Exclude typed text and AI pins. Keep all pixels already embedded in the cropped original. Revalidate the reviewed ink before insertion when handwriting was included.
2. Choose **Ask AI**, enter a question or use **Explain**, inspect the selected context and send explicitly.
3. Show the answer in a temporary panel. Dismissal leaves the notebook unchanged. A response alone never creates a synchronized object.
4. Offer **Attach explanation** or **Insert formula** when the response supports it. Preview placement beside the source, with a movable or collapsed annotation if space is limited. Keep formula source editable as LaTeX.
5. On confirmation, validate the proposal against the current target. Recompute placement after a move. Block insertion after a content change or deletion and offer to ask again. Reject invalid output without applying a partial edit.
6. Commit once, mark the inserted object as AI-authored, sync it and allow selective undo. Keep the original ink and unrelated edits intact.

The MVP uses separate tools for handwriting and PDF regions. Later, optional freehand closed-circle gestures can invoke the menu with a deliberate hold/gesture classifier or undo, avoiding accidental activation when writing O, 0, parentheses or drawing circles.

### 4.3 Proactive AI modes

- **On-demand:** responds only to user requests.
- **Review:** analyzes a selected passage or completed page and proposes corrections, missing conditions, or summaries.
- **Copilot (opt-in):** analyzes changes after pauses and offers timely suggestions without interrupting handwriting.

Examples:
- Highlight a definition or important lecture point.
- Identify a possible error in a mathematical derivation and show the reasoning as a comment, not an overwrite.
- Add prerequisites and counterexamples.
- Insert a probability distribution graph, a labeled diagram or a worked example.
- Supplement incomplete notes with relevant transcript excerpts.
- Create a study aid from related source passages.

AI annotations and highlights live in a distinguishable layer; support show/hide, accept/reject, selective undo, authorship, review history and source links. By default, propose changes to existing user-authored material; do not delete or overwrite original ink autonomously. Explicitly authorized additive actions may be applied directly and must remain reversible.

### 4.4 External Agent integration (future)

Expose an authenticated **Doodle MCP Server** backed by the same document APIs and permissions. Support scoped notebook access and read-only or write/proposal capabilities. External agents such as Codex, Claude Code and custom tools can read selected notes or propose structured changes without reverse-engineering UI or storage. Use separate user authorization for access and revocation; do not expose all notebooks by default.

Reference: [Model Context Protocol](https://modelcontextprotocol.io/).

### 4.5 OpenAI and bring your own key (BYOK)

**OpenAI is the first provider.** Both native apps must let users supply their own OpenAI API key. The MVP requires no Doodle-funded AI service. Keep the provider interface replaceable and choose a model supporting image input and structured answers during Phase 0.

- In **Settings → OpenAI** on iPad and Mac, support multiple named keys per device. Accept secrets only in a masked field. Generate a unique name if the user leaves it blank. Show the **Active key** by name in Settings and before sending in Ask AI. On upgrade, recognize the previous single saved key as **Default** without requiring re-entry.
- Adding a key activates it. Users can switch the active key, replace its value without changing its name or storage mode, or remove that key after confirmation. Restore a remembered active key on relaunch. When the active key is removed or expires, require an explicit choice or addition before the next request. Preserve other keys and accepted edits. Local removal and provider-side revocation are separate actions.
- **Remember API key on this device** defaults to on for each new key. Store remembered keys in separate non-synchronizing Keychain items. Turning it off for a saved key requires confirmation and removes that item from Keychain while retaining the key in process memory. A session key survives dismissing Settings and backgrounding while the process lives. Discard it on process termination. Turning the option back on persists just that key.
- Configure each device independently. Keep key names, secrets and active selections out of notebook data, sync, exports and diagnostics. Use only the active key for **Test Connection** and **Send to OpenAI**. Send requests directly from the device to OpenAI. A connection test sends a fixed text prompt without notebook content. Explain potential API charges.
- Before the first request, explain what leaves the device and who receives it. Keep cloud AI opt-in. Never upload notes on key entry, send background requests, queue offline prompts for later delivery or silently switch credentials/providers.
- Never bundle a developer key or put secrets in notebook data, CRDT changes, exports, fixtures, logs, analytics, crash reports or model prompts. Keep credentials outside the agent's tool context. Verify the credential flow against [OpenAI key safety guidance](https://help.openai.com/en/articles/5112595-best-practices-for-api-key-safety) and [applicable terms](https://openai.com/policies/services-agreement/) before release. Document client exposure risks and any unresolved distribution constraints in Phase 0. Device-local storage alone does not settle this review.
- Handle missing, invalid or revoked keys, model access errors, quota/rate limits, offline state, timeout and malformed responses. Give a specific recovery action, preserve the selection and avoid automatic billable retries. Existing notes and synchronization must continue to work.

---

## 5. Audio Recording, Transcription and Summaries

### Core behavior

- Record audio alongside a notebook/page, import existing recordings and play them back.
- Associate strokes and text edits with recording time where practical (monotonic session-relative timestamps and durable audio anchors).
- Perform live or post-recording transcription; support timestamps and searchable segments.
- Generate a structured meeting or lecture summary including decisions, questions, explanations and action items.
- Link summarized claims to transcript time ranges when possible.
- Let a user select a handwritten formula to jump to the corresponding lecture recording segment or ask AI to explain it based on that context.
- Store audio separately from collaborative object state; allow local recording and deferred upload.
- Provide recording indicators, pause/stop, permissions, clear consent expectations, retention controls, and deletion of recordings/transcripts.

### Technical options

- AVFoundation for capture/playback.
- Apple SpeechAnalyzer / SpeechTranscriber where supported; validate locale, hardware and OS availability.
- Whisper-family or cloud transcription as a fallback; support bilingual lecture evaluation.
- An LLM for structured summary, not as a substitute for recognizing the source audio.
- Store transcript segments with IDs, start/end timestamps, text and source recording IDs. Speaker labeling is an optional later enhancement; do not manufacture speaker identity.

Reference: [Apple WWDC25 SpeechAnalyzer](https://developer.apple.com/videos/play/wwdc2025/277/).

---

## 6. Scan and Reset Practice Exams

Goal: import an already attempted exam or worksheet, remove written answers/teacher markings, and create a fresh exercise copy while keeping the original source unchanged.

### Case A: digital PDF with separate ink layer

If Doodle or the imported format preserves independent annotations, create a new exercise copy with the relevant handwriting annotations hidden or removed while retaining the original printed page. Do not assume all imported PDF ink remains a separate object; flattened PDFs use Case B.

### Case B: scanned physical paper or flattened image/PDF

1. Scan with VisionKit or import existing images/PDF.
2. Correct perspective, crop, reduce shadows and normalize contrast.
3. Detect handwritten marks separately from printed text, formulas, tables and diagrams.
4. Generate a pixel mask using color separation for colored ink and segmentation for difficult black ink.
5. Remove masked content / restore the background conservatively.
6. Display original vs cleaned preview, uncertain regions and manual erase/restore controls.
7. Export a new PDF or notebook background; retain original image/PDF and mask.

Technical options:
- VisionKit document scanning, Vision text recognition, OpenCV.
- U-Net/SegFormer-like models for segmentation and conservative image inpainting where needed.
- Investigate DocUnfold/HW5K document handwriting-removal research.
- Evaluate on pencil, blue/red/black ink, graders' marks, equations, grids and scans with shadows.

Printed information occluded by opaque handwriting may not be recoverable. Do not present AI-hallucinated text or formulas as original exam material. Preserve uncertain regions by default or prompt for verification. Test print preservation and ink removal separately. Ship this after the core notebook and sync features.

References: [VisionKit document scanner](https://developer.apple.com/documentation/visionkit/vndocumentcameraviewcontroller), [DocUnfold research](https://ieeexplore.ieee.org/abstract/document/11320455).

---

## 7. Local-First Collaboration and Cross-Device Sync

### 7.1 Core architecture

The user should be able to write, type, read and save without a network connection. The network propagates durable changes; it does not gate drawing or local editing.

```mermaid
flowchart LR
    A[iPadOS Editor] --> B[Local CRDT state + asset cache]
    C[macOS Editor] --> D[Local CRDT state + asset cache]
    B <-->|Incremental changes| E[Authenticated WebSocket Sync]
    D <-->|Incremental changes| E
    F[OpenAI response] --> G[Client preview and user confirmation]
    G --> H1[Shared local transaction engine]
    H1 -->|On requesting iPad| B
    H1 -->|On requesting Mac| D
    E --> H[Durable change storage and snapshots]
    B -. Asset retrieval .-> I[Object storage]
    D -. Asset retrieval .-> I
```

Use **Automerge Swift** as the first CRDT candidate because Doodle's primary clients are native Apple apps. Use Automerge Repo networking/storage extension or compatible authenticated sync implementation. Evaluate Yjs/Yrs for future Web editor or alternative sync engine. Do not maintain independent incompatible CRDT histories or replace the entire document on every change.

References:
- [Automerge](https://automerge.org/)
- [automerge-swift](https://github.com/automerge/automerge-swift)
- [automerge-repo-swift](https://github.com/automerge/automerge-repo-swift)
- [MeetingNotes](https://github.com/automerge/MeetingNotes): native SwiftUI collaborative note-taking example; start here for an iPad-to-Mac sync POC.
- [Yjs](https://yjs.dev/): alternative collaboration ecosystem.

CloudKit/iCloud can be evaluated for backup or ecosystem integrations; do not rely on full-file synchronization alone to meet the collaborative editing UX. Supabase Realtime may support ancillary events or backend messaging but does not by itself replace CRDT merging.

### 7.2 Synchronization granularity

- Partition documents (e.g., per-page CRDT documents plus notebook-level metadata/page ordering), especially for large notebooks. Confirm exact partitioning through benchmarks and note cross-document transaction semantics.
- Represent completed strokes/ink objects with stable identity and durable payload references; avoid uploading full drawings after each stroke.
- For in-progress strokes, optionally stream throttled/batched ephemeral point deltas to active peers. Commit the finished stroke as a durable edit. Ensure temporary previews reconcile with the final stroke and never become the only persistent state.
- Use CRDT text operations for character/range edits rather than replacing whole blocks on each keystroke.
- Moves, colors and geometry changes update relevant object properties.
- Fine-grained split/erase operations need explicit deterministic IDs/semantics so concurrent edits cannot silently resurrect deleted ink.
- Use asset storage for large PDFs, images, audio and compact ink blobs. Store references and hashes in collaborative state, fetch lazily and ensure offline access to necessary local copies. Handle assets arriving after their references.
- Keep cursors, selection presence and in-progress sketch previews ephemeral, not permanent history.
- Use durable local outbox, acknowledgements/idempotency, reconnection and change deduplication.
- Persist snapshots and compact history according to retention rules while preserving supported undo/history and compatibility with offline clients.
- [P1-5](docs/M5.md#p1-5--recovery-and-history-compression) keeps a disposable local checkpoint, a revision-matched ink preview and a losslessly packed replay journal. Unacknowledged sync packets must remain available in their original form. A checkpoint failure must leave committed edits recoverable. Before changing a legacy database, create and verify a [local backup](docs/M5.md#device-migration-checks) of its journal and any sync receipts. The local packed format requires an updated reader. The relay and wire format stay unchanged.

For [M9](docs/M9.md), keep the shared library identity independent of the relay host and port. Verify a new address against the existing invitation before saving it. Confirm a switch to a different identity. Preserve local-only notebooks, offline edits and a deliberate sync pause. Reject a replay that is behind the device or disagrees with its last acknowledged operation. Keep recoverable snapshots of the relay journals separate from the credentials required to restore them.

### 7.3 Conflict handling

Use the same local transaction engine for human edits and accepted AI proposals. Each commit carries a unique operation ID, author/device, target IDs, relevant preconditions and undo information. Persist the change and pending delivery together, or recover pending changes from durable history after a crash. Deduplicate retries. Server acknowledgement and local save are separate states.

For the MVP, merge independent edits, use character-level merging within a text block, and keep a concurrently deleted object hidden with conflicting edits recoverable. Resolve simultaneous moves deterministically as whole transforms. Undo acts on the originating operation. If undo would destroy subsequent edits to the same object, surface the conflict before proceeding.

CRDT convergence is not the same as semantic correctness. Define behavior for delete versus update, concurrent text changes, object moves, annotation target deletion, stale AI proposals, partial asset transfer and undo.

For the initial implementation, keep destructive edits reversible, preserve independent changes, and surface meaningful conflicts. Undo should reverse the current user's operation (or a selected AI transaction) rather than rolling back everyone else's concurrent work. Agent edits must use the same authorized operation pipeline as native edits.

### 7.4 Proposed experience targets (not benchmark results)

| Measurement | Initial target |
|---|---|
| Drawing latency | Native, responsive; no AI or network wait in input/rendering hot path |
| Online cross-device propagation | P95 < 500 ms under a defined healthy-network test for small committed edits |
| Offline operation | All core note editing, reading and local persistence available |
| Reconnection | Automatically synchronize missed changes with no silent data loss |
| Concurrent operations | Convergent document state; preserve independent edits and handle documented conflicts |
| Data integrity | Crash/relaunch restores committed local edits; source ink survives recognition/AI failures |

Benchmark on real iPads and Macs, with long writing sessions, large PDFs, reconnects, slow network, high stroke counts and concurrent agent operations. Report actual latency and failure modes rather than claiming Google Docs-level performance merely from library selection.

---

## 8. Technical Stack

| Area | Preferred approach |
|---|---|
| iPadOS UI | SwiftUI + UIKit where necessary |
| macOS UI | SwiftUI + AppKit where necessary |
| Ink | PencilKit, platform-adapted rendering/input |
| Text | TextKit 2 / native text components; CRDT-compatible text integration |
| PDF | PDFKit |
| Local storage | SQLite + GRDB.swift for metadata/cache/asset management; Automerge persistence for collaborative state |
| Schema | Versioned Swift Codable models and documented JSON Schema or equivalent contract |
| Semantic recognition | PencilKit recognizer + Vision where supported; selective MyScript/multimodal recognition |
| Scan | VisionKit |
| Audio | AVFoundation + Apple Speech or Whisper/cloud fallback |
| Cross-device sync | Automerge Swift + compatible sync protocol over authenticated WebSocket |
| General backend | TypeScript/Node.js |
| AI runtime | OpenAI first, user-supplied key, replaceable provider adapter, client-side proposal validation |
| Vision processing | Python + FastAPI + PyTorch/OpenCV when a separate service is justified |
| Auth/metadata | Supabase/PostgreSQL or equivalent verified service |
| Large asset storage | S3-compatible object storage or Supabase Storage |
| External agents | MCP Server (later) |
| Web | Optional future client; not a prerequisite for native MVP |

Follow Section 4.5 for personal OpenAI credentials. Keep any Doodle-owned service secrets server-side. Notebook authentication and AI credentials have separate lifecycles.

### Backend responsibilities

- Authenticate users/devices and enforce notebook/asset permissions at server boundaries.
- Route CRDT changes and persist acknowledged data.
- Manage blob storage, retries, signed download/upload authorization and quotas.
- Later, run separately authorized managed AI or transcription jobs. MVP BYOK requests are outside the sync backend.
- Maintain schema/tool compatibility and observability.
- Support data export, deletion and account recovery policies.

The backend can be modular before it becomes distributed. Do not deploy many services prematurely: a small authenticated sync/backend service and native clients are sufficient for the first POC. Choose production deployment only after profiling sustained WebSocket, storage and AI worker needs.

---

## 9. Monorepo and Apple Platform Organization

**Keep iPadOS, macOS and backend services in one Git repository: `doodle`.** A repository is a source-control boundary, not an App Store package. Multiple independent Xcode targets, schemes, Swift Packages and services can coexist in one repository.

Use an Xcode Workspace (or a single Xcode project plus local Swift Packages if simpler initially), with separate iPadOS and macOS native App Targets. A shared Swift package contains platform-neutral logic; use separate conditional adapters or platform-specific modules for PencilKit/UIKit/AppKit integration.

Each target has its own bundle identifier, capabilities, assets, entitlements, signing and build settings where needed. Shared account identity and sync infrastructure provide cross-device continuity. A future universal-purchase distribution strategy requires separate App Store configuration; it does not determine the Git repository structure.

Proposed structure:

```text
doodle/
├── Doodle.xcworkspace/              # Optional initially; Apple app integration
├── apps/
│   ├── ipad/                       # Doodle iPadOS app target, UI, Apple Pencil
│   ├── macos/                      # Doodle macOS app target, desktop UI
│   └── web/                        # Reserved future client
├── packages/
│   ├── DoodleCore/                 # Shared objects, schema, transactions
│   ├── DoodleInk/                  # Ink encoding, semantics and adapters
│   ├── DoodleRendering/            # Shared geometry/layout and rendering abstractions
│   ├── DoodleStorage/              # Persistence, asset cache, search index
│   ├── DoodleSync/                 # CRDT, transport, reconnect and merging
│   └── DoodleAgent/                # AI context builder, tools, proposals
├── services/
│   ├── sync-server/                # Authenticated collaboration and persistence
│   ├── ai-agent/                   # Agent orchestration
│   ├── transcription/             # Optional audio processing workers
│   ├── document-vision/            # Optional scan-cleaning workers
│   └── mcp-server/                 # Future external tool integration
├── schemas/                        # Versioned cross-language data and tool contracts
├── fixtures/                       # Synthetic/non-sensitive ink, PDF, CRDT test data
├── tests/                          # Cross-platform, sync, migration and agent tests
├── docs/                           # Architecture decisions and API documentation
├── .github/workflows/              # CI; Apple targets require macOS/Xcode runners
├── SPEC.md
├── AGENTS.md
└── README.md
```

Create only folders needed for the current milestone. The layout is a proposed module boundary, not a demand to create every folder, package or service immediately. A single shared Swift package with targets can be sufficient for the POC; split when dependencies or component boundaries justify it.

### Shared vs platform-specific

| Shared | iPadOS-specific | macOS-specific |
|---|---|---|
| Document IDs, types and schema | PencilKit input | AppKit/editor integration |
| Transaction and undo semantics | Touch/gesture/lasso UX | Mouse/keyboard interactions |
| CRDT and persistence | Camera scanning | Desktop windows/shortcuts |
| AI tools, context and permissions | Pencil tool palette | Desktop text-editing layout |
| Recognition contracts and indexing | Device capture adapters | Desktop ink display adapters |
| Portable geometry and layouts | iPad view composition | Mac view composition |

Use macOS/Xcode CI for native compilation and XCTest; run Linux/Node/Python service tests as appropriate. Pin dependencies after compatibility testing. Keep schema migrations and contract fixtures tested across clients. Never use real student notes or private recordings as checked-in fixtures.

---

## 10. Roadmap and Priorities

### Phase 0 — Architecture and technical proof of concept

**Decision to make.** Can a real iPad and Mac share one editable page reliably, and can a user turn an OpenAI answer about selected ink into a safe, editable change? Choose the smallest viable architecture from measured results.

**Experiment boundary.** One test identity, one notebook, one fixed page, a real Apple Pencil, two minimal native clients, one shared Swift package and one authenticated development sync service are sufficient. Use completed strokes, plain text, annotations and formulas. Use synthetic notes. No library UI, full PDF workflow, production hosting, additional AI providers, continuous OCR or live stroke streaming is required.

#### Required checks, in execution order

| ID | Exercise | Pass condition |
|---|---|---|
| P0-1 | Compile and run on the target iPad and Mac. Check PencilKit capture, stable stroke mapping, lasso, Mac rendering, text editing and Automerge Swift. | Record Xcode, SDKs, OS versions, hardware and dependency versions. Demonstrate a working path for each essential capability, including fallbacks. Missing optional recognition APIs do not block the experiment. |
| P0-2 | Write a formula with multiple strokes, select a subset at different zoom levels, move it, erase a whole stroke, undo and reopen. Force quit after a confirmed local save while offline. | Surviving stroke IDs, attributes, geometry and selection mapping round-trip. All committed edits recover before network access. Drawing continues with AI and sync unavailable. |
| P0-3 | Write on iPad and type on Mac on the same page. Inspect incremental changes and compare both views at different zoom levels. | Each device shows the other's committed edits without reloading. Ink and text align in page coordinates. Adding a stroke or character does not resend the full page. |
| P0-4 | Disconnect both devices, make independent edits and concurrent text edits, relaunch one offline, reconnect and replay duplicate deliveries. Also test move versus delete and an asset arriving after its reference. | Both devices converge with no lost independent edits, duplicate objects or resurrected deletions. Missing assets show a recoverable pending state. Record the outcome of each conflict case. |
| P0-5 | Exercise upgrade from one saved key, multiple named keys, active selection, default-on remembering, session-only use, relaunch, replacement and removal on iPad and Mac. Inspect request routing and data isolation with synthetic keys. | A valid key enables a real request. Only the chosen key authorizes requests. Remembered keys persist, temporary keys expire on process exit and no fallback occurs. Credentials stay out of shared state, exports and diagnostics. Editing and sync work without a key. Record risks under Section 4.5. |
| P0-6 | Disable OCR, lasso a handwritten equation and ask OpenAI to explain one step. Inspect the outgoing crop and text. Test missing/invalid keys, quota errors, timeouts and malformed output with simulated failures. | A real multimodal response addresses the selected step, checked against a known example. Unselected notes stay out of the request. Failure and dismissal leave the document unchanged. Mocks alone cannot pass the live test. |
| P0-7 | In separate trials accept an anchored explanation and a formula. Edit the LaTeX on Mac. Move, modify or delete the source while another answer is pending. Undo an insertion after an unrelated edit on the other device. | Each accepted object appears once on both clients with attribution. Anchors follow movement, stale proposals cannot commit, and undo preserves the original ink and unrelated edits. |

#### Measurements and architecture decisions

- **Propagation.** Measure from local commit to the first remote frame showing that edit, using synchronized clocks with recorded error or a common video timebase. Collect at least 100 small edits per direction on a documented healthy network. Record round-trip time, packet loss, sample counts, median and P95 separately for ink and text. The initial target is P95 below 500 ms in each direction.
- **Drawing and scale.** Compare drawing with sync disabled and enabled, including an outstanding AI request. Record frame stalls, page-open time, peak memory, persisted history size, bytes per edit and reconnect time at 1,000, 10,000 and 50,000 strokes. Include a sustained writing session and report duration. Use a 100-page PDF fixture during Phase 1 once import exists.
- **Storage choice.** Start with Automerge Swift and per-stroke identity. If measurements show excessive change size, memory or history growth, compare compact immutable ink payloads with CRDT-managed references using the same fixtures. Record the chosen encoding, partitioning, recovery and undo trade-offs before committing to the design.

**Exit criteria.** Record pass, fail or blocked for P0-1 through P0-7 with evidence, reproduction steps and outstanding decisions. All seven must pass before expanding to Phase 1. Missing hardware or credentials leave the relevant check blocked. Data loss, credential leakage and unauthorized edits are blockers at any scale. Performance figures are engineering targets. Document misses, a mitigation and a retest plan. Stress-test sizes are measurement points only.

### Phase 1 — First usable AI notebook

Deliver the release scope and workflow in Section 2.0. Expand the proven single page to notebook management, multi-page PDF backgrounds, basic tools, recovery, authenticated device sync and PDF export. Ship selection-based OpenAI BYOK on both clients, including editable formulas, anchored explanations and reversible insertion. Verify privacy and credential handling before distribution. Repeat the Phase 0 checks with real notebook workflows and the large PDF fixture.

[M6](docs/M6.md) covers notebook and page creation, naming, reopening, ordering, navigation and recoverable deletion. Keep each library’s catalog separate from individual page documents. Preserve the original page, keep the last page choice local to each device and deliver pending edits after a page switch. The shared catalog and open page sync live. Fetch other pages on demand and make previously downloaded content available offline. PDF backgrounds and export remain separate Phase 1 work.

[M7](docs/M7.md) starts with per-device notebook downloads (P1-6) and multi-page PDF import (P1-7). Preserve one immutable source per file digest in each library. Map a stable page ID to its original PDF page number independently of display order. Keep ink and typed edits in page journals. Support a reference arriving before its asset, verify downloads before displaying them and distinguish uncached pages from blank paper.

Render visible PDF regions at the current zoom and display scale. Let users preview pages and jump by notebook position. Export the current page or the visible notebook in its current order, including ink, typed text and saved AI notes. Make missing content explicit before saving. Keep the source intact and render saved formulas locally. Use a 100-page fixture for regression checks. For printed exercises, preview the exact cropped PNG and an editable question before sending. Anchor accepted explanations and formulas to that printed region, independently of handwriting and notebook order.

[M8](docs/M8.md) adds iPad pen and highlighter settings and editable plain text boxes on both devices. Keep tool preferences local and preserve each stroke’s own ink attributes. Store each box’s text, placement and deletion state independently. Merge concurrent text edits at character level. Keep deleted boxes recoverable and the original page heading intact. Include visible boxes in thumbnails and exported PDFs. Exclude Doodle text from handwriting and PDF question images.

[M9](docs/M9.md) starts with verified address changes, reconnect checks and relay backup and restore. Follow with a reachable private relay independent of the editing Mac, then test across separate networks and after a host migration. Keep local editing independent of service availability. Treat hosting, operating cost and the choice of network as open decisions.

### Phase 2 — AI-native note-taking
- Semantic Ink Engine, selective recognition, full-text search and optional natural circle gestures.
- Expand the existing Agent API with highlights, charts, review mode and broader source-aware context.
- Accept/reject history; safe additive AI edits and opt-in proactive Copilot.
- Expand support for advanced math, diagrams, multilingual notes, and handwriting correction workflows based on evaluation.

### Phase 3 — Audio, study and knowledge workflows
- Meeting/lecture recording, audio import, transcription, summaries and action items.
- Timestamp-linked handwritten content.
- Semantic search across permitted notebooks, spaced review aids and flashcards.
- Expand keyboard-first Document Mode and cross-device companion workflows.

### Phase 4 — Exam Reset and advanced vision
- Document scanning, digital ink-layer reset and scanned handwriting-removal pipeline.
- Preview, confidence/uncertainty indicators and manual correction; export clean practice papers.
- Wrong-question notebooks, practice exams and study tools.

### Phase 5 — Agent ecosystem and extensions
- External MCP interface, documented tool schemas and permissions.
- Visual AI whiteboard with streamed speech and deterministic drawing.
- Personal knowledge graph, AI proposal/diff review, shared notebooks and future optional Web editor.
- Evaluate opening the versioned document format and selected SDK components for third-party developers.

### Later-stage product ideas (recorded, not MVP obligations)

- Knowledge graph connecting concepts across courses and projects.
- Natural language search: "find the lecture where I wrote about conditional independence."
- AI-generated study guides, flashcards, mock exams and personalized error review.
- Live whiteboard tutor speaking while inserting explanations and structured diagrams.
- Git-like review of AI changes, scoped rollback and provenance.
- Multi-device companion experience with content-aware cross-screen handoff.
- Optional integrations with external knowledge systems, controlled through the Agent API.

---

## 11. Test and Risk Register

| Risk | Mitigation / test |
|---|---|
| PencilKit new APIs unavailable on target OS/device | Explicit Xcode compile/runtime compatibility checks, graceful fallback, document minimum supported version |
| Native ink on Mac differs from iPad rendering/editing | Real-device round-trip fidelity tests; separate editor adapters, native ink preservation |
| Recognition errors in math, handwriting or mixed languages | Benchmark representative synthetic/consented notes; visual context + text; allow correction and retain raw ink |
| CRDT performance for thousands of strokes | Test stroke granularity, compact payloads, page partitioning, history size, batching and viewport rendering |
| Semantic/visual content drifts | Stable IDs, revisions/hash checks, invalidation, source anchors, test move/split/delete and text reflow |
| Concurrent human and AI edits | Validate revisions, proposal/acceptance, operation-scoped undo, deterministic conflict policy |
| Network loss, retries, duplicate delivery | Offline outbox, reconnect, idempotency, crash recovery, replay tests |
| Large blobs missing or partially downloaded | Asset manifests, hash checks, pending states, local cache and retry |
| Exam cleanup damages printed content | Before/after checks, masks and manual restoration, preserve original, verify high-risk regions |
| AI wrong answers or misleading edits | Clear attribution, review workflow, source references, no autonomous destructive defaults |
| Personal OpenAI key exposure or unintended spend | Verify credential isolation, inspect outgoing requests with test data, check redaction and removal, require explicit sends and retries |
| Proprietary SDK licenses or paid AI cost | Evaluate licenses/pricing; isolate providers with replaceable interfaces, rate limits |
| Private classroom/meeting information | Permission and consent controls, minimal scoped uploads, access controls, delete/export and retention policies |
| Multi-platform complexity | Share core modules, separate UI targets, native CI, phased milestones |

---

## 12. Key Decisions and Open Questions

### Agreed direction

- Name: Doodle; Git repository: `doodle` (availability/trademark/domain not yet verified).
- Native iPadOS + macOS, one monorepo, shared Swift core and distinct app targets.
- AI-native structured document model with visual, structural and semantic layers and portable Markdown/JSON views.
- Local-first incremental synchronization, based on CRDT; Automerge Swift is the first candidate.
- Agent tools operate on structured document objects and use non-destructive, validated edits.
- Phase 1 includes OpenAI BYOK, selection-based Ask AI, anchored explanations and editable formulas alongside handwriting and typing sync. Section 2.0 governs release scope.
- Preserve original content and editable provenance; expand into study and external-agent functionality later.

### Validate before locking the architecture

- Minimum iPadOS/macOS versions, exact Apple SDK API availability and Mac ink rendering path.
- Final stroke payload encoding, stable IDs, partial erasure semantics, page-level CRDT design and history retention.
- TextKit/CRDT rich text integration and canvas-to-flow layout design.
- On-device recognition performance, multilingual/mathematical coverage and when to invoke optional third-party services.
- OpenAI model choice, device-local BYOK credential design and distribution review, cost controls and privacy choices. OpenAI support and user-provided keys are MVP requirements.
- Authentication, sync transport/storage implementation and production hosting.
- Product branding/trademark/domain and native bundle identifiers.
- Commercial SDK license terms and source availability for handwriting-removal models.

### Instructions for the next Coding Agent

1. Read this specification fully before generating code.
2. Begin with Phase 0, not branding, a complete UI, a multi-service backend or advanced AI features.
3. Inspect the actual repository, installed Xcode/SDKs, dependencies and platform targets before making changes; do not assume every referenced new API is available.
4. Propose a short implementation plan and record important architectural decisions in `docs/`.
5. Follow the Phase 0 checks in Section 10. Record blocked checks explicitly. Never request a real credential in repository files, chat or test fixtures.
6. Use synthetic fixtures, explicit test cases and measurable acceptance criteria. AI suggestions must be attributable, validated and reversible.
7. Treat model choice, deployment, schema/engine internals and compatibility constraints as decisions to validate rather than invented completed features.
8. Keep scope small and report blockers, failing tests and actual device benchmark results transparently.

The overall goal is not to reproduce another proprietary notebook application's interface. Doodle should establish its own native visual identity and interaction design, built around the experience of humans and agents collaboratively authoring a single structured notebook.
