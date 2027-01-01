# Usher

A native macOS app in SwiftUI that watches folders and sorts files by rules.
Local SwiftData database, no server. The repository is public: no names, paths
or file names of real people or companies in code, samples, docs or commits.
No AI attribution in commit messages.

## How it works

`Watcher` (app) hears changes through FSEvents, and asks `Sorter` (kit, an
actor) for a round over the folder. `Sorter.process` takes each file past the
rules; `Performer` does the work and returns `Step`s; `Watcher` writes them to
an `ActivityEntry`, and `Undo` reverses them.

Keep these true:

- **Never lose a file.** No overwriting (`renamex_np` with `RENAME_EXCL`), no
  deleting, only the Trash. A missing destination folder is an error.
- **Preview and real run share one path.** `Performer(isRehearsal: true)` only
  remembers the names it would take. Never write a second implementation.
- **A rule gets a file once.** The history is file id to rule ids, from the
  activity log. It includes undone and unchecked files. An edit that changes
  what a rule does gives it a new id (`Rule.replacing`).
- **File ids.** `FileFacts.track` sets `UF_TRACKED`, so macOS gives the file a
  document number that survives saving by replacement. The inode does not.
- **A rule that may not act still claims the file.** When a higher rule matches
  but is not for older files, or cannot be decided (text not readable), lower
  rules do not get the file.
- **Claude judges, it never acts.** `Rule.decide` says what a rule still needs
  to know; `ClaudeDesk` asks it one file at a time and keeps the answer; the next
  round acts on it. Claude gets no tools and returns only the fields of
  `ClaudeRequest.form`. Text from a file goes into `input`, never `instructions`.
- **Waiting is not failing.** A file that waits for Claude or the user stays put,
  and no lower rule gets it. `ClaudeGate` decides when Claude may be asked.
- **No login, no key.** `ClaudeCommand.environment` passes on only what it lists.
  Tests use a fake command (`FakeClaude`); a /tmp store never gets the real one.
- **One queue.** Rounds, applying a preview and undo all go through
  `Watcher.enqueue`, so the history is never out of date.

## Layout

- `Sources/Usher/` the app. `App.swift` has the window, menus, and the database location.
- `Sources/UsherKit/` rules and data logic with no SwiftUI. Tests in `Tests/UsherKitTests/`.
- `Package.swift` a Swift package. There is no Xcode project.
- `build.sh` builds, signs, and installs `~/Applications/Usher.app`.
- `Icon/AppIcon.icon` the app icon, an Icon Composer file (JSON plus SVG layers). `build.sh` compiles it with `tools/make_icon.sh`; `tools/icon_review.sh` renders every look into one PNG.
- `Localization/` Dutch texts; the English text in the code is the key. `build.sh` copies it into the app.
- `docs/` the brief and the user stories.

## Stories

- `docs/STORIES.md` is the only place for what has to be built and how far it is. There is no TODO or backlog file next to it; the brief says what is wanted, never the status.
- Status follows `main`: `done` means the code is on `main`; `doing` means part of it is built, or it sits on a branch that is not merged yet; `todo` means nothing is built.
- Change `Status:` in the same commit as the code.
- A new wish or bug first gets a story or an acceptance line, then gets built.

## Build and check

