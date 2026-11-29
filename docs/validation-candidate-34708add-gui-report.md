# Private candidate 34708add — physical Mac GUI retest record

> **Document ID:** DOC-CANDIDATE-GUI-34708ADD  
> **Status:** Informational — operator-reported evidence; not independently audited  
> **Owner:** Glassmacs maintainers  
> **Effective date:** 2026-11-28  
> **Last reviewed:** 2026-11-28  
> **Coverage:** GUI-automation observations for one private ad-hoc-signed candidate  
> **Supersedes:** None

## Exact candidate and evidence custody

- **Repository:** `jmping/Glassmacs`.
- **Source SHA:** `34708add05b542c55e65069421d6912ae9489fef`.
- **Relevant draft integration:** [PR #112](https://github.com/jmping/Glassmacs/pull/112).
- **Source-matched CI:** [run 46204193490](https://github.com/jmping/Glassmacs/actions/runs/46204193490), all four jobs successful; CI application artifact `15286658347`.
- **Physical Mac report location supplied by operator:** `build/candidate-34708add/source/build/validation/report.md`. This is a path on the testing machine, **not a repository artifact**, and its contents were not independently imported into GitHub during this record.
- **Binary SHA-256 and uploaded raw evidence:** not recorded here. Do not infer binary identity from the Git revision alone.
- **Distribution:** private, ad-hoc signed, not installed or published. This test did **not** demonstrate Developer ID signing, notarization or Gatekeeper acceptance.

## Operator-reported results

The operator reported that the full automated GUI suite produced **14 PASS and 3 NOT RUN**. Each of four formerly failing scenarios passed **5 out of 5 serial repetitions**:

| Previously failing scenario | Reported outcome | Important limit |
| --- | --- | --- |
| `quit-with-unsaved-document-asks` | 5/5 PASS | Automated Mac interaction, not comprehensive human review |
| `dynamic-menu-shortcut-labels` | 5/5 PASS | Native menu/profile interaction under test |
| `last-window-close-and-dock-reopen` | 5/5 PASS | Retest evidence should distinguish a physical Dock click from Apple Event fallback |
| `fullscreen-close-and-reopen` | 5/5 PASS | Physical Mac automated interaction |

A separate application relaunch check reportedly confirmed that the chosen keyboard profile persisted.

**Three scenarios were NOT RUN:** `user-emacs-init-is-not-loaded`, `research-document-concurrent-real-render`, and `package-offer-declined-installs-nothing`. These cannot be treated as passes, even though related source-level or CI checks exist.

The report describes automated interactions on a physical Mac, **not** a complete human-acceptance pass. No clean-machine, Intel, signed/notarized, or live packaged ESS/R claim follows from these results.

## Next exact-head acceptance gates

The next source revision must not inherit physical-Mac PASS from `34708add` by implication. Before declaring a new private beta candidate, capture its own app SHA-256 and GUI results.

1. **Re-run the three previously unexecuted scenarios**. The user-init test must not touch the operator's real `~/.emacs.d`; the optional-package test must not remove bundled ESS or download packages merely to prove a refusal. Record simulation separately from an actual absent-ESS build.
2. **Run live packaged R/ESS** in the Cocoa app and inspect R-console startup, queued source evaluation, independent console placement, Quartz graphics, error handling and shutdown. Linux R/ESS CI alone is insufficient.
3. **Run real research-document rendering** with Rscript, rmarkdown and Pandoc available from the app's actual LaunchServices environment. Verify two independent jobs, logs, outputs and remembered-output associations; validate Quarto, Sweave, PDF preview and Shiny separately when available.
4. **Distribution:** Developer ID sign the *final unmodified app*, verify nested helpers and Mach-O files, notarize, staple, make a private installer, and test Gatekeeper on a different account/machine. Ad-hoc signing is not release signing.
5. **Compatibility:** verify native Apple Silicon and native Intel launches (not Rosetta alone) where hardware is available; report untested macOS versions and machines as NOT RUN.
6. **Human acceptance:** observe at least one sustained academic editing/R/document workflow, and record bugs, recovery behavior and window focus rather than equating automated PASS with usability acceptance.
7. **Release obligations:** inspect matching upstream GNU Emacs/ESS/source and redistribution requirements before making public downloadable binaries.

## Go/no-go policy

- **Known-good GUI baseline:** the observed `34708add` private candidate, subject to the evidence-custody caveat above.
- **Next candidate:** development and CI may proceed on a *new branch*. An exact-head Mac retest is required after changes.
- **Public beta or signed DMG:** **NOT AUTHORIZED** on these results alone.
- **Main merge:** separate explicit decision; neither CI nor this record is approval.
