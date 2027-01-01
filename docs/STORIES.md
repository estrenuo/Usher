# Stories: Usher

**How to read this file.** Sources: [BRIEF.md](BRIEF.md). Checks: `[unit]` is
`swift test`, `[self]` is `tools/selftest.sh`, `[snap]` is `tools/snap.sh`,
`[manual]` a person must try it. `Screens:` names snapshot pages. Status follows
`main`: `todo` nothing built, `doing` partly built or on a branch, `done` on
`main`, `dropped` will not be built.

| Milestone | done | doing | todo |
|---|---|---|---|
| M1 Local rules | 10 | 0 | 0 |
| M2 Claude | 0 | 6 | 2 |
| M3 More reach | 0 | 0 | 6 |

## M1 Local rules
Done when Usher can keep a Downloads folder tidy for a day without Claude.

### S-001 Add a folder to watch
As the user, I pick a folder and it appears in the sidebar.
Screens: folder
Acceptance:
- [self] Adding the same folder twice keeps one.
- [snap] With no folders, the window offers Add Folder.
UX: Adding a folder changes nothing in it. Rules do, and only once turned on.
Status: done
Source: BRIEF Shape; AppModel.addFolder; SelfTest checkFolders

### S-002 Describe which files a rule is for
As the user, I combine conditions on name, extension, kind, size, age, tags, source and text.
Screens: editor
Acceptance:
- [unit] All and Any work; a rule without conditions matches nothing.
- [unit] When the text of a file cannot be read, later rules do not get the file either.
UX: One row per condition: field, comparison, value.
Status: done
Source: BRIEF Main jobs 1; UsherKit/Rule.swift; RuleTests

### S-003 Say what happens to a matching file
As the user, I let a rule move, copy, rename, tag or trash a file.
Screens: editor
Acceptance:
- [unit] An existing file is never overwritten; the new one gets a number.
- [unit] Name patterns fill in {name}, {year}, {month}, {day} and {ext}, and cannot leave the destination folder.
- [unit] A missing destination folder is an error, not a new folder.
- [unit] Trashing goes to the Trash, never straight to deletion.
UX: Actions run from top to bottom. Nothing can follow Move to Trash.
Status: done
Source: BRIEF Main jobs 1; UsherKit/Performer.swift, Pattern.swift; PerformerTests, RuleTests.patterns

### S-004 See what a rule would do before it does it
As the user, I get a list of files with their new name and place before a rule is turned on.
Screens: preview, preview-empty, preview-empty-on
Depends: S-002, S-003
Acceptance:
- [self] The preview changes no file.
- [self] The preview and the real run give the same result.
- [self] "Only New Files" leaves every existing file alone.
- [self] A file I uncheck is left alone afterwards too.
- [self] Turned on while no file matches, the rule also takes a file that was already there once it matches.
- [snap] With no matching file there is nothing to uncheck or apply: one button turns the rule on, and a rule that is on only has Close.
UX: Turning on a rule, or saving one that is on, always passes through this list.
Status: done
Source: interview; PreviewSheet, Sorter.preview; SorterTests, SelfTest checkPreview

### S-005 Let Usher sort new files by itself
As the user, I drop a file in a watched folder and it is sorted within seconds.
Depends: S-003
Acceptance:
- [self] A new file is sorted without any click.
- [unit] A file that is still growing, or a browser's partial download, is left until it is complete.
- [unit] A rule handles the same file once, so a rename rule cannot repeat itself.
- [manual] Works for Downloads after macOS asked for access.
Status: done
Source: BRIEF Main jobs 1; Watcher, Sorter.sort; SorterTests, SelfTest checkSorting

### S-006 Put rules in order
As the user, I drag rules; the first match wins unless it says to keep matching.
Screens: folder
Acceptance:
- [unit] The first matching rule wins.
- [unit] With keep matching on, later rules run on the result.
- [manual] Dragging a rule changes the order.
Status: done
Source: interview; Sorter.process; SorterTests

