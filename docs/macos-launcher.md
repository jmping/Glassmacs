# Standalone macOS application

> **Document ID:** DOC-MAC-LAUNCHER<br>
> **Status:** Informational<br>
> **Owner:** Glassmacs maintainers<br>
> **Effective date:** 2026-10-20<br>
> **Last reviewed:** 2026-11-06<br>
> **Coverage:** Building and operating the standalone Cocoa application<br>
> **Supersedes:** Optional Swift launcher guide

> **Verification note (2026-11-06):** This document describes its subject area, not a current PR integration queue. For implementation and acceptance evidence consult the [acceptance matrix](acceptance-matrix.md); native macOS GUI acceptance is local, not a GitHub CI gate. Historical milestones and dated claims below should not be interpreted as current release certification.


## Native drag/drop and Pasteboard boundary (M6; source implementation)

Glassmacs keeps **upstream GNU Emacs Cocoa's event and Pasteboard handlers** rather than installing a replacement drag manager, clipboard format translator, or second text input path. The **Glassmacs → About Drag & Drop…** command explains how the existing Cocoa integration works. `M-x glassmacs-native-open-dropped-files` provides an explicit local-file fallback; it validates all paths before opening any file, deduplicates repeat paths, preserves order, and refuses remote/TRAMP, missing and nonregular files without creating remote connections or partially opening a mixed collection.

This does **not** constitute physical acceptance of Finder drag/drop or external rich Pasteboard formats. Test actual multiple-file drops, text drops in R/ESS/minibuffer versus prose, filenames containing spaces/non-ASCII characters, drop rejection/undo, normal Command-C/Command-V, the explicit plain-text commands, and interoperable HTML/RTF/PDF clipboard sources. Confirm no smart text substitutions or spelling correction in source code or commands and no new keymap takeover. macOS Shortcuts/AppleScript orchestration remains separate future work; avoid unverified system Services or automation registrations.

## Local document lifecycle — explicit Rename and Move (M5, source implementation)

The File menu offers **Rename Saved Document…** and **Move Saved Document…**, using Emacs's `rename-file` and `set-visited-file-name` rather than an independent document database or Finder subprocess. These are explicit actions on an existing, clean, unchanged local visited file. The operation refuses TRAMP files, symbolic-link source identities, nonexistent or stale files, invalid names, destination collisions, nonexistent target directories and files already visited at the proposed destination. Modified buffers must be saved manually before moving. New files are never silently created and destination files are never overwritten. **Cross-volume moves are explicitly refused** until an independently reviewed copy/verify/rollback design exists; use Finder for those transfers rather than treating a copy-then-delete operation as an atomic rename.

The existing Emacs buffer, its contents and windows remain authoritative. If the disk move succeeds but Emacs cannot update its visited filename, the command attempts to put the file back and reports any failed rollback. The normal `recentf`, `desktop`, Glassmacs workspace and recovery facilities remain the only document state mechanisms. This integration is **not yet qualified on a physical Mac**: confirm Finder identity, multiple windows on the same buffer, destination rename conflicts, file-watch notifications, auto-revert and external file changes, iCloud and removable volumes, and recovery of partial failure before public release.

## Appearance follows macOS by explicit opt-in (M4; source implementation)

Glassmacs has two native-friendly themes already. The new **Glassmacs → Appearance** menu allows **Preserve Current Emacs Theme** (default), **Follow macOS Appearance**, **Glassmacs Light**, and **Glassmacs Dark**. System following reads macOS' `AppleInterfaceStyle` global preference using `/usr/bin/defaults` without a shell and polls only when the user opted in on graphical macOS. It does not silently replace a user-installed theme; any enabled third-party theme blocks automatic switching. Manual mode stops polling without changing the current theme. Users can also change `glassmacs-appearance-policy` through Emacs Customize, so configuration remains ordinary Emacs Lisp.

The current source uses a best-effort periodic preference read; rapid appearance changes and mixed-appearance multi-display setups require real Cocoa acceptance. Automatic theme refresh must not affect buffer contents, keymaps, terminal frames, code syntax, selection, spell checking or user preferences. Test switching light/dark in macOS System Settings, custom themes, multiple graphical frames, background/foreground, cold startup with custom.el, and stopping/restarting monitoring. No permission prompt or network access is required.

## Quick Look, Open With, and upstream macOS Services (experimental)

