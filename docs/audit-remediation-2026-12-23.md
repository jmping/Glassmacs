# December 23 audit remediation and validation handoff

> **Document ID:** DOC-AUDIT-REMEDIATION-2026-12  
> **Status:** Informational  
> **Owner:** Glassmacs maintainers  
> **Effective date:** 2026-12-23  
> **Last reviewed:** 2026-12-23  
> **Coverage:** Combined audit-fix branch, build and acceptance handoff  
> **Supersedes:** None

Original audit: [PR 171](https://github.com/jmping/Glassmacs/pull/171). Critical recovery fixes: [PR 172](https://github.com/jmping/Glassmacs/pull/172). This branch includes PR 172 and two follow-up rounds. Neither main nor integration PR 112 has been merged. All new code is implemented but runtime-unverified. Run acceptance on the actual combined build.

## R execution

One immutable UTF-8 source file per queued command is evaluated in the global R environment with visible results printed. A private wrapper publishes an atomic result file via rename. ESS still owns the process and terminal. Only a short source command crosses the terminal, and a prompt alone cannot complete queued work. Error results pause dependent work by default; Customize can disable the pause. Interrupting does not replay any remaining script statements or previously pending commands. Previously queued commands remain held until Resume. An interrupted staged job also fences new dispatch until its R result arrives. If the interruption prevents result publication, terminate and restart the affected session; do not guess from its prompt. A missing receipt remains unresolved; explicitly interrupt or terminate the session rather than marking the command successful.

Local R host only: TRAMP source files may supply text to local R, but an SSH/Mosh or remote R process needs authenticated host-local staging. Do not send local staging paths to remote hosts. Reconcile the remote R adapter in PR 112 before integrating. Source-based evaluation parses the complete submission before evaluating it; this changes the behavior of incomplete source (parse failure instead of interactive continuation) and may change behavior of code depending on interactive top-level evaluation, debugging, source references or stdin. Test these deliberately. Console typing remains ESS's ordinary interactive workflow.

## Build checklist

- Run the full ERT suite with bundled Emacs and real R/ESS, and with ESS absent. Run the Python release tests and macOS Swift tests during the normal build. Do not declare new runtime checks green until executed.
- Exercise a multiline submission containing a slow statement followed by a file write; interrupt during the slow statement, verify no later write, check held commands and resumption. Run 40 KB scripts and a line over 6 KB; inspect results, queue state, output caps, UI responsiveness.
- Print prompt-shaped output mid-script, then run another slow statement. Run error, warning, incomplete syntax and successful submissions in sequence. Confirm error pause, opt-out, explicit resume, visible values, and concurrent R consoles. Verify private staging cleanup, UTF-8, console input, graphics, help, debug and remote-target refusal.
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
