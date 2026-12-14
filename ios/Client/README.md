# Glassmacs Mobile Core (Swift Package)

This Swift Package is a testable, Foundation-only iOS/iPadOS client model for the experimental contract in ../Protocol. It is not an app target and contains **no network transport**, account credentials, source execution, embedded Emacs or R, or production persistence. No App Store readiness is implied.

Run with `cd ios/Client && swift test` using a compatible Swift 5.9+ toolchain. The package has zero external dependencies, so its contract tests can also run on macOS or Linux. The eventual iOS app will use SwiftUI/UIKit and Files document pickers, separate from this model.

Swift command validation does not calculate the payload SHA-256 itself: the caller must calculate it from the exact UTF-8 bytes and the authenticated host must verify it. The Python model verifies that invariant. A production mobile sender must supply a tested hashing adapter before network submission is enabled. Untrusted on-wire identifiers must be decoded and validated; convenience memberwise Codable decoding alone is not an authorization boundary.

The package encodes source-vs-execution identity, no-silent-overwrite conflict decisions, incarnation-aware event replay and the distinction between a prompt return and verified execution success. This intentionally leaves SSH identity/authentication, persistence, file coordination, R process management, logs and lifecycle enforcement to subsequent slices.
