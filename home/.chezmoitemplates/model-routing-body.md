# model-routing

Select a provider and model tier for an authorized delegation, review, or user recommendation. Works in both multi-provider harnesses (such as T3 Code) and standalone native sessions (Claude Code, Codex, Antigravity).

*Last verified: 2026-12-22. Dollar figures below are standard short-context API list prices per million input/output tokens, not direct measures of subscription quota. Primary references: [Anthropic pricing](https://platform.claude.com/docs/en/about-claude/pricing) · [Anthropic model selection](https://platform.claude.com/docs/en/about-claude/models/choosing-a-model) · [OpenAI pricing](https://developers.openai.com/api/docs/pricing.md) · [OpenAI model selection](https://developers.openai.com/api/docs/guides/model-selection) · [Antigravity models](https://antigravity.google/docs/models) · [Gemini API models](https://aistudio.google.com/docs/models).*

## Ground Rules

1. **Explicit user choice wins.** Never silently switch away from a provider or model the user asked for. If the requested option is unavailable, say so and stop instead of falling back unasked.
2. **Advisory only — not authorization to spend.** This guide informs a choice; it is not a user request for higher effort, a costlier model, or extra agents. Follow the harness's rules on spending, permissions, and delegation.
3. **Check live availability once before delegating.** In a multi-provider harness, inspect live capabilities once per thread before the first delegation (for example, `orchestrator_capabilities` in T3 Code). In a native session, use the subagent tool's model list. A provider counts as available only when exposed by the harness's delegation tool—never by shelling out to installed CLIs (`claude`, `codex`, `agy`). If the live catalog shows a newer model generation not listed here—or no longer includes a listed model—flag the drift to the user along with the `Last verified` date before relying on the tables below.
4. **Reference answer vs. live launch.** If answering a question, or if the current session exposes no model-selection control, give the recommendation (or suggest a switch to the user) without modifying the session. When launching a child agent, pass the exact model ID and option names from the live tool schema.
5. **Effort discipline.** Leave effort at the harness default unless the task warrants changing it and harness rules permit. Defaults vary by model (for example, in T3 Code, Sol defaults to `low`, Astra and Opus 5.6 to `medium`, and Gemini models to `high`), so set effort explicitly when overriding. Use `persistent` (Astra only), `ultra` (Codex: Astra/Sol/Terra), or `ultracode` (Claude boolean option, not an effort level) only when the user explicitly asks; `ultra` and `ultracode` can spawn subagents.
6. **Prefer first-party clients.** Route Claude to `claudeAgent`, GPT to `codex`, and Gemini to `antigravity`. Cross-host only for quota spillover or a client capability the first-party provider lacks, subject to Rule 1.

## Cross-Provider Routing

Personal routing preferences when multiple providers are exposed by the harness. In a single-provider native session, skip this table and use only your provider's section under Per-Provider Tiers.

| Workload | Primary | Fallback | Preference Rationale |
|---|---|---|---|
| Interactive coding, refactoring, architecture & design drafting, UI/spatial work | **Claude** (`Claude Opus 5.6`) | **Claude** (`Claude Sonnet 5.6`) | Preferred daily driver for coding quality, architectural restraint, and UI/spatial awareness. |
| Long autonomous runs, autonomous implementation from a finished spec, large code migrations, tough systems debugging, strict code/PR review | **Codex** (`GPT-6.3 Astra`) | **Codex** (`GPT-6.2 Sol`) or **Claude** (`Opus 5.6`) | Preferred for disciplined spec execution and migrations, strict bug-hunting, and Astra's `persistent` mode when requested. Opus 5.6 is also built for long-running agentic coding. |
| Adversarial design & security red-teaming (trust boundaries, failure modes, vulnerabilities) | **Antigravity** (`Gemini Carbon`, `high`) | **Codex** (`GPT-6.3 Astra`) | Preferred for defensive security reasoning and exhaustive edge-case checking; explicitly constrain Carbon against over-engineering and verbosity. |
| Heavy mixed-document & very-long-context synthesis (PDFs, spreadsheets, decks, audio/video) | **Antigravity** (`Gemini Neon`) | **Claude** (`Claude Opus 5.6`) | Antigravity reads docs/decks, spreadsheets, audio, and video natively; Claude `Opus 5.6` covers images, PDFs, and flat 1M API context (no native audio/video). Neon does not generate images itself—check for an image-generation tool or subagent separately. |
| Mechanical multi-file refactors & authorized parallel sweeps / quota offloading | **Antigravity** (`Orchestrator (Neon)` or `Gemini Helium`) | **Codex** (`GPT-6.2 Sol`) | `Orchestrator (Neon)` splits planning and fast execution within one conversation; `Helium` is a fast, disciplined candidate for authorized parallel sweeps. |
| Human-facing **English** prose (RFCs, design docs, posts) | **Claude** (`Opus 5.6` technical; `Fable 5.2` narrative/voice) | **Antigravity** (`Gemini Neon`) or **Codex** (`GPT-6.3 Astra` for rigid outlines) | Claude leads English tone and voice restraint (steer against terse shorthand); `Gemini Neon` is strong for structured, source-backed drafts (constrain against verbosity); `Astra` obeys strict outlines. |
| Human-facing **Korean** writing (docs, posts, explanations) | **Antigravity** (`Gemini Neon`) | **Claude** (`Opus 5.6` / `Fable 5.2`) | Gemini writes fuller, easier-to-read Korean out of the box (constrain against verbosity); Claude tends to over-compress Korean context into terse shorthand unless explicitly steered. |
| Extreme math, science, deep research, or difficult engineering bottlenecks where Opus 5.6 stalls | **Claude** (`Claude Fable 5.2`) | **Codex** (`GPT-6.3 Astra`) | Escalation tier when maximum reasoning depth outweighs latency and cost. |

## Cross-Family Review Rule

Applies **only** when a review is already authorized by the user or required by governing instructions (such as top-level `<review>` for costly-to-reverse designs or plans). Subagents do not start reviews.

When another provider is exposed by the harness, prefer a fresh reviewer from a **different model family** than the author (one reviewer unless the user asks for multiple):

- **Authored by Claude** → challenge with **Codex (`GPT-6.3 Astra`)** for strict spec/bug review, or **Antigravity (`Gemini Carbon`, `high`)** for trust boundaries and failure modes.
- **Authored by Codex** → challenge with **Claude (`Claude Opus 5.6`)** for architectural simplicity and convention fit, or **Antigravity (`Gemini Carbon`, `high`)** for security/edge-case red-teaming.
- **Authored by Antigravity / Gemini** → challenge with **Claude (`Claude Opus 5.6`)** or **Codex (`GPT-6.3 Astra`)**.

Pass the goal and proposal (or diff) without the author's rationale so the reviewer is not anchored. When choosing `Gemini Carbon`, explicitly instruct it to keep recommendations minimal. In a single-provider session, use the harness's native fresh-subagent path when a review is required.

## Per-Provider Tiers

Use these in standalone native sessions, or to choose the exact tier after picking a provider above.

### Claude (`claudeAgent` / Claude Code)
- **`Claude Opus 5.6`** ($4/$20, flat 1M API context): Default flagship for coding, long-running agentic work, refactoring, architecture, UI/spatial tasks, and English technical writing.
- **`Claude Sonnet 5.6`** ($2/$10, flat 1M API context): Fast everyday tier for scoped implementation and routine subagents.
- **`Claude Fable 5.2`** ($8/$40, flat 1M API context): Escalation tier for hard math/science, deep research, difficult engineering migrations, or voice-sensitive English prose; rarely worth 2x Opus 5.6 for routine coding.
- **`Claude Haiku 5.5`** ($0.10/$0.50 up to 100k tokens; $0.50/$2.50 above 100k): Low-cost utility tier for quick lookups, formatting, and scoped tool/browser steps.
- **Usually skip:** `Opus 5.5` and `Sonnet 5.5` (superseded by 5.6 at identical list prices), except `Opus 5.5` when the user specifically wants `fastMode`, which Opus 5.6 generally lacks (`fastMode` also exists on `Fable 5.2`; 2x API price, billed to usage credits on subscriptions).

### Codex (`codex`)
- **`GPT-6.3 Astra`** ($8/$40; per-request API input >272k tokens, including cached, triggers long-context rates where applicable): Flagship for large migrations, hard debugging, strict code review, and constraint-heavy prose. Native audio is Responses-API-only (check client media support); video requires a tool. Astra defaults to a 272k context window in Codex unless `model_context_window` is raised; `persistent` mode is Astra-only (use only when asked).
- **`GPT-6.2 Sol`** ($2/$10; 500k default window in Codex, so API usage can cross the 272k long-context billing threshold without config changes): High-throughput workhorse for routine PR reviews, scoped bug fixes, and high-volume coding.
- **`GPT-6.1 Terra`** ($1/$5): Visual reasoning, browser/computer use (tool-dependent), and writing tier.
- **`GPT-6 Luna`** ($0.10/$0.50): Low-cost utility tier for commit messages, branch names, and focused repeatable tasks.

### Antigravity (`antigravity` / Gemini)
- **`Gemini Neon`** ($3/$15, `low`–`xhigh`, 1M in the API—check the harness limit): Recommended single-model default inside Antigravity where available. Preferred over Carbon for everyday coding, multimodal/document synthesis, Korean and structured readable prose, and general second opinions. Does not generate images directly (image generation uses a separate subagent or Nano Banana model when exposed by the client).
- **`Gemini Carbon`** ($4/$20, `low`–`high`, 1M unified context in the API): Google's heavyweight reasoning tier. Prefer Neon or Claude for routine implementation; reserve Carbon for adversarial design review, defensive security and trust-boundary audits, and exhaustive multi-hypothesis analysis. Explicitly constrain against verbosity and over-engineering.
- **`Orchestrator (Neon)`**: Pairs Neon as planner with a faster executor (typically Helium, with Hydrogen as a supported fallback depending on plan and client build) inside one conversation. Antigravity's recommended default for features, bug fixes, and multi-file work; skip on trivial 1–2 file tasks when handoff overhead outweighs savings.
- **`Gemini Helium`** ($1.50/$7.50): Fast, efficient tier with improved agent discipline over Hydrogen (Google reports fewer repeat file reads and unrequested actions). Good candidate for authorized parallel sweeps and fast subagents.
- **Usually skip:** `Gemini 4 Hydrogen` (supported fallback, generally superseded by Helium), `Orchestrator (Carbon)` (overhead rarely pays off over `Orchestrator (Neon)` or Claude/Codex directly), and `Claude 5.5` via Antigravity (a generation behind direct Claude 5.6; see Ground Rule 6).

## Live IDs & Effort Options (Snapshot)

| Provider (T3) | Model IDs | Effort Option |
|---|---|---|
| `claudeAgent` | `claude-opus-5-6`, `claude-sonnet-5-6`, `claude-fable-5-2`, `claude-haiku-5-5` | `effort` |
| `codex` | `gpt-6.3-astra`, `gpt-6.2-sol`, `gpt-6.1-terra`, `gpt-6-luna` | `reasoningEffort` |
| `antigravity` | `gemini-4-neon`, `gemini-4-carbon`, `gemini-helium`, `gemini-pro-orchestrator-neon` | `thought_level` *(none on Orchestrator)* |

Native clients differ: Claude Code's `Agent` tool accepts aliases (`opus`, `sonnet`, `haiku`, `fable`), and `agy` encodes effort directly in model names (for example, `gemini-4-carbon-high`). Always prefer the live tool schema over this snapshot.