The File menu also provides **Quick Look Saved Document…** (the system Quick Look viewer) and **Open With Application…** (choose an installed `.app` using standard Emacs file selection, then ask LaunchServices to open the saved document). These commands use the existing local file on disk. They do not save dirty buffers, access TRAMP paths, infer an R execution host, export a document, alter editor keymaps, or run shell text supplied by the document. A file that changed on disk is refused until revisited. System Quick Look and LaunchServices delivery remain **unverified on physical macOS**, despite passing CI command/argument tests.

For **Services**, the upstream Cocoa GNU Emacs app already provides the application menu's Services submenu and `ns-service-*` commands; Glassmacs does not register a duplicate provider. The **Glassmacs → About macOS Services…** command lists the available upstream commands and explains the distinction. Whether each third-party service appears, accepts the intended text and behaves accessibly must be checked with an actual macOS user session; a menu entry is not proof of delivery. Services may transmit selected text to external applications and must be invoked by the user.

Physical acceptance on a disposable local profile: use a saved PDF and an R source file; verify Quick Look opens the exact saved file and closing the preview does not alter Glassmacs; choose Preview or another installed application with Open With and verify exact target/file; confirm dirty, remote, missing or stale files are refused. Test Services from a selected plain-text region and confirm the native service receives only the intended text, with no unexpected substitutions or automatic forwarding. Use VoiceOver to traverse application/File/Edit/Services menus, verify names and enabled states, keyboard focus returns to the Emacs document after dismissing system windows, and no extra Glassmacs windows appear. Test at least one clean macOS account and a non-English keyboard layout. No automatic accessibility permission request or network action should occur at launch.

## Native application actions (experimental; physical validation pending)

Glassmacs retains standard Emacs buffer and keymap semantics while making additional macOS actions available from File and Edit menus. **Reveal in Finder**, **Open in Default App**, and **Copy File Path** work on existing local files only; the second requires an unchanged, saved file. All reject TRAMP paths without probing the remote host. **Copy as Plain Text** and **Paste as Plain Text** preserve exact characters in prose and source-code input, without text substitutions or retained rich-text styling. These are explicit commands, not replacements for standard Command-C/Command-V.

**Print Saved PDF (macOS)…** invokes a bundled universal Swift/PDFKit helper and displays the system Print/PDF dialog for an explicitly saved, unchanged local PDF. It does not quietly render R Markdown, Quarto, Sweave or other source formats; those workflows must separately produce a PDF first. The existing **Print Document (Emacs Spooler)…** action remains available and is not misrepresented as a native dialog. The native helper, dialog, modal cancellation and output destination need real physical Mac testing; CI only verifies build, packaging and refusal behavior. No automatic sharing, file export or user installation occurs.

## Native Share (experimental; pending macOS physical acceptance)

The File menu exposes Share Selected Text and Share Saved Document when the bundled Cocoa Share helper is executable. This helper invokes the system NSSharingServicePicker using the existing selected text or an existing saved local file. Text reaches the helper through stdin, **not** a shell invocation or argv. The document action refuses unsaved, modified, remote/TRAMP, symlink and nonexistent files, and never silently saves or exports them. The helper's picker is a short-lived independent native UI; it does not create a second editing engine or modify Emacs buffers. The user must choose a destination in the system picker before any share is attempted.

These paths require a native Cocoa build and real Share picker acceptance. Linux/ERT verification of the command policy does **not** prove that macOS presents or dismisses the picker correctly. Test failures, cancellation, paths with spaces, Unicode selections, privacy and signing/notarization before enabling this as a public release feature. Outside graphical macOS the commands refuse cleanly.

## Architecture decision

Glassmacs is assembled as one top-level `Glassmacs.app` using the complete
upstream Cocoa GNU Emacs application bundle as its base. The build preserves
Emacs's `Contents/MacOS/Emacs`, Cocoa resources, Lisp runtime, and upstream
bundle metadata, then applies the Glassmacs bundle identifier, display name,
and document declarations. `scripts/merge-info-plist` combines rather than
replaces document types: the Glassmacs R types (`.R`, `.r`, `.Rmd`, `.qmd`,
`.Rnw`, `.Snw`, `.Rd`) come first and every upstream Emacs type (`.txt`, `.md`,
`.tex`, `.bib`, source files and so on) is kept, so Finder's Open With offers
Glassmacs for ordinary text files too. Glassmacs Lisp and its bootstrap are copied into
`Contents/Resources/Glassmacs`.

