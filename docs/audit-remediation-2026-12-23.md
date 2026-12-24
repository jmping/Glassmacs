# December 23 audit remediation and validation handoff

> **Document ID:** DOC-AUDIT-REMEDIATION-2026-12  
> **Status:** Informational  
> **Owner:** Glassmacs maintainers  
> **Effective date:** 2026-12-23  
> **Last reviewed:** 2026-12-23  
> **Coverage:** Combined audit-fix branch, build and acceptance handoff  
> **Supersedes:** None

Original audit: [PR 171](https://github.com/jmping/Glassmacs/pull/171). Critical recovery fixes: [PR 172](https://github.com/jmping/Glassmacs/pull/172). The combined branch included PR 172 and two follow-up rounds. On December 24 it was run on Linux, repaired (see the next section), and merged to main as [PR 173](https://github.com/jmping/Glassmacs/pull/173); main was then merged into integration PR 112. Nothing has been run on a Mac. Run acceptance on the actual combined build.

## Linux verification, December 24

Run with Emacs 29.3, R 4.3 and ESS 24.1: 538 Lisp tests, 537 passed and 1 skipped by design. Without ESS, 508 passed and 30 were skipped. A live terminal session survived SIGKILL and SIGTERM and left nothing to offer after a clean quit.

The first run failed 18 of 532 tests and found these defects, now fixed with tests:

- Every recovery write ended in an error, because the lock was released with a function that takes no argument. No snapshot could be written and a preserving quit always stopped.
- A write lock left by a crashed session blocks later writes if the computer's name changed. Locks older than a minute are now removed.
- A transaction record that cannot be settled stopped recovery for good. Startup now sets it aside, unless a running session owns it.
- Leaving `browser()` published no result, so the queue waited until R was restarted. The result is now recorded however evaluation ends, and Resume asks when R never confirmed.
- Errors lost their call, `traceback()` and `options(error=)`, and `.Last.value` was lost. Submitted code now behaves like typed code.
- R over SSH, in a remote directory or started from a shell was refused or left waiting. It gets typed code again, as before.
- After Interrupt, output stayed hidden when it had been suppressed.
- One document over the size limit raised the same warning every idle minute. It now warns once.

## R execution

One immutable UTF-8 source file per queued command is evaluated in the global R environment with visible results printed. A private wrapper publishes an atomic result file via rename. ESS still owns the process and terminal. Only a short source command crosses the terminal, and a prompt alone cannot complete queued work. Error results pause dependent work by default; Customize can disable the pause. Interrupting does not replay any remaining script statements or previously pending commands. Previously queued commands remain held until Resume. An interrupted staged job also fences new dispatch until its R result arrives. If the interruption prevents result publication, Resume Queue asks whether R's prompt has returned. A missing receipt remains unresolved; explicitly interrupt or terminate the session rather than marking the command successful.

Staging is for R on this computer only, recognized by its program name. Any other R process, including a custom launcher that may enter a container, gets the code typed into its console: there, completion still only means that R returned to its prompt, and an interrupt does not stop later lines. Do not send local staging paths to remote hosts. A session that PR 112 registers as remote also gets typed code, even if its console directory later looks local. Source-based evaluation parses the complete submission before evaluating it; this changes the behavior of incomplete source (parse failure instead of interactive continuation) and may change behavior of code depending on interactive top-level evaluation, debugging, source references or stdin. Test these deliberately. Console typing remains ESS's ordinary interactive workflow.

## Build checklist

- Run the full ERT suite with bundled Emacs and real R/ESS, and with ESS absent. Run the Python release tests and macOS Swift tests during the normal build. Do not declare new runtime checks green until executed.
- Exercise a multiline submission containing a slow statement followed by a file write; interrupt during the slow statement, verify no later write, check held commands and resumption. Run 40 KB scripts and a line over 6 KB; inspect results, queue state, output caps, UI responsiveness.
- Print prompt-shaped output mid-script, then run another slow statement. Run error, warning, incomplete syntax and successful submissions in sequence. Confirm error pause, opt-out, explicit resume, visible values, and concurrent R consoles. Verify private staging cleanup, UTF-8, console input, graphics, help, debug and a remote R session.
- Kill Emacs during recovery publication; launch twice. Review unrelated crash indexes, oversized unsaved data, rotation under storage limits, UTF-8 with a legacy coding cookie, indirect R Markdown chunk close and shared sibling views. Confirm quit/cancel/restart and explicit discard from Command-Q, Dock, and logout. Discard removes only unreferenced snapshots for the discarded document; other preserved indexes remain authoritative.
- Verify tab snapshots without tab switching when saved window state is available; older tab implementations fall back to selection and restoration. Verify title/menu/Preferences, interrupted startup, Shiny save confirmation and spelling after shell PATH.
- Close all windows and type a plain key; confirm the first keystroke is consumed and a frame appears. Verify Command shortcuts. Exercise updater with no signing identity and replacing an installed copy; verify ZIP backup and rollback on failed installation.
- Review the new CI path filters and pinned action refs during later CI use. No GitHub Actions run was requested for these changes.

## Remaining audit items and external gates

- Exact upstream Emacs source materials remain a publication gate ([issue 107](https://github.com/jmping/Glassmacs/issues/107)); upstream Cocoa patches await a compatible release ([issue 38](https://github.com/jmping/Glassmacs/issues/38)). Keep Emacs upstream.
- Keep hardened runtime and library validation enabled for this candidate. Third-party compiled dynamic modules are not promised to load unless compatible with the signed process; verify support before documenting it as available. Do not broadly relax signing.
- Optional package archive priority now prefers GNU/NonGNU. Full version pinning and signature policy need an actual dependency compatibility matrix; do not claim packages are reproducibly pinned.
- Website lockfile generation requires npm registry access. The offline attempt could not resolve Astro, so no lockfile was manufactured. Generate and review a real lockfile, migrate to npm ci, audit resolved dependencies, and verify the Cloudflare root directory is website. Cloudflare settings and branch protection are repository/account operations outside the code change.
- Additional macOS/Xcode runner coverage and physical Mac acceptance remain open. No build, notarization, publication, branch-protection change or main merge was undertaken.
