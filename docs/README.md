# Glassmacs documentation

> **Document ID:** DOC-NAV  
> **Status:** Informational  
> **Owner:** Glassmacs maintainers  
> **Last reviewed:** 2026-11-26  
> **Coverage:** Documentation navigation  
> **Supersedes:** None

The existing [documentation index and authority register](index.md) (**DOC-INDEX**) remains the canonical source for document ownership, status and scope. The [documentation governance policy](documentation-governance.md) (**DOC-GOV**) defines lifecycle and metadata. The [documentation change register](documentation-changelog.md) (**DOC-CHANGELOG**) records authority changes. This page is a short navigation guide, not a second authority register.

## Getting started

- [Project README](../README.md) — overview, development status and build instructions.
- [macOS application](macos-launcher.md) — packaging, installation and platform requirements.
- [R workflows](r-workflows.md) — ESS and research tools.
- [Keybindings](keybindings.md) — keyboard profiles.
- [Architecture](architecture.md) — component boundaries and intended design.
- [Acceptance matrix](acceptance-matrix.md) — implementation and verification evidence.
- [Historical November 2026 private validation candidate handoff](validation-candidate-2026-11-26.md) — frozen source SHA, scope, evidence and nonpublication gates; not authority for later integrations.
- [Research-document integration acceptance](research-document-integration-acceptance.md) — repeatable real-render, packaged Mac and SSH acceptance with evidence requirements.
- [Private GUI candidate 34708add](validation-candidate-34708add-gui-report.md) — dated operator-reported 14/17 GUI validation record and remaining gates; **not** release certification.
- [Contributing](../CONTRIBUTING.md) — contributor workflow.
- [Development](development.md) — build and test details.

## Research philosophy and website copy

- [R beyond the IDE: historical and product rationale](website-r-beyond-ide.md) — sourced history of pre-RStudio research computing, balanced integrated IDE tradeoffs, base R/tidyverse discussion and the boundaries of verified Glassmacs features.
- [Public website article](../website/src/pages/r-beyond-the-ide/index.astro) — visitor-facing companion to the editorial source; linked from the homepage.

## Linked presentation integration (PR #98)

- [Implementation and verification record](linked-presentation-implementation-record.md) — completed source changes, runtime invariants, CI evidence and unresolved native GUI gates.
- [Candidate failure and remediation ledger](linked-presentation-candidate-triage.md) — false-green ERT, 16 failing assertions, GUI findings and acceptance blockers.
- [Copilot candidate handoff](copilot-candidate-handoff.md) — exact-SHA macOS build, packaged GUI harness, manual test matrix, candidate archive and evidence requirements.
- [Execution plan](linked-presentation-execution-plan.md) — stage history and integration constraints.

## Reference system

The [authority register](index.md) defines stable `DOC-*` IDs. The [machine-readable registry](registry.toml) supports automated identity/path checks but does not supersede the authority register. Use [governance](documentation-governance.md) for status and review conventions. GitHub CI tests code and packaging; native GUI acceptance is performed locally on a Mac.
