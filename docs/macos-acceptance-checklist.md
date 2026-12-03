# macOS manual acceptance checklist

> **Document ID:** DOC-MAC-CHECKLIST  
> **Status:** Canonical  
> **Owner:** Glassmacs maintainers  
> **Effective date:** 2026-10-29  
> **Last reviewed:** 2026-12-03  
> **Coverage:** Layer D checks that need a person, a physical Mac or a clean machine  
> **Supersedes:** None

<!-- Generated from acceptance/matrix.toml by scripts/acceptance-matrix render; edit the matrix, not this file. -->



Run these on the build being released, not on an earlier one. Record each result as a dated line in the `clean_machine` field of the check in `acceptance/matrix.toml` (for example `2026-11-02 pass, macOS 15.1 arm64, build 1a2b3c4`), then run `scripts/acceptance-matrix render`. Until then every check here is **NOT RUN**.

Before starting: install the app in /Applications on the Mac under test, and run `M-x glassmacs-self-check` there; it should report no FAIL lines.
## DIST-001

**Bundled native libraries resolve inside the app** (P0). Result: **NOT RUN**

- [ ] On a Mac without Homebrew, Nix or Xcode, launch the app and open an .R file; Console.app shows no dyld errors.

## DIST-002

**Apple Silicon and Intel architectures** (P0). Result: **NOT RUN**

- [ ] Launch the same build on an Intel Mac and on Apple Silicon without Rosetta; open, edit and save a file on each.

## DIST-005

**Builds with the supported Xcode and macOS versions** (P0). Result: **NOT RUN**

- [ ] Build with scripts/build-macos-app on the newest macOS and Xcode release (Tahoe) and on macOS 13 with its Xcode; record versions.

## LAUNCH-001

**Packaged app launches from LaunchServices in a clean home** (P0). Result: **NOT RUN**

- [ ] On a fresh user account, copy the app to /Applications, open it from Finder, and confirm one Dock icon and one window.

## LIFE-001

**Closing the last window keeps the app running; the Dock reopens it** (P0). Result: **NOT RUN**

- [ ] Click the red close button of the last window: Glassmacs stays in the Dock and menu bar.
- [ ] Click the Dock icon: the window returns, with no new buffers.

## LIFE-002

**Menus and shortcuts work with no window open** (P0). Result: **NOT RUN**

- [ ] With every window closed, choose File > New Document from the menu bar and press Command-N: each opens a visible Untitled document.

## FINDER-001

**Opening a file from Finder with no window shows it** (P0). Result: **NOT RUN**

- [ ] Close all windows, then double-click an .R file in Finder whose default app is Glassmacs: it appears in a visible window.

## CLIENT-001

**emacsclient and server opens use the right window** (P2). Result: **NOT RUN**

- [ ] Only if you enable server-start: run the bundled emacsclient -n FILE and confirm the file opens in a visible Glassmacs window.

## MENU-002

**Menu presentation: shortcuts, About and Preferences items** (P1). Result: **NOT RUN**

- [ ] Open each menu: shortcuts shown match what the keys do (Command-N, Command-W, Command-S).
- [ ] Glassmacs > About and Glassmacs > Settings… open the right windows.

## MODE-001

**Mode menus with ESS, polymode and TRAMP do not break** (P2). Result: **NOT RUN**

- [ ] Open a remote file over SSH (TRAMP) and open each menu while it is current.

## PREF-003

**Safe local variables and upgrades keep the user's choices** (P1). Result: **NOT RUN**

- [ ] Replace the installed app with a newer build: preferences, recent files and workspace remain.
- [ ] Go back to the older build with the newer home: it starts and keeps editing working.

## SPELL-002

**Interactive spelling suggestions** (P1). Result: **NOT RUN**

- [ ] With hunspell or enchant installed, run M-x ispell-word on a misspelling: a menu of suggestions appears and choosing one replaces only that word.

## SPELL-003

**Native spelling never corrects or substitutes** (P0). Result: **NOT RUN**