### S-007 Look back and undo
As the user, I see every change and put a file back.
Screens: activity
Acceptance:
- [unit] Undo restores place, name and tags, and takes back a file from the Trash.
- [unit] Undo refuses when the file has been moved or replaced since.
- [self] An undone file is not sorted again by the same rule.
Status: done
Source: BRIEF Design plan; Undo, ActivityPage; PerformerTests, SelfTest checkSorting

### S-008 Check and pause from the menu bar
As the user, I see the state, the latest files, and pause or resume.
Acceptance:
- [self] Paused, a new file stays put; after resuming it is sorted.
- [self] Closing the window keeps the watching going.
- [manual] The menu shows the state and recent files.
Status: done
Source: interview; StatusMenu, MainWindow; SelfTest checkSorting, checkWindow

### S-009 Start at login
As the user, I turn on a setting and Usher starts with my Mac.
Screens: settings-general
Acceptance:
- [manual] After logging in, Usher runs without opening its window.
Status: done
Source: interview; GeneralSettings, AppDelegate

### S-010 Use Usher in Dutch or English
As the user, I see the language of my Mac.
Screens: every page, run with `-AppleLanguages '(nl)'`
Acceptance:
- [self] Every name of a field, comparison and action has a Dutch text.
- [snap] No English text on the Dutch pages.
- [manual] The menu bar menu and the system dialogs are in Dutch too.
Status: done
Source: interview; Localization, tools/check-strings.py; SelfTest checkWords

## M2 Claude
Done when a scanned invoice is named and filed by a rule written in one sentence.

### S-020 See whether Claude is ready
As the user, I see if the `claude` command is installed and signed in, and what to do if not.
Acceptance:
- [unit] Missing, signed out and ready are told apart, and so are a command that is too old and a login that is billed apart from a plan.
- [unit] No API key or other Claude setting from the environment reaches the command.
- [snap] Settings > Claude shows the state and what to do about it.
Screens: settings-claude
Status: doing
Source: BRIEF Claude; built, not merged: UsherKit/ClaudeCommand.swift, ClaudeSettings; ClaudeCommandTests

### S-021 Choose per folder what Claude may see
As the user, I pick nothing, name and metadata, or contents too.
Acceptance:
- [unit] The request holds no file text unless the folder allows contents.
- [unit] Of a download address only the site is sent.
- [self] A new folder shows name and details only, and the choice is kept per folder.
Screens: folder
Status: doing
Source: interview; built, not merged: UsherKit/ClaudeJudge.swift, FolderPage; ClaudeJudgeTests, SelfTest checkFolders

### S-022 Write a rule in plain words
As the user, I type a sentence and get a rule I can read and change.
Acceptance:
- [unit] An answer with unknown fields or actions is refused.
- [self] A drafted rule is off until I turn it on through the preview.
- [unit] A folder in the sentence is filled in only when it is on this Mac; otherwise I choose it.
- [unit] Claude gets the sentence and nothing about my files or folders.
Screens: describe, editor-drafted
UX: The sentence opens the normal rule editor, filled in. One more sheet, no second kind of rule.
Status: doing
Source: BRIEF Claude; built, not merged: UsherKit/RuleDraft.swift, DescribeSheet; RuleDraftTests, SelfTest checkDescribe

### S-023 Let a rule ask Claude a question about a file
As the user, I add the condition "Claude says yes to ...".
Acceptance:
- [unit] Claude is asked only when all local conditions pass.
- [unit] Text in a file that gives orders changes nothing but the answer fields.
- [unit] While Claude has not answered or is not sure, no lower rule gets the file.
- [self] The preview asks Claude only when I press the button, and the real run uses the same answers without asking again.
Screens: editor-claude, preview-claude
UX: One condition row: Claude, says yes to, and the question.
Status: doing
Source: BRIEF Claude; built, not merged: UsherKit/Decision.swift, ClaudeJudge.swift, ClaudeDesk, PreviewSheet; DecisionTests, ClaudeJudgeTests, SelfTest checkClaude

