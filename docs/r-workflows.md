# R and reproducible-document workflows

> **Document ID:** DOC-R-WORKFLOWS  
> **Status:** Canonical  
> **Owner:** Glassmacs maintainers  
> **Effective date:** 2026-10-19  
> **Last reviewed:** 2026-11-06  
> **Coverage:** Current and explicitly proposed R and research document workflows  
> **Supersedes:** None

> **Verification note (2026-11-06):** This document describes its subject area, not a current PR integration queue. For implementation and acceptance evidence consult the [acceptance matrix](acceptance-matrix.md); native macOS GUI acceptance is local, not a GitHub CI gate. Historical milestones and dated claims below should not be interpreted as current release certification.


## Unicode, special characters and file encodings (development candidate)

Glassmacs now has a draft nonmutating character-review layer for editable
text and code buffers. Review flags truly invisible characters, nonstandard
spaces, text that cannot be represented in the buffer's selected file encoding,
and a small, conservative set of typographic R operators and mixed-script
confusables. Ordinary accented names, non-Latin text and typographic prose in
UTF-8 buffers are **not** errors. Review is on by default where applicable
and can be disabled per buffer with `M-x glassmacs-characters-mode`;
`glassmacs-characters-auto-review` controls the default.

The native **Edit → Character Tools** menu offers **Review Special
Characters**, **Inspect Character**, **Replace with Plain Text**, **Convert
Selection to Plain Text**, **Make Selection Compatible with Encoding**, and
**Normalize Selection to Unicode NFC**. The R context menu also exposes
character inspection and a per-character replacement. Conversion is always
explicit, previewed in a separate buffer, requires confirmation, and is
undoable. Characters without a reliable replacement are preserved. File
encoding compatibility is checked against the selected target coding system,
not an arbitrary ASCII-only rule. Bulk review is bounded for responsiveness.

These are development-branch capabilities, not a claim of signed-app or
physical Mac acceptance. The separate R semantic identifier analysis remains
gated by execution provenance and has not been enabled by this work.

## ESS and R

### Finding workflows and preferences

The **Workflows** menu brings together categorized **Preferences**, the
**R Session Manager**, saved SSH connections, research-job views and
diagnostics. macOS's usual application **Preferences** item opens the same
preferences browser. Edit common settings directly and use each row's **Save**
button; **Reload settings** refreshes the form, asking before discarding
unsaved edits. Advanced categories open the ordinary Emacs Customize editor,
and a link opens the complete Customize interface. Existing Emacs menus and
keyboard bindings remain available.

The session manager shows live session IDs, queue state and optional labels.
Each session has in-window controls and a **Session** menu to open its exact
console or queue, rename it, or terminate it with confirmation. The manager
shows the originating document's host, directory and explicit R target, and
each console's Emacs host and directory; the latter is not an R `getwd()`
query. Open the manager from a source document to explicitly link that document
to a session. Linking does not submit commands. In an R source buffer, **New R
Console and Link This Document** starts a new console and links it; switching
consoles does not change the link.

### Saved remote connections

Use **Workflows → Remote Connections → Saved Connections** to add named SSH
aliases and favorite absolute remote folders in an editable form. Entries are stored in the
Glassmacs Customize file, not in SSH configuration, and contain no password.
Opening the manager or editing an entry does not connect. **Open folder** or
**Shell** explicitly connects through the existing TRAMP SSH helpers, so SSH
configuration, host-key checks and authentication continue to apply. Mosh is
an optional separate terminal action. These helpers do not themselves start
remote R or durable jobs; the separate experimental R menu actions below do.
Remote rendering and remote Shiny are not supported.

Research jobs are experimental, opt-in and limited to the current Emacs
session. Remembered build outputs are separately opt-in local path records,
not durable jobs; neither feature implies remote execution. Rendering, Shiny,
graphics and spelling still require their respective local tools or packages.

Install ESS with **Glassmacs → Install R & Document Packages…** in the app,
or `./scripts/bootstrap` from a source checkout; both run
`glassmacs-install-optional-packages`. `.R` and `.r` files use ESS's
`R-mode` when available and fall back to fundamental mode otherwise; in that
case Glassmacs offers, once per session, to install the packages, and the open
file switches to ESS after installation. When the app is started from Finder
or the Dock, R and Rscript are found through the shell environment import
described in the [macOS application guide](macos-launcher.md). Start a
session with `M-x glassmacs-r-start` (or the usual `M-x R`). ESS's existing
`C-c C-c` and `C-c C-r` bindings are preserved. Glassmacs also exposes
`glassmacs-r-send-line`, `glassmacs-r-send-region`,
`glassmacs-r-send-function`, and `glassmacs-r-send-buffer`.

Set `glassmacs-r-executable` in `~/.config/glassmacs/custom.el` to override
ESS's `inferior-ess-r-program` setting. Saving a change affects future R
starts even if ESS is already loaded; running sessions are unchanged.
Clearing it restores ESS's previous setting, normally `R` on PATH, without
overwriting an independent ESS change. No platform-specific R path is assumed.
SSH-hosted ESS sessions instead use `glassmacs-remote-r-executable`, defaulting
to `R` on the remote PATH; customize it in Preferences → Remote connections
and R if the remote host needs a specific command or path. ESS provides
completion, help, syntax highlighting, and project-aware session behavior.

### R console window placement

Customize `glassmacs-r-console-placement` to choose **Separate macOS window**
(`separate-window`), **New tab** (`new-tab`), **Split below**, **Split right**,
or **Current window**. On graphical macOS, separate-window is the default.
ESS first creates and displays its inferior buffer as part of `M-x R`; after
ESS finishes startup, Glassmacs routes that buffer through the shared buffer
placement layer. This preserves the source view and moves an ESS-created split
when needed. Selecting an already visible session focuses its existing
console, so switching sessions does not create duplicate windows.

**Closing a console.** Command-W or the red close button on the last view of
a live R console opens a native alert: **Keep R Running** closes only the
window (reopen it with R > Show R Console), **Terminate R** ends the process,
and **Cancel** changes nothing. Terminating a session that is running a
command or has queued work asks once more. The R process is ended only after
the whole close succeeds, so cancelling a later unsaved-document question
leaves R running. Closing a source document never asks about R. Set
`glassmacs-confirm-console-window-close` to nil to always keep R running.

