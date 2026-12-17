<!-- PROJECT_ID: re-inviska | REPO: Re.Inviska -->
Guardrail: Every prompt must begin with a matching `PROJECT_ID: re-inviska` on Line 1. If `PROJECT_ID` is missing or does not match `re-inviska`, STOP IMMEDIATELY without reading files, editing code, or running commands, and reply ONLY with: `WRONG PROJECT: Prompt targets <X>, but this workspace is re-inviska.`

# CLAUDE.md

Entry point for Claude Code in **Re:Inviska**. The project contract and code map are imported below;
they are the source of truth. Do not duplicate their rules here.

- Project contract (constraints, security invariants, release rules, stop triggers, work-log schema): @AGENTS.md
- Code map (`Layer → File Path → Key Symbols / Responsibilities`): @docs/FILE-MAP.md

## How to Work Here

1. **Check the tripwire first.** Line 1 of the prompt must be `PROJECT_ID: re-inviska`; otherwise reply only with
   the `WRONG PROJECT` line above.
2. **Respect the prompt's scope.** Edit only the files it allows. If a fix needs an out-of-scope file, stop and say so
   (see *Stop & Escalation Triggers* in `AGENTS.md`).
3. **Navigate with `swift-lsp`, not broad greps.** Use go-to-definition, find-references, document/workspace symbols,
   and LSP diagnostics to locate code, then open only the files you need. Start from `docs/FILE-MAP.md` to pick the
   file. Use text search only for non-Swift files or literal strings (keys, log text). If LSP results look stale
   (errors that `swift build` does not reproduce), refresh the index and treat `swift build --build-tests` as
   the authoritative diagnostic.
4. **Use the Swift skills when present:** `swift-swiftui` and `swift-concurrency-pro` for Swift 6 strict concurrency and
   value-type design; `swift-testing-expert` for tests (`@Test(arguments:)`, `#require`, parallel-safe isolated state).
   Do not rewrite passing v1.0.0 tests unless fixing a shared-state bug.
5. **Verify at the right speed.** Focused `swift test --filter "…"` plus `swift build`, zero warnings. Build `.app` / `.dmg`
   or screenshots only when the milestone is about packaging, release, or screenshots.
6. **Log the milestone.** Append one row to `/.llm-work-log.md` (git-ignored) using the schema in `AGENTS.md`.
7. **Commit locally, never push.** Create a local checkpoint commit on the milestone branch (for example
   `feat/v1.1.0`) only after verification passes and `git status` shows the work log is ignored. Pushing, tagging,
   and releases require an explicit instruction.
