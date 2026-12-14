# Glassmacs Mobile document editor shell

First native iOS/iPadOS UI slice, stacked on the Foundation-only Swift contract package. This is **not a connected R application**. Its Run button is intentionally disabled until a host-authenticated execution target and exact source-revision verification exist.

- Uses SwiftUI DocumentGroup / FileDocument for Apple Files provider-managed UTF-8 plain-text files; R files exposed as plain text by their file provider can open and save under the provider's normal document coordination.
- Source is edited with code-safe settings: no autocorrection or automatic capitalization.
- iPad regular-width layout shows source and a disconnected-console pane; compact iPhone layout switches panes.
- Source contents are never uploaded or executed when opened. Does not implement SFTP, SSH, persistent R, cloud provider reconciliation, syntax highlighting, or verified conflicts.
- **Data-loss limitation for the prototype:** non-UTF-8 and other file encodings are refused rather than converted; a future provider-conflict diff/recovery layer and preservation of newline encodings remain required before research acceptance.
- A manually generated Xcode project (not checked in) can be created with XcodeGen: `cd ios/App && xcodegen generate`. Build for a generic iOS simulator through Xcode. Physical device, file-provider and accessibility testing remain required.

Release status: experimental source and build scaffolding only. No provisioning, TestFlight, entitlement or App Store submission.