- Build and install: `./build.sh`. Add `--open` to restart the app with the new build. The build shows warnings; fix them.
- Unit tests: `swift test --scratch-path ~/Library/Developer/Usher/test-build`.
- Self-test (the app's real functions on a /tmp store): `tools/selftest.sh`. Exit 0 when every check passes. Add a check for every story with logic in `SelfTest.swift`, in a group (`SelfTest.groups`). `tools/selftest.sh sorting` runs only those groups; a wrong name prints the list. A run that hangs is killed after 120 s.
- Snapshots with sample data: `tools/snap.sh`.
  It writes `/tmp/Usher-shots/<page>-light.png` and `-dark.png` for every page and sheet, and `settings-<tab>-light.png` and `-dark.png` for every Settings tab, then quits. `APP_SNAPSHOT_PAGES=folder,settings tools/snap.sh` limits the pages.
  For a panel, sheet, or popover, add a capture to `Snapshot.swift` like the Settings loop.
- Snapshots, seed data, and the self-test refuse to run without `APP_STORE` in /tmp.
- Never test against the real database in `~/Library/Application Support/Usher/`.
- Dutch: `python3 tools/check-strings.py` prints PASS when every text has a translation. `tools/snap.sh -AppleLanguages '(nl)'` makes the snapshots in Dutch.
- Behind a locked screen snapshots are drawn without sidebars and glass. That does not count as reviewed.
- Rights: an app started from a terminal borrows the terminal's access to folders. To test with Usher's own rights, start the self-test with `open -n -W --env APP_STORE=/tmp/Usher-self.store --stdout <file> ~/Applications/Usher.app --args -AppleLanguages '(en)' --selftest`. Put `--selftest` last, or no window opens.
- Grid checks: `tools/grid-lint.sh` and `swift tools/check-layout.swift /tmp/Usher-shots/*-layout.json`. Both print PASS.

### How often to run what

- Every commit: `swift test --scratch-path ~/Library/Developer/Usher/test-build` and `./build.sh`.
- Quick feedback on the part you changed: `tools/selftest.sh <groups>`.
- The full `tools/selftest.sh` once, just before opening a PR.
- Snapshots and grid checks only for a commit that changes UI, and only the affected pages (`APP_SNAPSHOT_PAGES=…`). Look at light and dark.
- Known flaky checks are listed here, with why. Report them; do not loop re-running.
- When asked for a full run, run the full self-test, all snapshots and the grid checks anyway.
- A change is done when `swift test` passes, the build has no errors or warnings, and, for a UI change, the grid checks pass and you looked at the light and dark snapshots. A PR is ready when the full self-test passed once.

## Design rules

- Use Apple's controls and system styles. Only the accent color is custom: `UI/Theme.swift` (`ThemeStore.defaultID`). People change it, and light or dark mode, in Settings > Appearance.
- Views use `.tint`, `Palette.accent`, `Palette.accentText` (accent-colored text), and `Palette.onAccent` (text on an accent fill). Never hard-code colors, radii, or durations in views.
- Compare accents: add `APP_ACCENT=<id>` to the snapshot command.
- Spacing comes from `Space` in `UI/Grid.swift`, on a 4 pt grid. Mark custom pages and cards with `.gridArea` and `.gridProbe`.
- Windows open calm: `.noInitialFocus()` on every window and sheet (no focus ring or selected text on open), `.fitsContent()` on sheets and Settings tabs (no scroll bar with nothing to scroll). System scroll bars. Both in `UI/WindowBehavior.swift`.
- Settings: one tab per topic in `SettingsView.swift`, one grouped Form per tab. Add a case to `SettingsTab` for a new tab.
- Window chrome (title bar, toolbar, sidebar, menus, sheets) stays system. Buttons use system styles, like `.borderedProminent`.
- Colors: `.primary`, `.secondary`, `.tint`, and system colors. Never fixed grays or white for text.
- Every action has a menu bar item and a keyboard shortcut.
- `Label` for icon and text pairs. SF Symbols for icons.
- `ContentUnavailableView` for empty states.
- Liquid Glass belongs to floating controls only, never to content.

## Skills

The bama plugin has a skill for each step: `mac-design` (design rules),
`design-system` (accent and tokens), `layout-grid`, `ux-design`,
`swift-swiftui`, `os-integrations`, `performance`, `build-and-verify`,
`test-mac-app`, `app-icon`, `user-stories`, and `improve-loop`. Use them.

## Stories

- `docs/STORIES.md` is the only place for what has to be built and how far it is. There is no TODO or backlog file next to it; a PRD says what is wanted, never the status.
- Status follows `main`: `done` means the code is on `main`, `doing` means part of it is built or it sits on an unmerged branch, `todo` means nothing is built.
- Change `Status:` in the same commit as the code.
- A new wish or bug first gets a story or an acceptance line, then gets built.

## Git

- Commit after each working change, with a message that says what the user can now do.