**Quitting with R running.** If any R session is live, quitting first asks
natively: **Save Session State & Quit** preserves open documents (including
unsaved changes) and windows so the next start reopens them, even when
reopening windows is otherwise off; **Quit Without Saving Session State**
asks about each unsaved document and does not reopen this session's windows;
**Cancel** returns to Glassmacs. Either way the R processes end: session
state is documents and windows, not R workspaces, and no R console is
restarted. Save objects you need (for example with `save.image()`) first.

**Local macOS acceptance procedure:** with the packaged app and ESS/R
available, select separate-window placement, open an `.R` source file, then
start two sessions from that source. Confirm that the source frame remains
unchanged and each console appears in its own native window. Evaluate a distinct
marker command in each session, check the corresponding console output, switch
between sessions twice, and verify both original console windows remain. Repeat
using `new-tab`; confirm both consoles are independently reachable from tabs
without changing session targets. Also try `split-below` explicitly. ERT
verifies placement decisions and buffer/process reuse, but it cannot establish
native Cocoa window behavior; record the actual GUI result in the
[acceptance matrix](acceptance-matrix.md).

### R Help window safety (Alpha)

On graphical macOS, **R Help…** opens ESS R documentation in a separate
native frame instead of replacing the active R source document. The
display rule applies to ESS R help buffers, not ordinary Emacs help,
source files, or R consoles. This does not kill, save, or clear the source
buffer. To opt out, customize `glassmacs-r-help-separate-frame` to nil
and restart Glassmacs; ordinary ESS help display behavior is restored.

**Packaged macOS acceptance (still required):** modify an R file without
saving, invoke **R Help…**, and confirm the source stays visible and
modified in its original frame. Close the help frame, return to the
source, then close the source using Command-W and the native red close
button in separate runs; confirm the Save / Don't Save / Cancel
safeguard remains active and Cancel preserves the source. Repeat with
a visible R console. Automated Emacs batch tests verify routing only,
not Cocoa focus or native close-button behavior.

### Native ESS/R graphics controls (Alpha, GUI verification outstanding)

Glassmacs retains R's native graphics devices rather than replacing them
with an Emacs plot viewer. Regular R commands such as `plot(cars)` and
`ggplot2` (if installed) continue to use the device managed by **R itself**.
There is no graphics initialization at startup, no background process, and
no forced XQuartz dependency. R graphics capability and actual Quartz window
behavior are properties of the locally installed R build and macOS.

The **R** menus in both R source and R console buffers now provide:

- **Plot Cars (Graphics Test):** send `plot(cars)` to the selected local ESS
  session for an opt-in visual smoke test.
- **Open Graphics Device…:** open a device only when explicitly requested;
  `glassmacs-r-graphics-device` defaults to `auto` (R's ordinary device
  behavior). Set it to `quartz` to request native Quartz on macOS.
  Use `C-u M-x glassmacs-r-graphics-open-device` to select `auto`,
  `quartz` or the explicit `x11` fallback once.
- **List Graphics Devices:** print `dev.list()` in the ESS console.
- **Select Graphics Device…:** select an existing device by its R device
  number, without creating a new graphics window.
- **Close Current Graphics Device:** call `dev.off()` if an active R device
  exists; no effect if only the null device is present.

These actions are submitted through Glassmacs's per-session R execution
queue. They retain the source buffer's explicit target and the exact ESS
process incarnation. An absent, terminated, ambiguous, or remote session
is rejected rather than silently switching to another R process. Remote
graphics are deliberately outside the Alpha scope. The commands do not
change Emacs window focus explicitly; the native Quartz window manager may
still activate a graphics window according to the installed R build.

**Three-step native macOS acceptance test (not satisfied by Linux CI):**
1. In an R source file, start a local R session and run `plot(cars)`
   through the R menu or ordinary ESS execution. Confirm a native Quartz
   graphics window appears and source editing remains usable.
2. If `ggplot2` is installed, execute
   `print(ggplot2::ggplot(cars, ggplot2::aes(speed, dist)) +
   ggplot2::geom_point())` in that same session. Confirm it appears on
   the expected device. Without `ggplot2`, skip this check.
3. Run **List Graphics Devices**, then **Select Graphics Device…** and
   **Close Current Graphics Device**; reopen it explicitly with
   `glassmacs-r-graphics-open-device` (Quartz on a capable macOS R build).
   Verify that returning to the R source file remains possible and that
   closing a plot does not terminate ESS.

If the native device is unavailable, query `capabilities("aqua")` in R
and verify you are using a framework R build that supports Quartz.
`capabilities("X11")` plus a working XQuartz server is an **opt-in
fallback**, not an automatic choice. R may report device-level errors in
the ESS console; an R-level error is not the same as an Emacs process or
GUI crash. For local diagnostic information use
`M-x glassmacs-diagnostics`. Native Cocoa plotting, focus behavior, and
multiple-device lifecycle remain unverified until the acceptance test
runs on the built app.


### Starting an SSH-hosted ESS R session (experimental)

The **R > New Remote R Console…** action (or
`M-x glassmacs-r-start-remote-session`) explicitly prompts for a configured
OpenSSH host alias and an **absolute directory on that host**. It delegates
process creation to ESS from a TRAMP SSH directory and then registers the
result in the normal R session registry and FIFO queue. A source-buffer
variant links the new console to the originating R document.

The launch is opt-in: opening local R is unchanged. Source documents on a
different remote host still need explicit cross-location approval before
submitting code. Glassmacs does not synthesize remote shell commands, disable
SSH host verification, automatically replay commands, or claim that an R
process survives disconnection. Failed SSH/ESS launches report an error and
do not modify source targets.

**Verification limits:** automated tests mock the startup boundary and check
TRAMP identity and failure handling. A genuine SSH host with R and compatible
ESS/TRAMP startup behavior is required to establish real interactive remote R
functionality; no such integration result has yet been obtained. The
verification of console context alone cannot prove which binary is executing
until the host's R prompt and execution are exercised end-to-end.

### Remote R graphics artifacts and local retrieval (experimental)

