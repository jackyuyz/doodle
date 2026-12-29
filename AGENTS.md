# Doodle

See [SPEC.md](SPEC.md) for the product roadmap and [M1](docs/M1.md) and [M2](docs/M2.md) for the iPadOS and macOS prototype.

## Record project changes in `task.md`

1. Append entries to [task.md](task.md) at the repository root in chronological order, newest last. Log only work that changes the project, including code, tests, configuration, dependencies, specs and documentation. Skip discussions, read-only investigations, standalone checks and attempts that leave no changes.

2. Write one entry per task. Group related implementation, fixes and verification in that entry. Add it when the work is complete, before committing or handing off. If interrupted with changes in place, mark the entry incomplete and list what remains. Update that entry when work resumes.

3. Use the heading `## YYYY-MM-DD · Category · Specific task name`. Get the date with `TZ=America/New_York date +%F`. Choose one of `Feature`, `Fix`, `Refactor`, `Configuration`, `Dependency`, `Spec` or `Docs`. In 2–4 bullets, summarize what changed, the key files and the results of relevant checks. Explain any skipped or blocked checks.

4. Preserve committed history and explain corrections. Include the corresponding log entry when committing project changes. These rules do not authorize a commit, push or amend. Record time spent, branch names, commit hashes or agent identities only when requested.

5. Keep acceptance data and conclusions in the relevant milestone document, currently [docs/M2.md](docs/M2.md). Link to it from the log without duplicating the evidence. Distinguish configuration changes, verified behavior and releases. Name the environment actually tested, such as macOS, an iPad simulator or a physical iPad. Claim distribution only after it succeeds and name the channel, such as TestFlight or the App Store.

## Verify Doodle changes

Use the commands in [README.md](README.md) for the affected targets. Run all three suites for changes that affect both apps and the shared package.

- Run the Swift package tests for `packages/DoodleKit`, including storage and dependency changes.
- Run the `DoodleMac` scheme for `apps/macOS`, `tests/Mac` and native PencilKit round trips.
- Run the `DoodlePad` scheme for `apps/iPad` and `tests/PadUI`. Use the documented simulator in portrait with a full-size window.
- Test both schemes for changes to `apps/Shared`. For project configuration changes, edit `project.yml`, regenerate `Doodle.xcodeproj` with XcodeGen and verify the affected schemes.

For documentation-only changes, check the edited text, links and references against the repository.

### iPad testing

Use the iPad simulator by default for development, debugging and regression tests. Run routine checks independently. Deploy to a physical iPad only when the user requests it or a check requires real hardware, such as Apple Pencil pressure or on-device performance.

Group nonblocking hardware checks for milestone review. When a check needs the user's help, ask directly and explain what to try and what to observe. Continue any work that can proceed independently.

## UI copy

Avoid unnecessary secondary labels and descriptions. Let the layout do the explaining.