`GlassmacsBootstrap` is the bundle's LaunchServices executable. It sets the
Glassmacs data directory, then calls `execv` on the bundled Emacs executable
with `-Q --load <bundle>/Contents/Resources/Glassmacs/init.el`. This replaces
the bootstrap process rather than keeping a Swift parent and an Emacs child.
Emacs remains the only editor and owns the Cocoa event loop, frames, buffers,
menus, document state, and ESS processes. This avoids the unresolved
two-application identity of an AppKit helper that launches a nested
`Emacs.app`; it does **not** by itself prove how LaunchServices, Dock, or open
document events behave after process replacement. Those behaviors require GUI
verification on macOS.

### Dock icon and final-window lifecycle

Finder reads the bundle icon from `CFBundleIconFile`. Cocoa Emacs also has a
fallback initialization path that explicitly sets `NSApp.applicationIconImage`
from `icons/hicolor/128x128/apps/emacs.png` when the application activation
policy is prohibited (upstream `src/nsterm.m`). Emacs loads that image through
`src/nsimage.m`'s `image_find_image_file`, which searches
`data-directory/images` (upstream `src/image.c`). The observed GNU Emacs Dock
artwork indicates this fallback path is overriding Glassmacs's correct Finder
icon. The build now installs
`assets/icon/glass-gnu.png` at Emacs's expected data-image path,
`Contents/Resources/etc/images/icons/hicolor/128x128/apps/emacs.png`, before
any signing. This uses Emacs's existing image lookup rather than changing
Cocoa code or starting a second application.

Closing a Cocoa window deletes its Emacs frame; Emacs is also the process that
owns the application event loop. Deleting its final graphical frame therefore
can end the process and remove the Dock application. Glassmacs intercepts
deletion of the final macOS graphical frame and makes that frame invisible
instead. It does not kill buffers or processes, and does not save or discard
buffer changes. The retained frame is restored by the native Cocoa
Dock-reopen callback. That callback is a small Emacs dynamic module,
compiled from `macos/GlassmacsLifecycle.m` against the bundled Emacs 31 module
header and AppKit. It adds `applicationShouldHandleReopen:hasVisibleWindows:`
to Emacs's existing `EmacsApp` delegate class, then sets the delegate again,
because AppKit only notices a delegate's optional methods when the delegate is
set, which Emacs did before the module loaded. It asks Emacs's existing `newFrame:`
event path to reopen only when Cocoa reports no visible windows. Emacs Lisp
maps that native event to `glassmacs-reopen`, which restores the retained frame
or creates a frame when none was retained. For the no-window case, the
delegate returns `NO` after dispatching the Emacs event, suppressing AppKit's
default untitled-document creation; when a window is already visible it
returns `YES` to preserve normal activation and session-restoration behavior.
The module is a nested Mach-O resource and the existing signing script signs
it with the rest of the app.
When the module loads in the graphical app, it also reads
`Contents/Resources/Glassmacs.icns` from the main app bundle and explicitly
sets `NSApp.applicationIconImage`. This supplements the upstream Emacs image
fallback path: the bundle icon is used both by Finder and by the running Dock
application. Batch tests can verify the resource and bridge wiring, but only
the signed GUI integration test can establish which icon macOS actually shows.
No Emacs source, runtime library-validation policy, or process architecture is
changed. **⌘Q** and Cocoa Quit remain on Emacs's normal save-and-quit path.
Nonfinal frames still delete normally. `File → New Window` always requests a
new frame; `File → New Document` uses the persisted document-opening policy.
The Glassmacs menu exposes document-opening policy and the Hybrid/Traditional
keyboard profile. The File and Window menus add New Window without replacing
Emacs's standard entries. Cocoa's native application menu retains About,
Preferences, Hide, Services, and Quit; the native Preferences item opens the
same Glassmacs Customize group.

On a source checkout without a built bridge, closing the final frame still
keeps Emacs running, but Dock reopen is unavailable; Glassmacs emits a warning
that the native module is missing. Any other failure to load the bridge (an
Emacs built without module support, or the module's initialization failing,
for example because `Glassmacs.icns` is not in the main bundle) is also only a
warning: startup continues, so later modules, `custom.el` and the keyboard
profile still load. `scripts/validate-macos-app` rejects a
bundle missing the module.
ERT and bundle structure checks alone do not prove these behaviors. The
`macos-gui-acceptance` CI job checks the packaged app: it closes the final
window, clicks the Dock icon through System Events, and checks that the
retained frame returns, also from full screen. Real clicks on a clean machine
remain the manual checks in the [macOS checklist](macos-acceptance-checklist.md).