- [ ] With enchant using AppleSpell and macOS text replacements enabled (System Settings > Keyboard > Text Replacements), type a replacement shortcut, "quotes" and -- in an .R file and a .Rmd file: nothing changes.

## NATIVE-001

**Bundled native code loads without a compiler; no user cache** (P1). Result: **NOT RUN**

- [ ] On a Mac without Xcode command-line tools, launch the app and install the optional packages: no compiler prompt appears and packages work.

## DIALOG-001

**Open and recent-file dialogs do not hang** (P1). Result: **NOT RUN**

- [ ] Choose File > Open… from the menu ten times in a row, cancelling and choosing files alternately: the panel always appears and Glassmacs stays responsive.
- [ ] Open a file from File > Open Recent while another app changes it.

## FULL-001

**Closing full-screen windows** (P1). Result: **NOT RUN**

- [ ] Make a window full screen with the green button, press Command-W on a saved document, then reopen from the Dock.
- [ ] Repeat with two windows, one full screen.

## CLOSE-002

**Quitting with unsaved documents asks first** (P0). Result: **NOT RUN**

- [ ] With two modified documents, verify the native checkbox starts unchecked for each prompt and after cancel or failed save; test Save, Don't Save and Cancel scope.
- [ ] Choose Quit from the Dock icon's menu and log out of macOS with unsaved documents: both must use the same safeguards.

## RESTORE-001

**Workspace restore reopens files once and starts no processes** (P1). Result: **NOT RUN**

- [ ] With restore on, quit from the Dock menu with two windows; relaunch: both return once.
- [ ] Disconnect an external display, relaunch: windows open on the remaining display.

## TEXT-001

**Typed text stays literal in code, consoles and mixed documents** (P0). Result: **NOT RUN**

- [ ] With macOS 'Use smart quotes and dashes' and text replacements on, type "quotes", -- and a replacement shortcut into an .R file, an R console and a .Rmd chunk: text stays as typed.

## KEY-001

**International keyboards, input methods and Option keys** (P1). Result: **NOT RUN**