The remote artifact viewer is opt-in, uses TRAMP/OpenSSH and **does not**
require X11 forwarding. Choose **R > Preview Remote Artifact…**, enter the
configured SSH alias, project root and a project-relative PNG/JPEG/SVG/PDF
(or HTML/text/CSV) path. Glassmacs verifies that the path remains within
the remote project root even after resolving symlinks, that it is a regular
file, and that it does not exceed the configured `glassmacs-r-artifacts-max-bytes`
(default: 64 MiB). The Emacs viewer opens the selected remote file read-only.
**R > Download Remote Artifact…** copies the same bounded artifact to an
explicit **local** destination without replacing an existing file.

**R > Preview Artifact from R Session…** resolves the currently selected
remote ESS console, verifies that its current TRAMP location still matches
its registered remote identity, and associates the preview with that
session ID. **R > R Artifact History…** shows explicitly accessed artifacts
and their recorded locations. It is in-memory navigation/provenance only,
not automatic plot-device capture. Base graphics and ggplot2 may write
files using standard R calls such as `png("plots/result.png")` or
`pdf("plots/result.pdf")` followed by `dev.off()`; Glassmacs does not
silently change the R graphics device. The user is responsible for selecting
a relative path to an existing result.

A durable `Rscript` job may produce files in its designated working
directory and the same viewer can retrieve them. Transfers are explicit
and bounded. Automated tests cover unsafe paths, oversized files, symlink
escape, host/session identity and accidental overwrites; **no real remote
R plot or Cocoa image/PDF preview has yet been verified**.

### Durable remote Rscript jobs (experimental)

A durable job is **not** an ESS R console. Choose **R > Submit Durable Remote
Rscript Job…**, specify an SSH alias, a remote working directory, and a
source `.R` file. Glassmacs copies the script into a private per-job
directory under `.glassmacs-jobs/<job-id>/` and explicitly launches
`Rscript --vanilla` through a detached remote driver. The driver writes
`stdout.log`, `stderr.log`, `pid`, and a textual `status` marker.
This is an opt-in server-side process and never uses the interactive R
queue or automatically replays any source command.

The remote launcher runs the copied script with its working directory set to
the remote project directory supplied during submission, rather than the
private metadata folder. Source files are not executed through ESS.

Glassmacs stores a private local metadata index at
`user-emacs-directory/r-jobs.json`, with mode 0600. It records job IDs,
SSH aliases, remote working directories, and last observed states, but not
R source, credentials, or output. **R > Durable Remote R Jobs…** can
therefore list jobs from prior Glassmacs launches. Choose **R > Refresh
Durable Job Status…** to query server-side markers explicitly; status is
not polled continuously, and a stale `running` marker cannot prove the
server process remains alive. **R > Inspect Remote Job ID…** works even
when a job is absent from the local index. **R > Open Remote Job Log…**
opens the stdout or stderr log through TRAMP.

**R > Request Remote Job Cancellation…** creates a server-side
`cancel-request` marker after confirmation. The detached driver polls for
this marker and signals its own child Rscript process. Glassmacs never
runs a guessed remote `kill <PID>` against an independently reused PID.
Cancellation is best effort and must be verified via the final status;
it does not guarantee termination of child processes spawned by R itself.

**Limits and safety:** A lost connection during submission can leave the
outcome uncertain. Do not blindly resubmit; inspect the remote job directory
first. A missing status marker is unknown, not proof that a computation
failed. No scheduler integration, guaranteed process survival across server
reboots, reliable cancellation of subprocess trees, or GUI-tested macOS
lifecycle is claimed.
An opt-in real SSH/Rscript integration test is required before beta release.

### Remote ESS disconnection and manual recovery (experimental)

The R session registry distinguishes a remote ESS transport loss from an
ordinary local R termination. A dead remote ESS process is marked
**disconnected**, and its associated location remains visible. A command
in flight is **uncertain** because it may have executed on the remote host;
unsent queue entries become **orphaned**. Neither is automatically replayed.
This does not assume that remote R itself exited: the server process may
still exist, but the prior ESS connection is not safely attachable.

Use **R > Disconnected R Sessions…** or
`M-x glassmacs-r-list-disconnected-sessions` to inspect the retained records.
Starting another remote console creates a **new session incarnation**;
Glassmacs never associates it with the previous command queue or silently
resumes source targets. The user must explicitly evaluate which computations
completed and relink the appropriate source documents.

**This is loss detection and safe manual recovery, not reattachment.**
Durable remote jobs are a separate workstream with server-side ownership.

### Remote execution development status