This decision is informed by GNU Emacs's Cocoa bundle structure and
self-contained installation instructions: the app bundle includes the
executable, runtime resources, and application metadata, and a self-contained
bundle can be moved. Renaming only `Emacs.app` would retain GNU's bundle ID;
nesting it would leave the inner Emacs app identity. The build therefore
customizes the outer bundle metadata and validates the concrete executable's
Mach-O dependencies rather than assuming that every Emacs build is
self-contained. References:

- [GNU Emacs macOS build/install instructions](https://github.com/emacs-mirror/emacs/blob/master/nextstep/INSTALL)
- [GNU Emacs Cocoa application Info.plist template](https://github.com/emacs-mirror/emacs/blob/master/nextstep/templates/Info.plist.in)
- [GNU Emacs Cocoa application bundle Makefile](https://github.com/emacs-mirror/emacs/blob/master/nextstep/Makefile.in)
- [Pinned Cocoa Emacs release source and checksum](../macos/upstream-emacs.env), mirrored by [Homebrew Cask `emacs-app`](https://github.com/Homebrew/homebrew-cask/blob/HEAD/Casks/e/emacs-app.rb)

The configured document types are `.R`, `.r`, `.Rmd`, `.qmd`, and `.Rnw`, with
alternate handler rank. The app does not silently become a user's default
handler. Finder registration, Dock identity, reopen behavior, file event
routing, and activation remain manual macOS GUI checks.

## Build and install

Build prerequisites: macOS 13 or newer, Swift 6, Python 3, and standard macOS
tools `curl`, `shasum`, `hdiutil`, `ditto`, `plutil`, `PlistBuddy`, and `otool`.
The default build downloads a pinned Cocoa GNU Emacs release archive and checks
its SHA-256 before copying it. To build from a separately obtained compatible
Cocoa Emacs bundle instead, set `GLASSMACS_UPSTREAM_EMACS_APP` to its absolute
`.app` path; the build does not modify that source bundle. The supported minimum
is macOS 13.0 in SwiftPM, `LSMinimumSystemVersion`, and the bootstrap's default
native-compiler deployment target.

```sh
./scripts/build-macos-app
./scripts/validate-macos-app build/Glassmacs.app
```

The result is `build/Glassmacs.app`. The build copies `init.el`, `lisp/`, the
package bootstrap, the compiled Cocoa-reopen module, and the committed
`assets/icon/Glassmacs.icns` into the bundle; it does not depend on the source
checkout at runtime. The Swift bootstrap is built for both arm64 and x86_64 and
combined into a universal executable, matching the architecture support of the
bundled Emacs executable and Cocoa lifecycle bridge. The validation
script checks bundle metadata and icon, document extensions, required files,
all bundled Mach-O dependencies and runtime search paths, and a batch startup
of the bundled Emacs. Use `GLASSMACS_SKIP_EMACS_STARTUP=1` to run structural
checks without launching an unsigned executable on a managed Mac; dependency
and startup-policy checks still run. CI additionally runs Swift tests and ERT,
tests the bundled configuration, relocates the app, and produces a downloadable
ZIP artifact.

Drag `Glassmacs.app` into `/Applications` (or another location) to install.
The ordinary build and validation do not require Developer ID credentials. To
sign a release, first validate the unsigned bundle, then select an installed
Developer ID Application identity by its certificate SHA-1:

```sh
./scripts/build-macos-app
GLASSMACS_SKIP_EMACS_STARTUP=1 ./scripts/validate-macos-app build/Glassmacs.app
GLASSMACS_SIGN_IDENTITY="<Developer ID Application certificate SHA-1>" \
  ./scripts/sign-macos-app build/Glassmacs.app
./scripts/validate-macos-app build/Glassmacs.app
```

The signing script signs nested Mach-O files first, then bundled Emacs and the
outer app with Developer ID, hardened runtime, and a secure timestamp. It uses
no entitlements, so standard macOS library validation remains enabled, and
requires `codesign --verify --deep --strict --verbose=2`. Do not modify the
bundle after signing.

Inspect the signed Emacs executable with:

```sh
codesign -dv --verbose=4 build/Glassmacs.app/Contents/MacOS/Emacs
codesign --verify --deep --strict --verbose=2 build/Glassmacs.app
```

The nested bundled `.eln` files are signed by the same Developer ID as Emacs.
Glassmacs never signs runtime-generated libraries or distributes private keys.

## Notarization and distribution

Configure an Apple notarytool Keychain profile on the release Mac using Apple's
`xcrun notarytool store-credentials` workflow. Credentials stay in that
developer's Keychain; do not put Apple passwords, API keys, certificates, or
private keys in this repository or CI artifact. The profile name is an argument
and can be `Glassmacs` locally:

```sh
./scripts/notarize-macos-app build/Glassmacs.app Glassmacs
```

Optionally pass an output directory as the third argument. The script verifies
the Developer ID signature, creates `Glassmacs-notarization.zip` with `ditto`,
submits it with `notarytool --wait`, and requires an `Accepted` result and
submission ID before stapling. It then staples and validates the ticket,
requires Gatekeeper acceptance via `spctl --assess`, and only then writes the
final `Glassmacs-macOS.zip`, which contains the stapled app. The pre-notarization
archive and final distributable are separate. The app is not rebuilt or
re-signed between submission and stapling.

On a rejected submission, the script prints the submission ID and command
needed to retrieve Apple's diagnostics. Set `GLASSMACS_NOTARY_FETCH_LOG=1` to
request the log automatically:

```sh
xcrun notarytool log SUBMISSION_ID --keychain-profile Glassmacs
```

The release script and its mocked-tool regression tests do not contact Apple.
An actual notarization still requires a valid local Developer ID-signed app,
network access, and a configured Keychain profile.

## User data and R setup

The app's default writable state is
`~/Library/Application Support/Glassmacs`. It also holds the workspace file
(`workspace.desktop`) when Glassmacs → Reopen Windows at Startup is on, and
backups in `backups/`. Package downloads, `custom.el`, and
generated state are written there, never into the app bundle. Setting
`GLASSMACS_HOME` to an absolute path overrides this location. The development
launcher `scripts/glassmacs` retains its existing default,
`~/.config/glassmacs`.

On first use, install the optional ESS and document packages with
**Glassmacs → Install R & Document Packages…**. When an R, R Markdown, Quarto,
Sweave or Rd file opens without its mode, Glassmacs also offers this once per
session; nothing is downloaded without consent, and documents that opened in a
basic mode switch to the proper one after installation. The same installation
(`glassmacs-install-optional-packages`) can be run from Terminal; inside the
app the bootstrap defaults to the bundled Emacs and this home directory:

```sh
"/Applications/Glassmacs.app/Contents/Resources/Glassmacs/scripts/bootstrap"
```

Installation requires network access. It uses the isolated Glassmacs package
directory; startup itself does not install packages.

### Shell environment for Finder and Dock launches

Apps started from Finder or the Dock inherit launchd's minimal `PATH`
(`/usr/bin:/bin:/usr/sbin:/sbin`), which does not include CRAN R
(`/usr/local/bin`), Homebrew (`/opt/homebrew/bin`), MacTeX
(`/Library/TeX/texbin`) or Quarto. In graphical macOS sessions Glassmacs
therefore, after loading `custom.el`:

1. runs your login shell once (`$SHELL -l -i -c …` for sh-family shells,
   `-l` for fish, `-d` for csh/tcsh), which executes your shell startup files,
   and copies `PATH`, `MANPATH`, locale variables, `R_LIBS`, `R_LIBS_USER`,
   `TEXINPUTS` and `BIBINPUTS` (`glassmacs-shell-environment-variables`);
2. appends `glassmacs-standard-tool-directories` that exist but are missing
   from `PATH`, after the shell's own entries.

The shell gets `glassmacs-shell-environment-timeout` (5 seconds); on timeout
or failure Glassmacs warns and keeps the inherited environment plus the
standard directories. Set `glassmacs-import-shell-environment` to nil to skip
running the shell. `M-x glassmacs-diagnostics` shows the outcome, and
`M-x glassmacs-import-shell-environment` runs it again. This mirrors
Aquamacs's `mac-read-environment-vars-from-shell`.
R, Quarto, TeX, and other command-line tools remain separate dependencies. Set
`glassmacs-r-executable` in
`~/Library/Application Support/Glassmacs/custom.el` if R is still not found
after the shell environment import, for example:

```elisp
(setq glassmacs-r-executable "/opt/homebrew/bin/R")
```

`GLASSMACS_HOME` can also be set in the environment used to launch the app.
Native Quartz graphics are supplied by the installed R build; Glassmacs does
not add a graphics device or R execution backend. ESS remains responsible for
process readiness and evaluation. The documented split-prompt limitation is
unchanged.

### Document-opening preference

On macOS, interactive opens of ordinary documents use a new Emacs frame by
default; on other platforms they reuse the current frame. Run
`M-x glassmacs-set-document-opening-policy` to select and save one of:
`new-frame`, `new-tab`, or `reuse-current`. Emacs frames are macOS application
windows; the policy does not create a new frame for each buffer switch.
`new-tab` uses Emacs's built-in tab-bar support. The setting is saved through
Emacs Customize to `custom.el` in the Glassmacs data directory and restored on
the next launch. Special and interactive buffers, including help and ESS/R
process buffers, are not treated as documents by this policy.

### Native Lisp compilation

Glassmacs establishes its native-code policy twice: in the launcher's Emacs
`--eval` argument before loading `init.el`, and again at the beginning of
`init.el` before loading Glassmacs modules or initializing packages:

- `native-comp-jit-compilation` is set to nil, preventing asynchronous native
  compilation when `.elc` files load.
- `native-comp-enable-subr-trampolines` is set to nil. Emacs 31 defaults it to
  `t` independently of JIT; advice on a primitive could otherwise create a
  trampoline `.eln` under the first writable native load-path directory.
- `native-comp-eln-load-path` is replaced with only the running Emacs bundle's
  `Contents/Frameworks/native-lisp` directory, and only when the bundle's
  `Info.plist` and native-lisp directory are present. Outside the bundle
  (source checkouts run with another Emacs), only existing directories that
  the user cannot write are kept, such as a distribution's system
  `native-lisp` directory; user-writable caches such as `eln-cache` are
  dropped. The launcher's `--eval` policy and `init.el` implement this
  identically and must be kept in sync.

Consequently Glassmacs never loads user-writable `.eln` caches or `.eln` files
from its package directory. Ordinary `.el` and `.elc` packages still load via
the standard Emacs `load-path`. Explicit native compilation is not a supported
Glassmacs package-installation path; there is no environment-variable opt-in.
This policy changes only Glassmacs launches and does not modify ordinary GNU
Emacs configuration or behavior.

The bootstrap exports `MACOSX_DEPLOYMENT_TARGET=13.0` unless the launching
environment already supplies a recognized numeric macOS target at or above the
supported macOS 13 minimum. The selected value is inherited by Emacs and
native-compilation subprocesses. The SDK/compiler must still support an
explicitly selected version. This default avoids the observed invalid
`-mmacosx-version-min=18.0` generated by GCC 14.3 on the tested system; it does
not change the bundle's minimum OS.

The Developer ID signing script signs every nested Mach-O file, including
bundled `.eln` libraries, before signing Emacs and the outer app. It enables
the hardened runtime and passes no entitlements, leaving normal macOS library
validation enabled. Glassmacs does not modify signature verification, sign
runtime-generated libraries, or load generated user-cache artifacts. Whether
the signed Emacs process can load a bundled `.eln` under library validation
was verified in the Milestone 5 local record: one bundled native library loaded
from the signed app, and the isolated test home received no `.eln` cache files.
All bundled `.eln` signatures were also verified. This focused check does not
replace the interactive signed-app integration tests or prove every native
module is exercised.

## Launch and diagnostics

Launch `Glassmacs.app` from Finder, Spotlight, or the Dock. For terminal
diagnostics, the bundle bootstrap forwards its command-line arguments:

```sh
"/Applications/Glassmacs.app/Contents/MacOS/GlassmacsBootstrap" \
  --batch --eval '(princ emacs-version)'
```

Once Emacs starts, use `M-x glassmacs-diagnostics` and `M-x glassmacs-self-check`
(the in-app acceptance checks: native-code policy, literal text entry, file
following, environment import, spell checker, startup warnings and the menus
of the current buffer; it runs no programs and changes nothing), inspect `*Messages*` and
`*Warnings*`, and check package initialization errors. Bootstrap failures are
written to standard error; when launched from Finder, inspect them in Console
if available. To debug a build, run
`./scripts/validate-macos-app /path/to/Glassmacs.app` and inspect the Emacs
binary with `otool -L`.

## Signed-app integration test plan

Lifecycle, Dock artwork, native menus, and Cocoa keyboard delivery must be
tested in the Developer ID-signed, hardened-runtime app before these changes
are called complete. The plan intentionally does not weaken hardened runtime,
alter entitlements, or use a generated unsigned `.eln` as a workaround.

Build and verify the exact app under test, then sign and verify it with the
release signing script:

```sh
./scripts/build-macos-app
GLASSMACS_SKIP_EMACS_STARTUP=1 ./scripts/validate-macos-app build/Glassmacs.app
GLASSMACS_SIGN_IDENTITY="<Developer ID Application certificate SHA-1>" \
  ./scripts/sign-macos-app build/Glassmacs.app
./scripts/validate-macos-app build/Glassmacs.app
codesign --verify --deep --strict --verbose=2 build/Glassmacs.app
spctl --assess --type execute --verbose=2 build/Glassmacs.app
```

Use a dedicated macOS test account with fresh Glassmacs user data. Launch that
same signed bundle from Finder or LaunchServices (not a separately rebuilt
copy), and record macOS version, Emacs version, signing Team ID, bundle path,
and `codesign`/Gatekeeper results. For each lifecycle scenario, record visible
and hidden frame counts using `M-x list-frames`, Dock presence/artwork, and
relevant `*Messages*` or Console errors:

| Area | Integration steps | Pass condition |
| --- | --- | --- |
| Runtime icon | Launch from Finder; inspect the running Dock icon and app switcher. | Glassmacs artwork appears at runtime, not only in Finder's bundle listing. |
| Final-window lifecycle | Open two documents; close one, then close the final window; click the Dock icon. Repeat after a normal session restore. | Nonfinal close affects only its frame; the process and Dock item persist; reopen restores one usable frame without duplicates. |
| File/Window menus | Invoke New Document, Open, New Window, and document-opening choices from menus; verify their key equivalents; cancel a dirty-document close. | Commands follow their policy, Emacs menu items remain present, and canceled saves preserve edits. |
| Keyboard profiles | Switch Hybrid → Traditional → Hybrid from the menu; test Command-N/O/S/W/Q and Control/Meta prefixes in an ordinary buffer and ESS buffer. | Hybrid bindings work; Traditional restores prior bindings; profile indicator matches the selected setting after restart. |
| Cocoa quit | Quit from the native application menu and with ⌘Q, with clean and dirty buffers. | Both take the normal Emacs save/quit path, honor prompts, and terminate only after confirmation. |
| Signed native code | Open representative bundled Lisp modules and an allowed bundled `.eln`; inspect logs and the runtime-loaded library path. | No signature/library-validation failures and no unsigned generated cache `.eln` is loaded. |

Also repeat the keyboard checks with a non-US input source, verifying composed
characters and Option/Meta behavior. Record each result as **pass**, **fail**,
or **not run**; any failure in icon, reopen/frame counts, menu dispatch,
profile restoration, or bundled `.eln` validation blocks declaring macOS
runtime behavior complete. Do not change hardened-runtime policy to make this
test pass.

## Verification and limitations

**2026-10-29:** CI now also runs static checks of the packaged app
(architectures, build-machine references, permissions, code signature,
document types), checks that the app does not load the user's own
`~/.emacs.d` init files, and runs GUI scenarios against the packaged app
through LaunchServices (`macos-gui-acceptance` job). What each check covers,
how it is exercised, and what still needs a person is in the
[acceptance matrix](acceptance-matrix.md) and the
[manual checklist](macos-acceptance-checklist.md); the GUI job's summary and
artifact have the latest results. Building these checks found that the
bootstrap passed `-Q` as `argv[0]`, so builds before this fix
ignored `-Q` and loaded the user's `~/.emacs.d` init files and packages; the
bootstrap now passes the Emacs path as `argv[0]`.

Earlier, the macOS CI job validated build inputs, bundle structure and metadata, direct
Mach-O dependencies, Swift tests, batch startup, existing ERT tests, and app
relocation. These are **build and batch checks, not interactive GUI tests**.
The signed app was launched through LaunchServices during Milestone 5, but no
interactive GUI behavior was verified. Therefore none of the following are
claimed as verified: one coherent Dock/application-switcher identity after
`execv`, reopening, LaunchServices document delivery, multiple document opens,
policy-aware new-frame/new-tab behavior for Finder opens, save prompts,
menus/shortcuts, interactive ESS, multiple R sessions, source-buffer
targets/queues, editable history, local output suppression, or native Quartz
`plot(cars)`.

Before calling those behaviors verified, manually test on supported macOS:

1. Copy the app to `/Applications` and confirm Finder displays the Glassmacs
   icon.
2. Launch Glassmacs and confirm exactly one Dock icon displays Glassmacs
   artwork, not the GNU Emacs icon.
3. Close the final window and confirm the application remains in the Dock and
   menu bar without a visible window.
4. Click the Dock icon and confirm the existing editing frame returns. Create a
   new frame through `File → New Window`, close multiple frames in turn, and
   verify closing a nonfinal frame affects only that frame.
5. Press **⌘Q** and confirm Emacs quits normally, including any applicable
   unsaved-buffer prompts.
6. Open a file, edit it, save it, and confirm the saved contents are correct.
7. Open `.R`, `.Rmd`, `.qmd`, and `.Rnw` files from Finder, including paths with
   spaces and Unicode; open several documents and confirm no unintended
   duplicate Emacs instance and that the configured frame/tab policy is used.
8. With R and ESS installed, start multiple sessions, verify explicit
   source-buffer execution targets and queued commands, edit command history,
   exercise output suppression, and evaluate `plot(cars)` using the installed
   R's native Quartz device.
9. Check native menus and keyboard shortcuts, plus app startup after moving the
   bundle to a different directory.

Known limitations: local builds are unsigned by default; notarization requires
the developer's credentials and is not performed in CI; LaunchServices may
not select the app as default document handler; package versions are not locked;
R and optional command-line programs are not bundled; and GUI behavior remains
unverified until the manual checks above are completed. This milestone does
not add remote ESS, PTY output protection, or a new R backend.

Maintainers report a successful local Developer ID signing, notarization
acceptance, staple validation, and Gatekeeper assessment of the current
Apple-Silicon Emacs 31.1 app. This is a prior local result, not a result of the
mocked release tests or a promise that every future build is accepted.

The pinned input is a third-party Cocoa build of GNU Emacs. The builder retains
its bundle resources and license notices, but this CI artifact is not a formal
release: before broader redistribution, audit that exact build's patches and
provide the corresponding source and notices required by its licenses.

## Repeatable Alpha builds and bundled ESS

`scripts/build-macos-app` bundles a pinned ESS release (`macos/bundled-ess.env`: version, GNU ELPA URL and SHA-256) into `Contents/Resources/Glassmacs/site-lisp/ess`, byte-compiled, with `ESS-BUNDLE` recording the version. Glassmacs appends that directory to `load-path`, so `.R` files use `ess-r-mode` with no first-launch download. An ESS installed with `package-install` (or placed on `load-path` earlier) takes precedence over the bundled copy. `validate-macos-app` fails if ESS is missing or R mode does not activate from the bundle.

`scripts/update-build-sign [--ref COMMIT_OR_TAG | --branch NAME] [--no-pull] [--skip-tests] [--install]` pulls from GitHub, builds, validates, runs ERT (with the bundled ESS), Python and Swift tests, Developer ID signs last, re-validates, and writes a dated zip, SHA-256, info file and log to `build/artifacts/`. It needs a Developer ID Application identity (`GLASSMACS_SIGN_IDENTITY` or the first in the Keychain). Output is signed but **not notarized**.

### Notarization

`scripts/update-build-sign --notarize` runs `scripts/notarize-staple` after Developer ID signing: it submits a temporary ZIP with `xcrun notarytool submit --wait`, requires `Accepted`, preserves Apple's log in `build/artifacts/`, then runs `stapler staple`/`validate`, `codesign --verify --deep --strict` and `spctl --assess`. The distribution ZIP is created only afterwards, and its info file records the submission ID, status, signing authority, commit, ESS version and SHA-256. Without `--notarize` the ZIP is named `...-unnotarized.zip`. `--require-notarization` is the release mode (implies `--notarize`, refuses `--skip-tests`). Credentials live only in the Keychain: run `xcrun notarytool store-credentials glassmacs-notary` once (or pass `--notary-profile NAME` / set `GLASSMACS_NOTARY_PROFILE`). A rejected submission fails the build and produces no ZIP.

## Distribution releases

For versioned Developer ID signing, notarized DMGs, release evidence and
publication, see [macOS distribution candidates](macos-distribution.md).

## Runtime capability inventory (EP-01)

Run `M-x glassmacs-show-build-capabilities` in Glassmacs to inspect the
running Emacs build. For machine-readable evidence, evaluate
`(glassmacs-build-capabilities-json)` in the same process, or run
the packaged executable in batch mode with the Glassmacs init loaded:

```sh
APP=/Applications/Glassmacs.app
GLASSMACS_HOME="$(mktemp -d)" "$APP/Contents/MacOS/Emacs" -Q --batch \
  -l "$APP/Contents/Resources/Glassmacs/init.el" \
  --eval '(princ (glassmacs-build-capabilities-json))'
```

The report distinguishes runtime availability probes from advertised build
flags and API presence. It does not run native compilation, load external
modules, test TLS connections, inspect user files, or establish GUI
acceptance. Native JIT and trampoline policy remain unchanged. Record the
report separately for each architecture and artifact; do not infer Intel
results from an ARM64 run. Compare against the same Emacs Plus version
before deciding whether an upstream capability is missing. This is an
inventory, not a release certification.
