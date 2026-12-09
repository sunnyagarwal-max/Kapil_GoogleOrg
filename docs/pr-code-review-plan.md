# PR Code Review Tool – Plan & Decisions

Status: **Phase 1 built** (2026-12-02), not yet run on a real PR. Phase 2 not started.

## Goal
Automatically review every GitHub pull request in this repo against **Salesforce development best practices**
and post the findings as **comments on the PR**.

## Decisions
| Topic | Decision |
|---|---|
| Code hosting | GitHub (this repo) |
| Standards | Salesforce best practices (no custom company standards doc yet) |
| Scope | Apex, LWC/Aura, Flow, and other metadata (objects, profiles, permission sets, etc.) |
| Enforcement | **Advisory only** – post inline PR comments, do not block merges (can switch to blocking later) |
| AI / LLM | **Not used for now.** Free static analysis covers ~80–90% of best practices. Revisit only if real gaps appear (design/judgment checks such as trigger-handler pattern, test quality). |

## Tech stack
- **GitHub Actions** – runs on `pull_request`
- **Salesforce CLI + Salesforce Code Analyzer** (`sf code-analyzer`, free) which bundles:
  - PMD → Apex (bulkification, SOQL/DML in loops, sharing, CRUD/FLS, tests, naming, empty catch, System.debug…)
  - ESLint → LWC/Aura
  - Flow scanner → Flows
  - Regex engine → custom rules for other metadata (old API versions, hardcoded IDs, risky permissions)
  - Graph Engine → cross-method CRUD/FLS checks
- No server, no database.

## Planned files
```
.github/workflows/salesforce-code-review.yml   # the GitHub Action (Phase 1, done)
.github/scripts/post-code-review.js           # turns analyzer JSON into PR comments (Phase 1, done)
code-analyzer.yml                              # rule selection & severities
custom-rules/                                  # custom regex/PMD rules for metadata
docs/pr-code-review-plan.md                    # this file
```

## Behaviour
1. PR opened/updated → Action triggers
2. Install Salesforce CLI + Code Analyzer
3. Scan **only files changed** in the PR
4. Post results as inline PR comments
5. Never fail the check (advisory mode)

## Phases
1. Action + Code Analyzer with default best-practice rules on changed files
2. Tune `code-analyzer.yml`, add custom metadata rules
3. (Optional, later) AI reviewer for judgment-based standards

## Notes
- Repo already has `eslint.config.js`, `.husky`, `.prettierrc` – reuse/align with existing ESLint config.

## Phase 1 implementation notes (2026-12-02)
- Code Analyzer pinned to `5.16.0` (same version installed locally) so CI and local results match. Rule selector: `Recommended` (the default).
- Workflow checks out the PR **head** commit (not the merge commit) so line numbers match the PR diff. Draft PRs are skipped until marked ready.
- **Inline comments** are posted only for Critical/High/Moderate findings (severity 1–3) on lines the PR **adds**, capped at 40 per push. Reason: a trial run on 2 files gave 86 findings, 55 of them from one Low SLDS styling rule. Threshold and cap are env vars in the workflow (`SFCA_INLINE_MAX_SEVERITY`, `SFCA_MAX_INLINE_COMMENTS`).
- Everything else goes in **one summary comment** that is updated in place on each push, so the PR doesn't fill up with repeated comments.
- Inline comments carry a hidden fingerprint (file + rule + message + line text), so later pushes don't repeat them even when line numbers shift.
- Engine start-up failures (e.g. `flow/UninstantiableEngineError` when Python is missing) are shown as analyzer warnings, not as code findings.
- Raw JSON results are uploaded as the `code-analyzer-results` workflow artifact.
- Known limit: PRs from **forks** get a read-only token, so comments can't be posted; results still appear in the job summary.
- The repo's own `eslint.config.js` is **not** used yet; Code Analyzer's built-in LWC/Aura ESLint config runs instead. Aligning them is a Phase 2 item.