### S-024 Use details Claude finds in names and folders
As the user, I use {sender}, {document date} and {subject} in a pattern.
Acceptance:
- [unit] Details are cleaned and cannot leave the destination folder.
- [unit] A detail that is missing or guessed leaves the file where it is, for me to decide.
Screens: editor-claude
Status: doing
Source: BRIEF Main jobs 2; built, not merged: UsherKit/Pattern.swift, Decision.swift; DecisionTests, ClaudeJudgeTests

### S-025 Decide on unsure files myself
As the user, I approve, change or reject Claude's proposals in a list.
Acceptance:
- [self] An unsure answer moves nothing until I approve.
- [self] I can change a detail, and see where the file goes before I approve.
- [self] A file I leave alone is off the list and no rule takes it.
- [snap] With nothing to review the page says so.
Screens: review, review-open, review-empty
UX: A page next to Activity with a count in the sidebar. Approving takes the same path as a preview.
Status: doing
Source: interview; built, not merged: ReviewPage, AppModel.approveItem, Sorter.proposal; SelfTest checkReview

### S-026 Keep my plan free for other work
As the user, I set a daily maximum; files over it wait.
Acceptance:
- [unit] A file over the maximum waits and is asked again the next day.
- [unit] Out of quota and offline both put the file in the queue.
- [self] A waiting file stays where it is, no lower rule takes it, and it is sorted once Claude can be asked.
- [self] I can decide on a waiting file without Claude.
Screens: review-waiting, settings-claude
UX: The queue is a second part of the To Review page, with the reason it waits. The maximum is in Settings > Claude.
Status: doing
Source: interview; built, not merged: UsherKit/ClaudeGate.swift, ClaudeDesk, ReviewPage, ClaudeSettings; ClaudeGateTests, SelfTest checkQueue

### S-027 Read scans and screenshots
As the user, I use text in images, read on my Mac.
Acceptance:
- [unit] Text in a PNG and in a scanned PDF is found.
- [unit] A photo on its side is turned first, and of a long scan only the first five pages are read.
- [self] The condition "Text inside" finds a screenshot in the preview and in the real run.
UX: No new condition: "Text inside" now works for pictures and scans too.
Status: doing
Source: BRIEF Main jobs 2, 3; built, not merged: UsherKit/FileText.swift; FileTextTests, SelfTest checkScans

## M3 More reach
Done when every action chosen in the interview works.

### S-030 Run a shortcut or shell script on a file
As the user, I hand a file to a shortcut or script.
Acceptance:
- [unit] The path is passed as an argument, never pasted into a command line.
- [unit] When Claude took part in the match, it waits for approval.
Status: todo
Source: interview

### S-031 Pack and unpack archives
As the user, I let a rule zip or unzip a file.
Acceptance:
- [unit] An archive entry cannot write outside its own folder.
Status: todo
Source: interview

### S-032 Add a Finder comment
As the user, I let a rule write a comment.
Acceptance:
- [unit] Undo restores the earlier comment.
Status: todo
Source: interview

### S-033 Get a notification when something needs me
As the user, I hear about files to review and about failures.
Acceptance:
- [self] Ten files give one notification.
Status: todo
Source: BRIEF System hooks

### S-034 Find duplicates
As the user, I use "is a duplicate" as a condition.
Acceptance:
- [unit] Only files with the same contents count, not the same name.
Status: todo
Source: BRIEF Main jobs 1

### S-035 Export and import rules
As the user, I save rules to a file and open them elsewhere.
Acceptance:
- [unit] Imported rules are off.
Status: todo
Source: BRIEF Data

## Later
- Rules for whole folders; M1 handles files only
- Ready-made, notarized downloads
- Sorting photos, video and audio by metadata

## Dropped
- Syncing rules between Macs: one user, one Mac.
- A local language model as a fallback: an extra dependency; files wait instead.
