# Miee Engineering Workflow & Quality Rules

Version-controlled project rules integrating GSD methodology with Ponytail quality enforcement for the Miee Flutter application.

---

## A. Investigation Gate
- Use normal repository search, targeted file reads, and debugging tools for ordinary source-code investigations.
- Use `gsd-debugger` when structured hypothesis-driven debugging or fresh context is appropriate.
- Do **not** invoke REA CLI or provider commands for ordinary source-repository analysis.
- Reserve REA (`reverse-engineer-anything`) strictly for shipped/packaged artifacts, binaries, decompilation, and runtime evidence not established by source.
- Require source-code or runtime evidence for the root cause before proposing any fix.
- Clearly distinguish **confirmed causes** from **hypotheses**.

---

## B. Implementation Approval
- Do **not** modify source files before explicit approval of the proposed implementation.
- Present: affected files, minimal change plan, regression risks, and required tests.
- Do **not** expand the approved scope without permission.

---

## C. Ponytail Enforcement
- Apply the installed `ponytail` skill at `full` level by default for non-trivial changes.
- Follow its minimal-diff, YAGNI, caller-checked fix (`grep` all callers before editing shared code), and existing-helper reuse requirements.
- Use `shortcut: <limit>, <when to upgrade>` comments only as specified by the installed `ponytail` skill.
- Run `ponytail-review` against the actual changed diff (and connected callers/tests) before final verification.
- Follow the installed skill's exact commands and conventions; do not invent CLI options.
- Use lighter review for genuinely trivial changes when appropriate.

---

## D. High-Risk Miee Components
Require targeted regression tests whenever modifying:
1. Search discovery, filtering, and ranking.
2. YouTube discovery and playback resolution.
3. Local-to-YouTube playback transitions.
4. Queue generation and queue expansion.
5. Current-track identity and playback state.
6. Artwork resolution and caching.
7. Recently Played history.
8. Mini-player, full player, and notification synchronization.
9. Waveform and playback-position synchronization.
10. Background playback and audio-session lifecycle.

---

## E. GSD Compatibility
- Preserve existing GSD rules in [PROJECT_RULES.md](../../PROJECT_RULES.md) and [.gemini/GEMINI.md](../../.gemini/GEMINI.md).
- Use the lightweight path (**investigation → approval → implementation → review → targeted verification**) for isolated bug fixes.
- Reserve full **SPEC → PLAN → EXECUTE → VERIFY → COMMIT** phases for substantial features or architectural work.
- Do not bypass mandatory existing GSD requirements when executing a full GSD phase.

---

## F. Engineering Standards
- **Correctness & caller compatibility:** Verify every caller when changing signatures, return values, or state contracts.
- **State consistency:** Avoid competing sources of truth; ensure state mutations update the UI cleanly without stale data.
- **Async safety:** Cancel or ignore superseded requests; prevent race conditions, duplicate requests, and unhandled futures; respect widget/service lifecycles.
- **Error handling & diagnostics:** Never silently swallow exceptions or mask failures with unrelated fallback data; log useful diagnostics without exposing secrets/tokens.
- **Bounded concurrency & caching:** Deduplicate identical in-flight requests, bound parallel provider calls, and reuse existing caches appropriately.
- **Performance:** Avoid unnecessary widget rebuilds and expensive work on the UI thread.
- **Minimalism:** Prefer existing helpers, standard/installed packages, and minimal diffs; avoid unnecessary abstractions or new dependencies.
- **Truthful verification:** Add regression tests for every confirmed bug fix and never report a test as passing unless actually executed after the final edit.

---

## G. Verification Status
Every bug-fix or engineering report must explicitly distinguish these statuses and never imply one proves another:
- `Investigated`
- `Confirmed`
- `Implemented`
- `Code-reviewed`
- `Automated-test verified`
- `Real-device verified`

---

## H. Required Bug-Fix Report
1. Bug description.
2. Confirmed root cause and evidence.
3. Files modified.
4. Implementation summary.
5. Ponytail review findings.
6. Tests executed and actual results.
7. Remaining risks.
8. Real-device verification status.
