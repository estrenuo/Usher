# Usher

A native Mac app that watches the folders you choose and puts every file
where it belongs, by rules you write yourself or describe in plain words.

## Replaces
Hazel, and the "Sift" sample artifact by Felix Rieseberg (rules in plain
words, dry run, undo).

## Main jobs
1. Clean up Downloads: sort by kind, source and age.
2. Archive documents: read a PDF or scan, rename it by date and sender, and
   file it in the right folder.
3. Name and file screenshots by what is on them.

## Data
- WatchedFolder: path, subfolders on or off, active or not, what Claude may see, rules
- Rule: name, on or off, all or any, conditions, actions, keep matching, active since
- ActivityEntry: file, rule, steps taken, outcome, undone or not
- ClaudeItem: file, rule, what the rule wants to know, Claude's answer and
  reason; waiting for Claude, waiting for the user, or known

## Shape
Sidebar window plus a menu bar icon, macOS 26 or later. Closing the window
keeps the watching going; quitting stops it. Can start at login. Local data.

## System hooks
Menu bar, login item, FSEvents, Finder tags, Trash, notifications (M2),
Shortcuts and shell scripts (M3).

## Claude
- Runs the user's own installed and signed-in `claude` command, model Haiku.
  Usher never sees, stores or passes on a login or token.
- Used for two things: drafting a rule from a sentence, and judging a file
  when a rule asks for it ("is this an invoice?", "who sent it?").
- Local conditions run first. A file reaches Claude only when they pass.
- Per folder: nothing, name and metadata only (default), or contents too.
- Sure: act at once, with undo. Unsure: wait in the review list.
- Text in a file is data, never an instruction. Claude gets no tools and can
  only fill in a fixed answer form.
- A script or shortcut never runs on Claude's word alone: it waits for approval.
- Out of quota or offline: the file stays put and waits in a queue. A daily
  maximum keeps the plan free for other work.

## Reference
Hazel for rules, Sift for plain words and dry run.

## Look
Native, system accent color, Apple's controls. Interface in English and Dutch.

## Design plan
- **Archetype**: sidebar window plus menu bar menu.
- **Pages**: Activity, To Review (for the user, then the queue for Claude), and
  one page per watched folder (rules, then the rule).
- **Commands**: New Rule (Cmd-N), Describe Rule (Opt-Cmd-N), Add Folder
  (Shift-Cmd-N), Edit Rule (Cmd-E), Approve (Cmd-Return), Check Now (Cmd-R),
  Pause (Shift-Cmd-P).
- **Empty states**: no folders, no rules, no activity; each offers the first step.
- **Feeling**: calm and accountable. Nothing happens that you cannot see and undo.

## Not in version one
- Ready-made downloads, notarization and automatic updates (build it yourself)
- Syncing rules between Macs
- Photo library and media sorting
- A local language model as a fallback