- [ ] With German and French layouts, type @, {, [ and é with Option; with Japanese or Chinese input, compose and commit text in a document and the minibuffer.

## KEY-003

**Glassmacs menu shortcuts follow active keymaps** (P2). Result: **NOT RUN**

- [ ] On macOS, switch Hybrid / Traditional profiles and change among an R source buffer, ESS console and ordinary text buffer; open Glassmacs menus and verify each Glassmacs-owned shortcut matches the active binding, updates on the next menu invocation, and disappears when unbound. Confirm Cocoa-owned and upstream menu items retain their behavior.

## ASSOC-002

**Documents open by type through LaunchServices** (P1). Result: **NOT RUN**

- [ ] Choose Glassmacs as the default app for .R and .Rmd in Finder's Get Info, then double-click files of both types.

## MIX-GUI-001

**Mixed documents in the app: document menu and Command shortcuts** (P1). Result: **NOT RUN**

- [ ] With R, ESS and poly-R installed, open an .Rmd, press Command-Shift-Return in a chunk and Command-Option-K: the chunk runs in the R console and the rendered HTML opens in the browser.

## MIX-002

**Rendering and Shiny previews open their output** (P1). Result: **NOT RUN**

- [ ] Render an .Rmd and an .Rnw: the HTML opens in the default browser and the PDF in Skim or Preview.
- [ ] Run a Shiny app: the browser opens on the app once it is ready.

## R-001

**ESS, R and Quarto run from the app** (P1). Result: **NOT RUN**

- [ ] With CRAN R installed, start R from the R menu, evaluate plot(cars): a Quartz window shows the plot and editing focus returns to the document.

## RCONSOLE-001

**ESS consoles preserve configured frame and tab placement** (P0). Result: **NOT RUN**

- [ ] On the packaged macOS app with R and ESS, select separate-window placement, open one R source file, and start two R sessions. Confirm the source frame stays intact, each console has its own native window, both processes remain live, and distinct commands reach the intended process. Switch sessions repeatedly and confirm the same windows are reused. Repeat with new-tab placement, then test explicit split-below placement.

## RQUEUE-001

**R session state, queue controls and lifecycle dialogs are visible and agree** (P0). Result: **NOT RUN**

- [ ] On the packaged app with R and ESS, start a console and pause its queue. With focus in a plain document, an R console and the queue inspector in turn, confirm exactly one R menu is shown and R > Resume Queue resumes. In the console, confirm the Signals menu still has comint's entries and also lists Show R Queue, Resume Queue, Pause Queue and Clear Queue and Resume. Click the Queue toolbar button; reorder, remove and resume commands there. Send an incomplete expression from a source file, confirm the pause explanation, and resume with Cancel Incomplete Input. Close the console with Command-W and with the red button: confirm the native Keep R Running / Cancel / Terminate R alert, the extra confirmation while a command runs, and that Keep R Running leaves the session listed. Quit with a live session: confirm the native Save Session State & Quit / Quit Without Saving Session State / Cancel alert, then relaunch and confirm documents and windows reopen only after Save Session State and no R console is restarted.

## SYNC-001

**Skim SyncTeX forward and inverse search** (P2). Result: **NOT RUN**

- [ ] With MacTeX and Skim, compile a .tex file, press C-c C-v: Skim shows the line; Command-Shift-click in Skim: Glassmacs shows the source line.

## DISPLAY-001

**Multiple displays, Spaces, Stage Manager and scaling** (P2). Result: **NOT RUN**

- [ ] Move a window between a Retina and a non-Retina display, between Spaces, and in and out of Stage Manager: text stays sharp and the window keeps focus.

## APPEAR-001

**Light and dark appearance changes** (P2). Result: **NOT RUN**

- [ ] With manual policy, change macOS Light/Dark and verify Glassmacs retains the selected Emacs theme; with system policy opt-in, verify Glassmacs light/dark changes in a live Cocoa frame.
- [ ] Use a third-party Emacs theme, two graphical frames, a non-English keyboard and an alternate display; verify no automatic theme replacement, text mutation, focus loss or redraw problems.
- [ ] Disable system following and restart: timer stops and user-selected preferences persist.

## SEC-001

**Developer ID signing, notarization and Gatekeeper** (P0). Result: **NOT RUN**

- [ ] Sign and notarize with scripts/sign-macos-app and scripts/notarize-macos-app; on another Mac, download the archive with a browser and open it: Gatekeeper allows it without warnings.

## PERM-001

**No privacy permission prompts at launch** (P2). Result: **NOT RUN**

- [ ] On a fresh account, launch the app and open a file in Documents: only the standard folder-access prompt for Documents appears, once.

## UPSTREAM-001

**NS scroll crash fixed after Emacs 31.1 (bug#81585)** (P1). Result: **NOT RUN**

- [ ] When updating the Emacs pin, confirm the new release contains upstream commit b59a6ea35 (git merge-base --is-ancestor b59a6ea35 TAG).
- [ ] Until then, report any crash in ns_scroll_run or copyRect:to: from Console's crash reports against this check.

## UPSTREAM-002

**NS freeze from events sent to a closed window, fixed after Emacs 31.1 (bug#72496)** (P1). Result: **NOT RUN**

- [ ] When updating the Emacs pin, confirm the new release contains upstream commit ef448d2ca.
- [ ] Close and reopen windows repeatedly (Command-W, Dock click, full screen) for a few minutes: Glassmacs never stops responding.

## SHARE-001

**Explicit macOS Share keeps selected text and saved files in scope** (P1). Result: **NOT RUN**

- [ ] From packaged Cocoa Glassmacs, select a small Unicode region, choose File > Share > Share Selected Text, and confirm the native picker shows only that selection; cancel without sharing.
- [ ] Share an unchanged saved local file and confirm the picker receives the correct file URL.
- [ ] Try dirty, unsaved, remote, symlink and missing documents: they must refuse without saving, exporting, probing remote hosts or sharing.
- [ ] Verify a second invocation, dismissal, no selection payload in argv or diagnostics, and correct menu capability/enablement.

## SPELL-004

**Native spelling and text substitutions do not modify commands or source** (P0). Result: **NOT RUN**

- [ ] Type, paste and complete misspelled R commands and symbols, Emacs Lisp, minibuffer commands, shell/ESS input and Quarto/Sweave code; verify exact literal text, including smart quotes and punctuation.
- [ ] Check that spell suggestions, prose highlighting and contextual spelling never rewrite text without explicit selection, create abbrevs or override completion bindings.
- [ ] Exercise real macOS spell-check, text replacement, keyboard profiles and undo on a physical Mac.

## FILEMOVE-001

**Rename or move a saved local document without losing data** (P0). Result: **NOT RUN**

- [ ] Using two Emacs windows on the same saved .R file, rename it in its current directory and verify the buffer identity, file state, frame presentation and recentf entry remain valid.
- [ ] Move an unchanged saved file within one volume and between different volumes (including a removable volume), then edit/save and reopen in Finder; verify exactly one canonical file and no document loss.
- [ ] Attempt destination conflicts, symlink aliases, external file replacement, modified source buffers, cross-volume error and filesystem-denied moves: reject safely without overwriting or losing source data.
- [ ] If any operation reports a failed rollback or uncertain state, preserve files and report exact original/destination paths without performing a second automatic move.

## DROP-001

**Native Finder file drop keeps literal paths and existing Cocoa ownership** (P1). Result: **NOT RUN**

- [ ] Drop two local files with Unicode and spaces in the names onto a packaged Glassmacs Cocoa frame; verify expected files open once, with unchanged existing buffers and exact file identity.
- [ ] Drop text into prose, R, ESS and minibuffer contexts while macOS smart punctuation and substitutions are enabled: source and commands remain literal and no unrequested editing occurs.
- [ ] Exercise drag cancellation, missing files, multiple native windows and document-in-progress restoration; verify no duplicate windows, remote connections or unintended changes.

## QL-001

**Saved local documents use macOS Quick Look without changing Emacs** (P1). Result: **NOT RUN**

- [ ] On a physical Mac open a saved PDF and .qmd file from File > Quick Look Saved Document; confirm only the saved on-disk file is previewed, with no changes to the Emacs buffer.
- [ ] Cancel and reopen Quick Look; focus and window count must recover, including multiple Emacs frames.
- [ ] Attempt unsaved, dirty, stale-on-disk and TRAMP documents: they must refuse without saving, rendering, launching a viewer or probing a remote host.

## OPENWITH-001

**Open With launches only an explicitly selected local macOS application** (P1). Result: **NOT RUN**

- [ ] Use File > Open With Application to select an installed .app (for example Preview) for a saved local file, and confirm the selected app opens exactly that file.
- [ ] Cancel the file-selection prompt and confirm no application launches or document changes occur.
- [ ] Try a dirty file, remote file, stale file, symlink .app and missing application: no unintended executable starts.

## SERVICES-001

**System Services use upstream GNU Emacs without a duplicate provider** (P1). Result: **NOT RUN**

- [ ] Verify the macOS application menu > Services is present and About macOS Services lists available upstream commands without creating a second provider.
- [ ] Select distinctive Unicode text in R and prose buffers and use one harmless installed system service; confirm the intended selection reaches only the user-selected service.
- [ ] Inspect Services enablement, keyboard operation, cancellation and undo without automatic sharing or command substitutions; disable a service and verify the menu responds correctly.

## A11Y-NATIVE-001

**VoiceOver and native dialog focus for Share, Finder, Quick Look, Print and Services** (P1). Result: **NOT RUN**

- [ ] With VoiceOver enabled, traverse File/Edit/Glassmacs/application Services menus and verify meaningful item labels, enabled states and keyboard navigation.
- [ ] Open and cancel Share, Print/PDF, Quick Look and Open With on saved local files; verify focus returns to the source Emacs buffer, text selection and typed source remain unchanged.
- [ ] Repeat with multiple windows, a non-English keyboard layout, dark mode and system text replacements enabled; confirm there is no accessibility permission prompt at launch.
