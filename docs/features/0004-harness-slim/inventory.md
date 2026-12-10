# Harness inventory — 2026-12-11

Goal: cut the Claude Code + Codex harness down to a minimum. Mark each row KEEP / CUT / TRIM.
Cost: **ctx** = in context every session · **trig** = loaded only when triggered · **out** = runs outside context.
Owner: **cz** = chezmoi · **meta** = Metacognition installer · **3p** = third-party installer · **acct** = account/vendor.

## A. Always-on instructions
| # | Component | Cost | Owner | Notes |
|---|---|---|---|---|
| 1 | `~/AGENTS.md` `operating_frame` | ctx | cz | Claude Code 2.1.341 deduplicates the symlink to the same file. [Instruction loading](https://code.claude.com/docs/en/memory#remove-an-earlier-agentsmd-workaround). Codex loads it through `~/.codex/AGENTS.md`. |
| 2 | `change_discipline` | ctx | cz | |
| 3 | `implementation` | ctx | cz | |
| 4 | `code_investigation` | ctx | cz | |
| 5 | `document_brevity` | ctx | cz | |
| 6 | `context_engineering` + `prompt_engineering` triggers | ctx | meta | Tell the agent to load the KB skills (#22). |
| 7 | `compaction` + `handoff` | ctx | meta | The same content as the `compact-focus` and `handoff` skills (#23). |

## B. Claude Code settings / hooks
| # | Component | Cost | Owner | Notes |
|---|---|---|---|---|
| 8 | OTEL telemetry env + Codex `[otel]` | out | company (zeroops) | Probably required by the company. |
| 9 | zeroops `install.sh --reconcile` SessionStart (Claude + Codex) | out | company | Codex `hooks.json` also has a stray `_SessionStart_` duplicate. |
| 10 | Orca agent hooks on ~17 events (Claude + Codex) | out | 3p (Orca) | Only needed if you use Orca. |
| 11 | `chezmoi-guard.sh` (Edit/Write) | small ctx | cz | Adds "This file is chezmoi-managed." |
| 12 | `gh-comment-attribution.sh` (gh + GitHub MCP) | out | cz | 176 lines; enforces the attribution footer. |
| 13 | `dispatch-model-choice.sh` (Agent/Workflow) | small ctx | cz | Echoes back the model/effort choice for each dispatch. |
| 14 | `statusline.sh` | out | cz | 274 lines. |
| 15 | Settings knobs: `includeGitInstructions:false`, `alwaysThinking`, `effortLevel` + per-model `modelSettings`, `advisorModel`, `autoCompact`/`idleCompaction`, auto permission mode | — | cz/manual | The `modelSettings` table holds stale model ids. |

## C. Plugins / MCP / connectors (tool-list weight)
| # | Component | Cost | Owner | Notes |
|---|---|---|---|---|
| 16 | `compound-engineering` plugin (Claude) + `~/.codex/agents/compound-engineering` | ctx (~45 agent types + ~30 skills) | 3p | The largest single contributor. |
| 17 | Official plugins: figma, slack, atlassian, bigquery-data-analytics, github, php-lsp, kotlin-lsp | ctx | acct | |
| 18 | `dducks` plugin | ctx | 3p (socar) | |
| 19 | User MCP: bigquery, google-workspace, loki, slack. T3 supplies chrome-devtools. | deferred | manual (`~/.claude.json`) | Overlaps with #17 and #20 (Slack ×3, BigQuery ×2, Google ×2). |
| 20 | User MCP: aws-mcp-dev, aws-mcp-prod, dbhub, kubernetes-mcp-server | — | manual | **All four fail to connect.** |
| 21 | claude.ai connectors: Datadog (~400 tools), Atlassian, Gmail, Drive, Slack, Docs, Data, Meetings, plus ~29 unauthenticated | deferred names | acct | Managed in claude.ai settings, not locally. |

## D. Skills (`~/.agents/skills`, symlinked into `~/.claude/skills`; Codex reads `~/.agents/skills`)
| # | Component | Cost | Owner | Notes |
|---|---|---|---|---|
| 22 | 7 knowledge-base skills (context-eng, prompt-eng, agent-arch, agent-runtime, eval-obs, skill-design, tool-design) | trig | meta | |
| 23 | `compact-focus`, `handoff` | trig | meta | Duplicate #7. |
| 24 | `metacognition-freshness`, `metacognition-maintenance` | trig | meta | Upkeep for the Metacognition framework itself. |
| 25 | Review set: `code-review-mp` (cz), `requesting-`/`receiving-code-review` (npx) | trig | mixed | Overlaps built-in `/code-review` and `ce-code-review`. |
| 26 | `grill-me` (cz), `grilling` (npx) | trig | mixed | Two versions of the same skill. |
| 27 | Explainers: `illustrated-explainer` (cz), `eli5` (npx), `archify` + `archify-pr` (npx, 3.4k+1k words), `software-digest` + `-ko` (cz, ~2.6k words each) | trig | mixed | Overlapping explainer and page skills. |
| 28 | Korean writing: `ko-quality` (cz), `humanizer`, `style-guide`, `grammar-checker` (npx) | trig | mixed | |
| 29 | Utilities: `chezmoi-freshness`, `grpcurl` (cz), `find-skills`, `local-search`, `orchestration` (Orca) | trig | mixed | |
| 30 | **18 broken symlinks**: `leanplan-*` ×9, `ss-*` ×9 | — | manual | Their targets are gone. |
| 31 | `~/.claude/skills/synced/`, `.trash/` | — | Claude app | Synced from claude.ai. |
| 32 | `run_after_npx-skills.sh` + `.skill-lock.json` | — | cz | The installer for the npx skills. |

## E. Codex-only
| # | Component | Cost | Owner | Notes |
|---|---|---|---|---|
| 33 | `config.toml` defaults (model, effort, approval, sandbox) | — | cz (partial) | |
| 34 | `features.memories` + `[memories]` generate/use | ctx | manual | |
| 35 | MCP: `github`, `openaiDeveloperDocs`, `node_repl` | deferred | manual/app | |
| 36 | Bundled plugins (browser, computer-use, chrome, visualize, documents, pdf, spreadsheets, presentations, template-creator, codex-app-tools) | ctx | Codex app | |
| 37 | Skills in `~/.codex/skills`: `aicc-storage-cleanup`, `device-storage-cleanup` | trig | manual | |
| 38 | `~/.codex/rules/default.rules` | ctx? | manual | |
| 39 | ~45 `[projects.*]` trust entries, `config.toml.bak*` ×6 | — | Codex | Housekeeping only. |

## F. Session-injected (not removable locally)
T3 Code orchestration and pull-request instructions, Claude memory dir, auto-mode text, and `/advisor`. These are listed for completeness; they are toggled in the T3 app or in Claude Code.