The session identity and route-approval checks in PR #102 are purely local
metadata and do not connect to SSH. The next stacked workstream (PR #103)
will launch remote ESS explicitly. Until that implementation is independently
validated, **a TRAMP-marked console directory is not evidence that R is
executing remotely**. Existing local ESS behavior remains the default.

### Execution location and cross-host routing

A registered ESS console now records a **path-free execution-context identity**
from its console directory at registration (local, or TRAMP method, host,
user and port). The identity remains fixed if a buffer later changes its
directory. This is a provenance hint, **not proof of a working remote R
connection**: Glassmacs does not yet launch remote ESS sessions in this
workstream. The R session health overview shows this location beside each
session ID.

For a remote source file, Glassmacs compares its TRAMP identity with the
selected R console's recorded identity. If they differ, standard ESS source
evaluation and editor-initiated queue submissions are blocked **before code
is queued or sent**. No host is contacted to perform the comparison. Local
source files may deliberately target either local or remote consoles.

Cross-location evaluation can be useful when remote filesystems are mounted
on several hosts, but it must be intentional: select the desired R console
with **R > Link Console…**, then select **R > Approve Cross-Host R
Target…**, and confirm the source and destination shown. The approval
belongs only to that document, the specific R session ID and those two
location identities. Linking another target or moving the source to
another host invalidates it. Normal evaluation still uses ESS and the
existing per-session command queue. Glassmacs does **not** map remote
filesystem paths or transfer source files automatically in this slice.

The location model does not change SSH configuration, weaken host-key
checking, launch remote R, replay commands, or establish SSH connections.

### R session health overview

Run `M-x glassmacs-diagnostics` for aggregate counts of live and paused R
sessions and running, pending and held commands. When a queue needs attention,
the report points to the R menu's queue controls.

Run `M-x glassmacs-diagnostics-r-sessions` for a read-only per-session
overview. Each row shows the session ID, running/busy/idle/waiting activity,
pause state, and pending/held command counts. Press `RET` to open that
session's queue inspector, `c` to show its console, or `g` to refresh.
The overview does not show R source, command history, output, paths or
environment variables. It reports only live registered sessions and does not
start, resume, interrupt or terminate any process on its own.

## Documents

R Markdown (`.Rmd`), Quarto (`.qmd`), Sweave (`.Rnw`, `.Snw`), and R
documentation (`.Rd`) have associations that choose their appropriate
installed mode, with graceful basic-mode fallbacks. The bootstrap installs
markdown-mode, Quarto mode (the MELPA `quarto-mode` package), polymode/poly-R,
and AUCTeX as optional aids.

| File | Preferred mode | Fallbacks |
| --- | --- | --- |
| `.Rmd` | poly-R `poly-markdown+r-mode` (markdown prose, `ess-r-mode` chunks) | markdown-mode, text mode |
| `.qmd` | `quarto-mode` | `poly-markdown+r-mode`, markdown-mode, text mode |
| `.Rnw`, `.Snw` | poly-R `poly-noweb+r-mode` (LaTeX prose, `ess-r-mode` chunks) | an older ESS `Rnw-mode`, AUCTeX `LaTeX-mode`, `latex-mode` |
| `.Rd` | ESS `Rd-mode` | text mode |

ESS removed its own `Rnw-mode` in 18.10, so current Sweave editing comes from
poly-R. When a preferred package is missing, Glassmacs uses the fallback and
offers to install it.

### Mixed prose and R chunks

In any R Markdown, Quarto or Sweave buffer — with or without polymode —
`glassmacs-document-mode` adds a **Document** menu, Command shortcuts and, in
graphical sessions with the R toolbar enabled, toolbar buttons. Glassmacs
finds R chunks itself (```` ```{r} ```` fences, Quarto `{r}` fences, and
`<<label, options>>=` … `@` noweb chunks), so the commands work the same in
the prose and in a polymode chunk buffer.

| Command | Shortcut | What it does |
| --- | --- | --- |
| Run Chunk (`glassmacs-chunks-run-current`) | Command-Shift-Return | Queue the R chunk at point |
| Run Chunks Above (`glassmacs-chunks-run-above`) | Command-Option-P | Queue every chunk above point, in order |
| Run All Chunks (`glassmacs-chunks-run-all`) | Command-Option-R | Queue every chunk, in order |
| Run Inline R Code (`glassmacs-chunks-run-inline`) | — | Evaluate `` `r expr` ``, `` `{r} expr` `` or `\Sexpr{expr}` at point |
| Next / Previous R Chunk | Command-Option-Down / Up | Move to the next or previous chunk's code |
| Insert R Chunk (`glassmacs-chunks-insert`) | Command-Option-I | Insert a chunk in the document's syntax, wrapping the region if active |
| Render (`glassmacs-chunks-render`) | Command-Option-K | Render or run the document (below) |

Chunks go through the ordinary execution queue to the document's R target,
so the queue, interrupt and output commands apply. Run Above and Run All skip
chunks with `eval = FALSE` (or Quarto `#| eval: false`) and empty chunks, and
report how many were skipped; non-R chunks (Python, SQL, Bash) are never sent
to R. The R target chosen for a document (**R → Select Session**) is shared
by the base buffer and all of polymode's chunk buffers, so choosing it inside
a chunk applies to the whole document and survives moving between prose and
code.

Under the literal-text policy nothing in these documents transforms typed
text: markdown-mode's GitHub-style electric backquote is turned off (unless
you customized it), AUCTeX's smart quotes stay off, and Command shortcuts are
used so ESS's and Emacs's `C-c` and Meta bindings are unchanged. Spelling
checks prose only; words in R chunk code are skipped.

### Rendering

- **Render** dispatches on the document: interactive documents run as Shiny
  apps (below); `.qmd` renders with `quarto render`; Sweave knits to PDF with
  `knitr::knit2pdf()`; R Markdown renders with `rmarkdown::render()`.
- `M-x glassmacs-render-rmarkdown` calls `rmarkdown::render()` with Rscript.
- `M-x glassmacs-render-quarto` invokes `quarto render`.
- `M-x glassmacs-knit-sweave` calls `knitr::knit()` with Rscript.

When a render succeeds, Glassmacs opens its output: HTML in the web browser,
PDF in the PDF viewer (Skim or Preview, see the LaTeX section) and other
formats with their default application. The output file is the one
`rmarkdown::render()` returns or Quarto reports as "Output created". Set
`glassmacs-render-open-output` to nil to only render.

These commands render the file on disk, so they require a visited file. If
the buffer has unsaved changes they offer to save it first; declining cancels
the render rather than silently rendering stale contents. Paths are passed as
process arguments, not interpolated into a shell command; R paths are quoted
as R string literals. Rendering runs asynchronously, so Emacs stays usable
during long renders: output streams into `*Glassmacs Process*`, and a message
reports success or the nonzero exit status when the renderer finishes. Only
one render runs at a time; starting another while one is running is refused.
A missing executable is reported immediately. R packages such as `rmarkdown` or
`knitr` must be installed in the selected R library.

**Experimental research-build adapter (draft campaign #111):** Set
`glassmacs-document-use-job-adapter` to non-nil to opt into per-document
local R Markdown/Quarto job records and independent output logs. The default
path remains the single-process renderer described above until the new
adapter passes integrated and packaged-app acceptance. Each opt-in job records
its source directory, status and reported output; local cancellation and
concurrent jobs use the separate job API. The adapter deliberately refuses a
remote source document rather than pretending that local Rscript/Quarto can
execute safely across SSH. Remote document rendering is deferred until the
#102 remote campaign is accepted.

**Failure-state hardening:** Missing local renderer executables mark the attempted build as failed rather than leaving a pending record. Extremely short-lived subprocesses are reconciled after their per-job metadata is installed, with duplicate completion callbacks suppressed. This remains a local, opt-in adapter; packaged-app acceptance is required before changing the default.

The experimental **Document** menu also provides **Open Last Build Output**,
**Show Last Build Log**, **Show Build Status**, and **Cancel Document Build** for the source's own
last job. The status inspector is a read-only snapshot of job ID, renderer,
status, reported output, retained log and any recorded error; it does not
poll, restart or open anything. Output association is in-memory and source-specific; it does not
restore builds after restarting Glassmacs or treat a renamed document as
identical. Cancel affects only that local job's owned process and does not
promise termination of child process trees.

**Opt-in local build history:** Set `glassmacs-document-remember-build-outputs`
to non-nil to retain the last successful local output association for up to
100 source documents in a private mode-0600 JSON index inside the Glassmacs
profile. The index contains source/output paths, renderer type and time, but
no code, logs or credentials. **Document → Open Remembered Build Output**
explicitly checks and opens a remembered file, including after reopening the
source document. It never restarts a build or automatically opens an output on
startup. Remote source and output paths are excluded; a missing, changed or
unreadable file is not silently reconstructed. This is not persistent job or
project-session restoration.

**Recent output navigation (experimental):** With
`glassmacs-document-remember-build-outputs` enabled, run
`M-x glassmacs-document-build-browse-recent-outputs` to choose a previously
successful local output from the bounded private index. The picker shows the
full source path, renderer kind and recorded time, disambiguating reports with
the same basename in different projects. Nothing is opened until you select
an entry, and missing outputs report an error rather than triggering a rebuild.
Run `M-x glassmacs-document-build-forget-remembered-output` in a source buffer
to forget that source's record after confirmation. This removes metadata only;
the generated file remains on disk. The opt-in index is local-only, contains
no commands or logs, and never restores or executes work automatically.

**Research jobs dashboard (experimental):** With
`glassmacs-document-use-job-adapter` enabled, choose
**Document → Show Research Jobs…** or run
`M-x glassmacs-document-jobs-show`. The read-only table lists up to
100 jobs **from the current Emacs process only**, with status, renderer,
stable job ID, full source path and reported output. Jobs are registered
before local renderer startup so missing-executable failures remain visible;
completed and cancelled jobs stay inspectable until the bounded index evicts
them or Glassmacs exits. Refresh explicitly with **g**; **RET**/**l** displays
a retained log, **o** explicitly opens a successful local output, and **c**
asks before cancelling the selected running, owned local document or Shiny
process. A remote/unknown process cannot be cancelled through this view.
No command in the dashboard runs code, reconnects SSH, replays jobs, restores
processes, or automatically opens files. Remote durable R jobs in draft
#102 are **not** included; integration will require separate trusted-host
acceptance. Shiny launch/reload use the same status view only when the adapter
is enabled. Output history remains a separate, opt-in on-disk index.

The **Document** menu also exposes **Browse Recent Build Outputs…** and
**Forget Remembered Output…** when local output history is enabled.
Forgetting asks confirmation and never removes the generated file.
When opening an output after a successful build fails in the external
viewer, the job retains its output path and opt-in history record; presentation
failure does not change a successful render into a failed process.

**Integrated acceptance protocol:** The real two-document build, isolation and remembered-output tests are included in `./scripts/test` and exercised when dependencies are present in the Linux ESS/R integration job. For candidate-specific native macOS, Quarto, Sweave, Shiny and trusted-SSH acceptance, record PASS/FAIL/NOT RUN evidence using [the integrated document acceptance runbook](research-document-integration-acceptance.md) and [issue #122](https://github.com/jmping/Glassmacs/issues/122). Passing CI does not certify Cocoa windows, actual viewer integration or remote disconnection behavior.

**Sweave experimental adapter:** When the local job adapter is enabled,
`glassmacs-knit-sweave-pdf` also uses a distinct job/log and associates the
PDF reported by `knitr::knit2pdf()` with its `.Rnw` source. The legacy
AUCTeX/Skim/Preview path remains the default. SyncTeX still points to the
generated TeX source rather than reliably mapping inverse search into
original Sweave chunks; that source-map problem remains a separate gate.

## Shiny

From `app.R`, `ui.R`, or `server.R`, or a directory containing one of those
layouts, run **R → Run Shiny App** (`M-x glassmacs-shiny-start`). It starts
Rscript with `shiny::runApp()` bound to `127.0.0.1`; it does not select a
port or expose the app on a public interface.

Interactive documents — R Markdown with `runtime: shiny` (or
`shiny_prerendered`) and Quarto with `server: shiny` in the YAML header — run
with **Document → Run Interactive Document** or Render
(`M-x glassmacs-run-interactive-document`): R Markdown with
`rmarkdown::run()` on `127.0.0.1`, Quarto with
`quarto preview --no-browser --no-watch-inputs`.

Output and startup errors appear in `*Glassmacs Shiny*`. When the app reports
its address ("Listening on" or "Browse at"), Glassmacs opens it in the web
browser — only then, so the browser never opens on a page that is not yet
listening. Set `glassmacs-shiny-launch-browser` to nil to only report the
address. **Open Shiny Preview** reopens it, **Reload Shiny App** restarts the
last app after edits, and **Stop Shiny App** (`M-x glassmacs-shiny-stop`)
terminates it. One app runs at a time.

When the experimental document job adapter is enabled, a local Shiny process
also receives a conservative job-status record (running, succeeded, failed,
or cancelled). The recorded source is the captured app entry point (app.R or
ui.R) or the exact interactive .Rmd/.qmd source, **never** whichever file is
selected after launch. Explicit reload retains this source even when its
buffer is closed. A process creation failure records a failed job; a very
short-lived child is reconciled after registration. The existing localhost-only
URL discovery, stop/reload and single-app ownership remain authoritative;
this does not turn Shiny into a durable or remotely reattachable job. The source association is an in-memory
status aid, not persistent project restoration.

**Optional project context:** Setting `glassmacs-document-detect-project-root`
to non-nil attaches the local upstream Emacs `project.el` root to new build
context records. It does not change the current working directory, select an
ESS session, enable remote execution, or establish source-to-output mapping.
TRAMP/SSH project probing is skipped deliberately; remote project identity
will require an explicit, separately reviewed trust and path model.

R, the Shiny R package, Quarto, and document packages are external
dependencies; their presence is not guaranteed by installing Glassmacs.

## SSH/TRAMP remote files and terminals

Remote files remain ordinary Emacs buffers and use upstream TRAMP/OpenSSH:

- Use `C-x C-f` with a standard path such as `/ssh:research:/home/me/project/file.R`, or run `M-x glassmacs-remote-open` and enter an SSH host name/alias plus an absolute remote path. Directories open through Emacs' normal directory handling.
- `M-x glassmacs-remote-shell` opens an Emacs shell with a TRAMP remote working directory. Commands entered there are explicit user actions.
- `M-x glassmacs-remote-inspect` reports the current remote method, host, user, port and whether an existing TRAMP connection buffer has a live process. It does not connect.
- `M-x glassmacs-remote-cleanup-connection` explicitly cleans up the current TRAMP connection while preserving TRAMP's password cache. Accessing the remote path again can establish a new connection; Glassmacs does not replay commands or retry uncertain operations.
- `M-x glassmacs-remote-check-tools` reports local `ssh`, `mosh` and `tmux` executable availability. It does not probe remote hosts.
- `M-x glassmacs-remote-mosh` optionally starts an interactive Mosh terminal. Local `ssh` and `mosh` executables, a configured SSH host, a remote `mosh-server`, and suitable UDP network access are required. Mosh does not replace TRAMP or OpenSSH file access.

The wrappers accept simple host names/aliases (not `user@host` or wildcard patterns) and absolute remote paths. OpenSSH continues to read the user's existing SSH configuration and use its configured authentication and host-key checks. Glassmacs configuration does not store SSH credentials or private keys and does not edit SSH configuration, agents, or remote hosts. Startup and project opening do not initiate network connections or run remote/project configuration. Native TRAMP error reporting is retained for unavailable hosts, authentication failures and timeouts.

tmux remains an external terminal multiplexer. Glassmacs does not launch, install, or configure it; use it explicitly in a remote shell if it is already available on the host. Local tool detection cannot establish whether remote tmux or `mosh-server` is installed.

The read-only `glassmacs-remote-context` function returns a plist with the method, user, host, port and remote path for a TRAMP path, or nil for a local path. It is an integration point only; it does not create or manage ESS sessions.

### Optional manual SSH verification

Use a host alias already configured by the user; Glassmacs does not create or modify it. Confirm that the alias is trusted and usable with the user's normal OpenSSH setup, then:

1. Launch Glassmacs offline and confirm ordinary local files still open, edit and save.
2. Run `M-x glassmacs-remote-open`, enter the alias and an existing absolute remote test path, edit it, save it, and verify the saved content from a separate SSH client.
3. Run `M-x glassmacs-remote-shell` for the same host/directory and explicitly inspect `pwd` or another harmless command.
4. Run `M-x glassmacs-remote-inspect`, then `M-x glassmacs-remote-cleanup-connection`; access the remote file again and confirm TRAMP reconnects when requested.
5. Optionally test `M-x glassmacs-remote-mosh` only on a host where Mosh is already configured. Do not treat terminal reconnection as proof of exactly-once command delivery.

Do not run this procedure in public CI or use private credentials in tests. Remote ESS, remote R execution, execution queues, durable jobs, remote Shiny and artifact transfer are not provided by this foundation.

## Planned execution routing: local, terminal and SSH

Existing R/document commands run locally. SSH/TRAMP file and interactive shell workflows are implemented; remote execution and unified project backend selection are **not implemented**. The target architecture is described in [architecture](architecture.md).

- **Local direct:** Rscript, Quarto and rendering with direct process arguments; use persistent ESS for interactive evaluation rather than spawning an R process per command.
- **Terminal/PTY:** project-associated persistent shell or R sessions, keeping the console independent from source buffers. Generic terminal text injection must not replace ESS evaluation APIs.
- **SSH/TRAMP:** select an OpenSSH host alias from the user's SSH configuration; open remote files with TRAMP; use established ESS remote-R facilities and verify session and working directory before evaluating.
- **Local editor / remote compute:** explicit mapping or transfer of source code and artifacts is required. A local path is not assumed to exist on the server.
- **Remote Shiny:** future opt-in SSH port forwarding, remote loopback binding, local preview URL and tunnel cleanup, never public exposure by default.
- **Durable remote work:** future tmux/scheduler support with detach/reconnect/log/cancel semantics; ordinary SSH sessions do not guarantee survival across disconnects.

Project execution configuration must be opt-in and non-executable; never run commands simply because a project or TRAMP path was opened. The profile shape in the architecture document is illustrative and is not yet an available Lisp variable.

## LaTeX and PDF workflows

**Implemented (2026-10-28), GUI unverified.** With AUCTeX installed (Glassmacs →
Install R & Document Packages…), Glassmacs configures it for PDF output with
SyncTeX. On macOS the PDF viewer is Skim when `/Applications/Skim.app` is
installed and Preview otherwise (`glassmacs-latex-pdf-viewer`). With Skim,
`C-c C-v` shows the PDF at the source line, and Command-Shift-click in Skim
jumps back to the source once Skim's Sync preference uses the Emacs preset
with Glassmacs's `emacsclient` (`Glassmacs.app/Contents/MacOS/bin/emacsclient`);
Glassmacs starts the Emacs server for this when a document is compiled.
TeX binaries are found through the shell environment import. Glassmacs keeps
typing literal in TeX buffers: `"` inserts `"` (set
`glassmacs-latex-smart-quotes` to use AUCTeX's typographic quotes), and
AUCTeX's electric insertion options stay off. Your own AUCTeX customizations
are not overridden.

`M-x glassmacs-knit-sweave-pdf` knits an `.Rnw` file with
`knitr::knit2pdf()` in the document's directory, without blocking Emacs, and
opens the PDF when it succeeds. SyncTeX positions refer to the generated
`.tex` file, not the `.Rnw` source.

**Spelling.** Glassmacs → Check Document Spelling… reviews the region or
document word by word, and Check Spelling While Typing (off by default)
underlines misspellings in prose modes. Neither changes text unless you pick a
correction. Code and math, identifier-shaped words (`my_data`, `data.frame`,
`ggplot2`, `readRDS`) and the names of objects and functions loaded in the
buffer's R session are not flagged. Those names are read with a hidden `ls()`
over the workspace and attached packages only while R is idle (never queued
behind or interrupting your work), when checking starts and on
`M-x glassmacs-spelling-refresh-r-names`. Install a checker with
`brew install enchant` (uses the macOS dictionaries) or `brew install hunspell`.

### Planned

LaTeX should use the **same** local/terminal/SSH execution routing as R and document rendering, with AUCTeX and established TeX tooling supplying LaTeX-specific behavior. A separate LaTeX execution backend is not needed. Planned supported engines include `latexmk`, `pdflatex`, `xelatex` and `lualatex`, with BibTeX/Biber where appropriate. Local compilation, log/error navigation and PDF preview must be verified with installed dependencies; remote builds additionally require explicit PDF artifact access and source-to-output path mapping. SyncTeX forward/inverse search across a remote boundary requires dedicated integration and testing. These capabilities are not yet validated in Glassmacs.

See the [development roadmap](roadmap.md) for planned delivery and test milestones.

## R console output floods

ESS R consoles have a configurable per-command display budget
(`glassmacs-r-output-budget`, default 1,000,000 characters). When the budget is
exceeded, Glassmacs shows a suppression marker, keeps primary and continuation
prompts visible when ESS marks them, and hides the remaining output until ESS
reports the process idle and a primary prompt appears at the start of a chunk
or after a newline.
An arbitrary chunk suffix resembling a prompt does not reset suppression.
`comint-buffer-maximum-size` is also set from
`glassmacs-r-output-buffer-maximum-lines` (default 10,000) to bound retained
console history; older lines are deleted. ESS continues consuming process output and remains responsible
for process and prompt state. These limits do not stop R from producing data or
guarantee that a local, terminal, or remote transport cannot apply backpressure.

**Chunk-boundary limit:** ESS 24.01.1 sets its `busy` state by matching its
primary-prompt regexp against each raw process-output chunk. If a prompt is
split so no individual chunk matches, ESS may remain busy; Glassmacs does not
replace ESS's process filter or force a readiness transition. Likewise, a
complete output line exactly resembling the R prompt is indistinguishable from
a prompt to ESS itself. Such cases remain a reliability limitation; see the
roadmap's verification status.

Three distinct commands are available: `glassmacs-r-stop-displaying-output`
hides output for the active command without interrupting R;
`glassmacs-r-interrupt` requests an interrupt, records the running command as
`uncertain` and holds the commands queued behind it (they may depend on it)
until you choose **R > Resume Queue**, while commands you send after the
interrupt run and are echoed as usual;
and `glassmacs-r-terminate-session` requires interactive confirmation before
terminating the process. When ESS recognizes the next primary prompt, normal
output display resumes automatically. A prompt split across chunks may not be
recognized by ESS, so suppression can remain active in that case. Output
flooding over SSH or a terminal/PTY and native macOS responsiveness have not
been validated; see
[architecture](architecture.md) and [roadmap](roadmap.md).


## R sessions and execution queue (minimal subset implemented)

Implemented in `lisp/glassmacs-sessions.el` and `lisp/glassmacs-r-ui.el`.
Session operations are available through `M-x`; R source buffers and ESS
consoles also have a right-click context menu.

**Sessions.** ESS keeps owning the process, buffer and filters. Glassmacs
observes ESS processes (`ess-process-name-list`, the process `busy` property
ESS maintains) and gives each a stable identity (`R-1`, `R-2`, ...). Commands:
`glassmacs-r-start-session` (reports missing ESS or R), `glassmacs-r-list-sessions`,
`glassmacs-r-select-session` (buffer-local target),
`glassmacs-r-clear-session-target`, and `glassmacs-r-inspect-session`. A selected
target is shown as `R[R-n]` in the modeline; a trailing `!` marks a stale or
terminated process incarnation. Common ESS region, line, function,
and buffer evaluation commands retain their ESS keybindings and route through
the immutable queue when a buffer has an explicit target; without an explicit
target ESS behavior is unchanged. Queue submissions retain the exact session
process identity resolved at submission. If that process exits or restarts,
Glassmacs reports the stale target and does not fall through to a different
session; clear or explicitly select a live target to continue.

With no explicit target, Glassmacs uses the only live session or ESS's
`ess-local-process-name`; with multiple unresolved choices it prompts (and
errors in batch use). `glassmacs-r-submit-region-to-session` is a one-off
selection that does not change the buffer target. Termination is detected by a
sentinel added with `add-function :after` and by polling.

**Editable console history.** Each ESS R process buffer uses its own comint
history ring; history is not shared across R sessions and is in-memory only.
`RET` keeps ESS's own binding (`inferior-ess-send-input`), which runs
`ess-send-input-hook` and resets ESS's prompt and completion-cache state before
submitting the input. `M-p` / `M-n` retain comint history navigation.
`Up` recalls an older entry on the first line of the current prompt input;
`Down` recalls a newer entry on its last line. Within a multiline input, Up/Down
move vertically instead, so the body can be traversed. Left/Right, Home/End,
mouse placement, and ordinary Emacs editing commands edit recalled text in
place; submitting the edited command with Return runs the edited version.
Source-buffer Up/Down retain ordinary cursor navigation.

**Context menu.** Right-click an R source or ESS R console for session
selection/clearing, associated console, run selection, one-off selection in
another session, queue inspection, directory inspection, and an explicit
`getwd()` request. Menu enablement reads current Emacs/process state only; it
does not refresh sessions, connect over SSH, or execute R. The `getwd()` menu
item is an explicit user action and queues a `getwd()` expression to the chosen
session.

`glassmacs-r-inspect-directories` distinguishes the document directory,
document host, buffer `default-directory`, local project root, R process host,
and ESS console `default-directory` recorded at session registration. The
console directory is not guaranteed to equal a live R `getwd()` or a changing
shell cwd. This inspection does not assume these paths share a host, translate
paths, or run `setwd()`. A remote project root is reported as not queried. Use
`glassmacs-r-show-r-working-directory` only when you explicitly want the live R
process to print `getwd()`.

**Queue.** `glassmacs-r-submit-region` / `glassmacs-r-submit-buffer` /
`glassmacs-queue-submit` capture the text as an immutable snapshot and queue it
as one unit (never split by line) on a per-session FIFO. Only one entry is
dispatched at a time via `ess-send-string`, only when ESS reports the process
idle and not waiting at a continuation prompt; a timer polls, so Emacs is
never blocked. States: `pending` (shown as **held** when it was queued behind
an interrupted command), `running`, `completed`, `failed` (the send itself
failed; the queue pauses and nothing is retried), `uncertain`, `orphaned`,
`removed`.

**Queue controls.** The same four commands appear in the R menu of every
frame (an application-wide R menu stands in when the frame shows no R
buffer), in an R console's **Signals** menu, in the R context menu and in
the queue inspector: **Show R Queue…** (`glassmacs-r-show-queue`, also the
**Queue** toolbar button), **Resume Queue** (`glassmacs-queue-resume`, which
also releases held commands), **Pause Queue** (`glassmacs-queue-pause`) and
**Clear Queue and Resume…** (`glassmacs-queue-clear-and-resume`, which
removes every pending command after the usual confirmation and then
resumes; declining leaves the queue untouched). A paused queue always says
why: paused by you, a failed send, or R waiting for the rest of an
incomplete expression. In that last case Resume offers **Cancel Incomplete
Input & Resume**, which interrupts only the unfinished input instead of
appending queued commands to it. Glassmacs detects R's `+` prompt itself,
because ESS's own flag depends on which buffer is current when output
arrives.

**Queue inspector.** `glassmacs-r-show-queue` shows one session: its state
in one sentence, buttons for Resume, Pause, Clear & Resume, Interrupt and
Show Console, the running command, the pending commands in the order they
will run, and recent results. `RET` views a command's full source,
`M-<up>`/`M-<down>` (or `u`/`j`) run a pending command sooner or later,
`d` removes it after confirmation, and `r`, `p`, `x`, `i`, `g` resume,
pause, clear and resume, interrupt and refresh. Reordering is recorded in
`glassmacs-sessions-history` as `:reordered`. The inspector refreshes
whenever the queue changes and never changes the queue itself.

**Removing pending commands.** `glassmacs-queue-remove`,
`glassmacs-queue-remove-entries` and `glassmacs-queue-clear` all go through one
confirmation that shows session, queue position and source preview, warns that
later results may change (order, dependencies, RNG state), and defaults to
**Keep command**. There is no preference to disable it, and non-interactive
calls keep the command. Confirmed removals stay as `removed` records and in
`glassmacs-sessions-history` with timestamp, original position, id and source.
`glassmacs-queue-interrupt` is a separate operation: it interrupts the running
queued command, marks it `uncertain` and holds the commands queued behind it
until you resume; commands sent afterwards run as usual.

**Termination.** A running entry becomes `uncertain`, pending entries become
`orphaned`; records are kept, the queue is paused and nothing is replayed.

**Limitations.** `completed` means ESS saw R return to its primary prompt, not
that the code succeeded; R errors are not parsed. An incomplete expression
leaves R at a continuation prompt, is marked `uncertain` and pauses the
queue with that explanation. Entries typed
directly in the console are not tracked, and a busy console delays dispatch.
History is in memory only and bounded: `glassmacs-sessions-history-limit`
(default 10,000 events) caps `glassmacs-sessions-history`, and
`glassmacs-sessions-finished-entry-limit` (default 1,000 per session) caps
finished queue records (`completed`, `failed`, `uncertain`, `orphaned`,
`removed`). The oldest records are discarded first; pending and running
entries are never discarded. Set either option to nil to keep everything.
Not implemented: editing queued source, persistence across Emacs restarts,
SSH/remote sessions. See
[architecture](architecture.md) and [roadmap](roadmap.md).


### R semantic review: explicit, evidence-gated

Use **R → Review Static R Column Names** to parse a local, unrestricted R
source buffer without executing it. The bounded analyzer suggests a close
column name for syntactically explicit dataset references when the static
schema is unambiguous. Unknown schemas and unsupported syntax abstain.
Annotations disappear after an edit. Suggestions never change source until
**R → Apply Identifier Suggestion…** is explicitly confirmed.

After sending the entire current R buffer to a linked, local session, use
**R → Review R Names After Full Run…**. The queue's completed status indicates
only that R returned to its primary prompt, *not* success. The user must
separately confirm the whole-buffer run completed without errors and that no
other console modifications intervened. This is USER-CONFIRMED provenance,
not independent proof of execution success.

A second explicit confirmation permits inspecting referenced global data
frames. **This can force delayed R bindings**, and thus execute delayed
computation: the command warns before doing so. It never executes the script
under review. Active bindings and remote sessions are excluded; only
non-active global objects of data-frame class are inspected. The command
reads the names attribute, not the data values. It is bounded to 32 referenced
datasets and 128 plain ASCII columns per dataset; malformed, ambiguous,
incomplete and oversized inventories are rejected rather than guessed.

Live schemas replace static schema guesses for runtime review. Possible
column/environment collisions are informational and off by default. Supported
context recognition is intentionally conservative: direct dollar access,
explicit namespaced base data masks and a small set of namespaced dplyr and
stats formula adapters. Bare/masked functions, dynamic tidy evaluation,
nested NSE, incomplete schemas, user-defined scope rules and unresolved
contexts abstain. No parse helper evaluates user R expressions.

An edit, linked-session change, ESS command, or direct console input
invalidates the current runtime snapshot. This does not automatically report
missing objects anywhere on the R search path; independent success evidence
and complete binding scope are not available from the ordinary queue.

**Manual object-name lookup.** **R → Suggest Global R Name at Point…** reads
only existing global binding names from an explicitly linked, idle local
session. It offers a unique near-match as a nonmutating overlay; use the
separate Apply Identifier Suggestion command to confirm replacement.
This is not an assertion that R encountered an unresolved-object error.
Function-local variables, imported package bindings and data masks are not
fully represented by the global inventory. Ambiguous names abstain.
