<!-- PROJECT_ID: re-inviska | REPO: Re.Inviska -->
Guardrail: Every coding/implementation prompt (any prompt that edits files, writes code, or runs builds/tests) must begin with a matching `PROJECT_ID: re-inviska` on Line 1. If `PROJECT_ID` is missing or does not match `re-inviska` on such a prompt, STOP IMMEDIATELY without reading files, editing code, or running commands, and reply ONLY with: `WRONG PROJECT: Prompt targets <X>, but this workspace is re-inviska.` Do NOT trigger this guardrail on pure planning, brainstorming, or Q&A prompts.

# CLAUDE.md

Entry point for Claude Code in **Re:Inviska**. The project contract is imported below and is the
source of truth; do not duplicate its rules here.

- Project contract (constraints, v1.2.0 allowlist, security invariants, license hygiene, stop triggers, work log): @AGENTS.md
- Code map (linked, never inlined): [`docs/FILE-MAP.md`](docs/FILE-MAP.md)

## How to Work Here

1. **Check the coding-only tripwire first.** Line 1 of every coding/implementation prompt (editing files,
   writing code, or running builds/tests) must be `PROJECT_ID: re-inviska`; otherwise reply only with the
   `WRONG PROJECT` line above. Do not trigger it on pure planning, brainstorming, or Q&A prompts.
2. **Read `docs/FILE-MAP.md` first when locating unfamiliar files or symbols** (skip only when exact target
   paths or a stack trace are given). Never inline `docs/FILE-MAP.md`; keep the root map at ~60–100 lines
   (or a ~50–70 line root index linking to per-subsystem `FILE-MAP.md` files), splitting out sub-maps rather
   than dropping entries as files grow.
3. **Respect scope and FOSS hygiene.** Edit only the files the prompt allows (see *Stop & Escalation Triggers*
   in `AGENTS.md`). Never clone or browse raw external GPL repositories during coding runs; rely only on
   distilled `docs/reference/<feature>.md` specs (MIT projects and public specs like RFC 9559 may be
   referenced directly). Keep zero third-party Swift packages, no SwiftData, and honor the v1.2.0 allowlist
   (`mkvpropedit` behind dry-run diff + confirmation for Language/Default/Track Name/Forced; Apple SDK
   frameworks including `CoreText`, `UserNotifications`, `AppIntents`, `AVFoundation`).
4. **Navigate with `swift-lsp`, not broad greps.** Use go-to-definition, find-references, document/workspace
   symbols, and LSP diagnostics to locate code, then open only the files you need. Use text search only for
   non-Swift files or literal strings. If LSP results look stale, treat `swift build --build-tests` as the
   authoritative diagnostic.
5. **Use the Swift skills when present:** `swift-swiftui` and `swift-concurrency-pro` for Swift 6 strict
   concurrency and value-type design; `swift-testing-expert` for tests (`@Test(arguments:)`, `#require`,
   parallel-safe isolated state). Do not rewrite passing v1.0.0 tests unless fixing a shared-state bug.
6. **Verify at the right speed.** Focused `swift test --filter "…"` plus `swift build`, zero warnings. Build
   `.app` / `.dmg` or screenshots only when the milestone is about packaging, release, or screenshots.
7. **Log the milestone.** Append one row to `/.llm-work-log.md` (git-ignored) using the schema in `AGENTS.md`.
8. **Commit directly on `main`, never push.** Create a local checkpoint commit directly on `main` (no feature
   branches) only after verification passes and `git status` shows the work log is ignored. Pushing, tagging,
   and releases require an explicit instruction.
