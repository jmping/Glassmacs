# Glassmacs code audit

> **Document ID:** DOC-CODE-AUDIT-2026-12  
> **Status:** Informational  
> **Owner:** Glassmacs maintainers  
> **Effective date:** 2026-12-23  
> **Last reviewed:** 2026-12-23  
> **Coverage:** Code audit of `main` at `b7f1996`, with the main findings repeated on PR #112 at `b339a7e`  
> **Supersedes:** None

## Summary

Glassmacs’ main risk is losing unsaved work: its recovery and quit code can drop edits it says it kept. The second is the R queue, which can report R as idle, and refuse to interrupt it, while R is still running. This covers `main` at commit `b7f1996` (pull request #101, November 23, 2026).

**What is in good shape:** downloads of Emacs and ESS are pinned by checksum, startup compiles no native code, files are written privately and atomically, R strings are escaped properly, and all 506 tests that could run on Linux pass.

**Where the risk is:** the recovery, quit and window-close code, and how multi-line R code is sent and tracked. The tests pass because they do not cover these cases.

**Newer work has the same problems.** Draft pull request #112 is 504 commits ahead of `main`. Its recovery file is identical, and every finding that was reproduced on `main` was run again there at `b339a7e` with the same result.

### Fix first

| Rank | Finding | Severity | Where | Already in an issue |
| --- | --- | --- | --- | --- |
| 1 | Quitting drops edits in `*scratch*` without asking, and never names edited remote files | Critical | glassmacs-recovery.el:60-71, 763-811, 919-937 | Partly, #41 covers closing windows |
| 2 | Recovery saves only the visible part of a narrowed document | Critical | glassmacs-recovery.el:255 | No |
| 3 | After a crash, the next session replaces the list of unsaved work, often before it is restored | Critical | glassmacs-recovery.el:1026-1043, 665-681 | No |
| 4 | R shows as idle and cannot be interrupted while a multi-statement script runs | High | glassmacs-sessions.el:1104, 319-342 | No |
| 5 | Interrupting R lets the rest of the submitted code run | High | glassmacs-sessions.el:1436-1452 | No |
| 6 | An interrupted write switches off all recovery for good | High | glassmacs-recovery.el:153-176 | No |
| 7 | Recovery storage fills up, then recovery stops | High | glassmacs-recovery.el:250-277 | No |
| 8 | One unsaved document over 8 MB stops recovery for every document | High | glassmacs-recovery.el:266-268, 1026-1045 | No |
| 9 | “Don’t Save” on an R Markdown document keeps the discarded text open, marked as saved | High | glassmacs-frames.el:461-510 | No |
| 10 | Run Buffer on a longer script freezes the whole app until R catches up | High | glassmacs-sessions.el:214-220 | No |

Ranks 4, 5, 10 and H8 share one cause and one fix: send submitted code to R as a file, not as typed lines.

## Critical and high findings

Three findings are critical and eight are high. All eleven were reproduced by running the project’s own code in Emacs 29.3, on both `main` and #112.

### C1. Quitting drops edits it never asks about

- **Where:** `lisp/glassmacs-recovery.el:60-71` (which buffers count), `:763-811` (quit review), `:919-937` (last safety check).
- **What goes wrong:** Quit reviews only buffers that are local and whose name does not start with `*` or a space. Edited `*scratch*` text is lost with no prompt at all. An edited remote file gets only Emacs’ generic “Modified buffers exist; exit anyway?”, with no file name and no way to save it. This also happens with Save Session State & Quit, which promises to include unsaved changes.
- **Fix:** Use one definition of “unsaved document” for closing, reviewing and quitting. `glassmacs--modified-document-buffers` in `glassmacs-frames.el:701` already includes both cases. Ask to save remote files by name, and refuse to quit when any modified file was not reviewed.

### C2. Recovery saves only the visible part of a narrowed document

- **Where:** `lisp/glassmacs-recovery.el:255`.
- **What goes wrong:** The snapshot copies from `point-min` to `point-max` without widening first. With a document narrowed to one section, a 15-character test document came back as 4 characters. After Save Session State & Quit, or a crash, unsaved edits outside that section are gone.
- **Fix:** Wrap the read in `save-restriction` and `widen`. Add a test with a narrowed buffer.

### C3. The next session replaces the list of unsaved work after a crash

- **Where:** `lisp/glassmacs-recovery.el:1026-1043` (periodic snapshot), `:665-681` (startup offer).
- **What goes wrong:** Every session writes to the same `crash.eldata`. Once a new session has a document open and has been idle for 60 seconds, it overwrites the crashed session’s list. That can happen while the restore question is still on screen, after answering No, or when an old preserved list is offered instead, because the crash list is then never mentioned. The text files stay on disk for a time, but no command lists or restores them.
- **Fix:** Give each session its own index file. Remove it on a clean quit and keep unclaimed ones until they are restored or discarded. Take no snapshots until the startup question is answered.

### H1. R looks idle, and cannot be interrupted, while a script is still running

- **Where:** `lisp/glassmacs-sessions.el:1104-1106` (completion), `:328-330` (interrupt), `:338-342` (risk check).
- **What goes wrong:** A submission counts as finished at R’s first prompt, and R prints a prompt after each statement. Three statements with a pause in the second were marked completed while R was still working. Interrupt R then answered “not running a command”, and Terminate R skipped its second warning. Output that ends in ` >  ` has the same effect.
- **Fix:** Send each submission as one unit with an end marker that R prints last, and complete the entry only when that marker arrives.

### H2. Interrupting R lets the rest of the submitted code run

- **Where:** `lisp/glassmacs-sessions.el:1436-1452`.
- **What goes wrong:** All lines of a submission are already in R’s input when Interrupt is pressed, so only the current statement stops. In the test, a later line still created a file after the interrupt. With Run Buffer that could overwrite data or delete files after someone pressed stop.
- **Fix:** The same single-unit submission as H1. An interrupt then ends the whole submission.

### H3. An interrupted write switches off all recovery for good

- **Where:** `lisp/glassmacs-recovery.el:153-166` and `:168-176`.
- **What goes wrong:** Each snapshot writes a marker file, updates the index, then deletes the marker. If Glassmacs stops in between, or the disk is full, the marker stays. From then on every snapshot and every preserving quit fails. The startup warning says only that automatic cleanup is off, and no command clears the marker.
- **Fix:** At startup, use the old and new index already stored in the marker to finish or undo the write, then delete the marker. The final rename is atomic, so this is always safe.

### H4. Recovery storage fills up and then recovery stops

- **Where:** `lisp/glassmacs-recovery.el:250-277`; limits at `:43-47` and `:522-528`.
- **What goes wrong:** Every change that is followed by an idle minute writes another full copy, and nothing removes the old ones for at least 90 days. At the 256 MB limit both crash snapshots and preserving quits fail. A 1 MB document needs about 256 snapshots to get there. The only cleanup is a command that appears in no menu.
- **Fix:** After a new index is written, delete that buffer’s older snapshots that no index refers to. Keep the last few if wanted.

### H5. One large unsaved document stops recovery for all of them

- **Where:** `lisp/glassmacs-recovery.el:266-268`, called for each buffer at `:1036-1040`.
- **What goes wrong:** One edited document over 8 MB, such as a large CSV file, raises an error that ends the whole snapshot. No index is written, so small documents are unprotected too.
- **Fix:** Handle each buffer separately, write the index for those that worked, and name the ones that did not.

### H6. “Don’t Save” on an R Markdown document keeps the discarded text

- **Where:** `lisp/glassmacs-frames.el:461-510`, and the same pattern at `:666-678`.
- **What goes wrong:** With polymode, the window shows an indirect buffer and the real document is a hidden one. Closing kills only the visible buffer and clears the modified flag that both share. The hidden document still holds the discarded edits and is now marked as saved. Opening the file again shows text that is not on disk, with nothing to say so.
- **Fix:** Resolve to the base buffer before asking, then close the base buffer together with its indirect buffers. Add a test with a chunk selected.

### H7. Run Buffer freezes the app on longer scripts

- **Where:** `lisp/glassmacs-sessions.el:214-220`.
- **What goes wrong:** Emacs waits while R reads the text, and R reads nothing during a slow statement. A 38,000-character script with a slow first line froze Emacs for 4 seconds, which was the whole length of that statement. A 15,000-character script did not. During the freeze no other window responds. The file’s own notes promise that Emacs is never blocked.
- **Fix:** The same single-unit submission as H1, sent from a temporary file.

### H8. Very long lines reach R cut off

- **Where:** `lisp/glassmacs-sessions.el:214-220`; `lisp/glassmacs-r-ui.el:538-576` routes ESS’s own commands the same way.
- **What goes wrong:** Terminal connections limit the length of one line. A 6,000-character line lost its end, so R received broken code and waited for more. The Linux limit is about 4,096 characters. macOS documents 1,024, so expect it sooner there; that was not tested.
- **Fix:** The same as H1. Until then, refuse lines over the limit with a clear message.

## Data safety: other findings

These make recovery confusing or less faithful, and each is a small fix.

| Finding | Severity | Where | Fix |
| --- | --- | --- | --- |
| Text with accents comes back garbled when the document has a non-UTF-8 coding line. Snapshots are written as UTF-8 but read back by guessing. | Medium | glassmacs-recovery.el:117, 478 | Bind `coding-system-for-read` to `utf-8-unix` when restoring |
| The preserved list is never removed after a restore, so each launch offers the old text again. | Medium | glassmacs-recovery.el:440-503 | Retire the list once its documents are open again |
| A clean session still leads to “Glassmacs has crash-recovery snapshots” at the next launch, which teaches people to answer No. | Medium | glassmacs-recovery.el:665-681, 1036-1043 | Delete the crash index on a clean quit, and offer it only when it holds unsaved text |
| Preserving quit still asks “Modified buffers exist; exit anyway?”. When Quit is chosen by mouse, Emacs 31.1 also shows a dialog whose Save All does nothing, because saving is switched off at that point. The dialog is from reading its source. | Medium | glassmacs-recovery.el:813-829 | Clear the modified flags for the final step, as the reviewed quit already does |
| A damaged `custom.el` stops startup part way: keyboard profile, toolbar and window restore never load. | Medium | glassmacs.el:42-54 | Catch the error, warn, and carry on |
| “Don’t Save” text stays in the Recovery folder for 90 days or more. | Low | glassmacs-recovery.el:763-811 | Delete the snapshots of a discarded document |
| The snapshot interval preference has no effect, because the timer starts before preferences load. | Low | glassmacs-recovery.el:1050-1057 | Start the timer after `custom.el`, or restart it when the setting changes |
| The snapshot timer switches through every tab in every window to record the layout. | Low | glassmacs-recovery.el:982-996 | Read the stored tab data instead of selecting each tab |
| Restarting Emacs through Glassmacs only quits, because the restart request is dropped. | Low | glassmacs-recovery.el:939-947 | Pass the original arguments through |

**Checked and fine:** a cancelled close keeps every buffer, recovered text opens in a new buffer and never overwrites the original, and recovery files are readable only by their owner.

## Security and privacy

No critical or high security problem was found. The repository is public, so the first row matters more than its size suggests.

| Finding | Severity | Where | Fix |
| --- | --- | --- | --- |
| A document contains a Mac home-folder path with an account name. | Low | docs/linked-presentation-candidate-triage.md:51 | Replace it with a neutral path |
| Optional packages come from MELPA, unpinned, and Emacs does not require a signature. The app asks first. | Medium | glassmacs-core.el:44-47, glassmacs-packages.el:84-130 | Prefer GNU and NonGNU ELPA through `package-archive-priorities`, and pin known versions |
| Signing applies the hardened runtime with no entitlements. Add-ons with compiled modules are then expected to fail to load in the signed app. Not tested. | Medium | scripts/sign-macos-app:31-56 | Decide whether to support them. If so, add only the library-validation entitlement; if not, say so in the docs |
| GitHub Actions are pinned by tag, not by commit, and the website workflow sets no permissions. | Low | .github/workflows/ci.yml, website.yml | Pin by commit and add `permissions: contents: read` |
| `main` has no branch protection. | Low | GitHub settings | Require the CI checks before merging |

**Checked and fine:** no keys, tokens or passwords in the tracked files or in the 910 commits behind `main` and #112; programs start without a shell; Shiny apps listen only on the local machine; remote host names are validated; recovery files refuse symbolic links.

## Correctness, R workflows and performance

Two documented features never switch on, and the rest are smaller gaps.

| Finding | Severity | Where | Fix |
| --- | --- | --- | --- |
| Move Buffer To and Show Buffer In never appear in the right-click menu. The code waits for a feature named `context-menu`, which Emacs never provides. | Medium | glassmacs-buffer-placement.el:285-287 | Add the hook directly, or after `mouse` loads |
| Preferences can still replace the open document, as issues #78 and #80 report. The rule meant to stop that never matches: it looks for `custom-mode` and the real name is `Custom-mode`. Emacs also shows the buffer before setting its mode, so the mode name alone is not enough. | Medium | glassmacs-frames.el:47-51, 84 | Match buffer names that start with \*Customize, and check for `Custom-mode` |
| R errors are recorded as completed, so code queued after a failed step still runs. The file says so, but the queue window does not. | Medium | glassmacs-sessions.el:9-12, 1104 | Report success or failure through the end marker from H1, and offer to pause on error |
| Run Shiny App uses the file on disk and does not mention unsaved edits. Rendering does ask. | Low | glassmacs-shiny.el:135-149 | Use the same save question as rendering |
| At launch from Finder, the spell checker is chosen before the shell’s PATH is imported, so the preferred one can be missed. From reading, not run. | Low | glassmacs-spelling.el:308, glassmacs.el:45 | Choose it after the import |
| With every window closed, a typed letter goes to a hidden document before its window appears. From reading, not run. | Low | macos/GlassmacsLifecycle.m:101-121 | Show the window first and drop that key |
| Checking spelling in a long document slows down sharply, because each new word is compared with a growing list. | Low | glassmacs-spelling.el:295-306 | Use a hash table |

**Checked and fine:** chunk parsing for R Markdown, Quarto and Sweave; the limits on R output and history; held commands after an interrupt; and multi-line expressions, which are not mistaken for unfinished input.

## Tests, build, release and website

The tests are broad but miss the cases above, and some release scripts are not checked at all.

| Finding | Severity | Where | Fix |
| --- | --- | --- | --- |
| `main` is a month behind the real work. Draft #112 holds 504 commits, and more pull requests are stacked on it, so problems get harder to separate the longer it waits. | Medium | Pull request #112 | Fix C1 to C3 on `main` first, then merge #112 in reviewed parts |
| A change to only the relocation, signing, plist-merge or older notarization script, the launch script, or the icon runs no build and no tests, and the pull request still shows green. | Medium | .github/workflows/ci.yml:45-55 | Match `scripts/*` and `assets/*` |
| The notarization and GUI-gate tests never run in CI. Four of them also fail on Linux, because `ditto` is not faked there. | Medium | .github/workflows/ci.yml:84-85, tests/test\_notarize\_staple.py | Run `test_*.py` in the macOS job |
| Changes to chunks, rendering, LaTeX, spelling or Shiny skip the tests that use real R. Mostly fixed in #112, except spelling. | Medium | .github/workflows/ci.yml:48-50 | Add those files to the R job’s list |
| Emacs 31.1 lacks two known Cocoa fixes, for a scroll crash and a freeze. | Medium | macos/upstream-emacs.env; issue #38 | Known. Move when a release has them |
| Public alpha downloads include Emacs without its exact matching source. | Medium | Issue #107 | Known. Resolve before the next public build |
| The website has no lock file, so each build can use different packages. Today’s install reports nine known vulnerabilities, one critical, in Astro and its dependencies. The site is static, so the exposure is mainly at build time. | Medium | website/package.json | Commit a lock file, use `npm ci`, and plan the move to a current Astro |
| The Cloudflare check fails the moment it starts, on both `main` and #112, while the same build succeeds here and in GitHub Actions. That points to the Cloudflare project settings. | Medium | Cloudflare Workers Builds | Set the root folder to `website`, as website/README.md describes |
| The release script stops with no message when no signing identity exists, because the search fails before its own error line. | Low | scripts/update-build-sign:80-83 | Add `\|\| true` to the search |
| Installing keeps old copies in Applications with the same app identity, so Finder may open an old one. | Low | scripts/update-build-sign:165-181 | Keep backups as ZIP files elsewhere |
| Only one macOS and Xcode version is built. | Low | Issue #39 | Known. Add a newer runner |

### Open Mac checks

The manual checks in `docs/macos-acceptance-checklist.md` are still open, and all 53 rows of the acceptance matrix still have a “NOT RUN” entry. Findings C1, C2, C3 and H6 deserve a row each there.

## Method and limits

The audit read all of the app’s Lisp, Swift and Objective-C, and the build and release scripts, on `main`, and ran it where Linux allowed. The repository contains no vendored code: Emacs and ESS are downloaded at build time, so everything here is Glassmacs’ own.

**Severity:** Critical means unsaved work can be lost in ordinary use. High means lost protection, code running when it should not, or an unusable app. Medium means wrong or misleading behavior with a way around it. Low is minor.

**Run here:**

- The 507 Lisp tests with real ESS, R, AUCTeX and polymode: 506 passed and 1 was skipped, as designed.
- The 42 Python tests: 38 passed, and 4 need a Mac.
- The terminal acceptance run, the R graphics test, the documentation checks and the website build: all passed.
- Extra experiments for the critical and high findings, on `main` and on #112.

**Not checked:**

- Anything that needs a Mac: the Swift tests, the app build, native dialogs, Finder, Dock, signing and notarization.
- Emacs 31.1 itself. The runs used 29.3, and the quit and mode-matching code was compared with the 31.1 source.
- The live website, which could not be reached from here, and the test and GUI-harness code, which was run but not read line by line.
- The 12,000 lines that are new in #112, and the iOS companion work, apart from repeating these findings.

The repository was only read. Nothing in it was changed.
