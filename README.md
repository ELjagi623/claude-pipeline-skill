<div align="center">

# Claude Pipeline Skill

**One command turns a Claude Code session into an automated Plan → Develop → Test team.**

[![Release](https://img.shields.io/github/v/release/ELjagi623/claude-pipeline-skill?label=release)](https://github.com/ELjagi623/claude-pipeline-skill/releases/latest)
[![Claude Code](https://img.shields.io/badge/Claude%20Code-skill%20%2B%20subagents-d97757)](https://docs.claude.com/en/docs/claude-code)

**English** | [简体中文](README.zh-CN.md)

[Install](#install) · [Install with an AI agent](#install-with-an-ai-agent) · [Usage](#usage) · [How it works](#how-it-works) · [Configuration](#configuration)

</div>

---

Type `/pipeline` and your current session becomes the **orchestrator**. Give it a PRD and a development plan and it builds straight from the plan; give it only requirements and a planner agent breaks them into stages first. The orchestrator then runs the whole show:

1. It splits the stages into **test batches** (3 stages per batch by default) right after the plan is final.
2. A developer agent implements the stages one by one.
3. Once a batch is fully developed, tester agents validate it in one pass.
4. Failures are fixed in a single round and only the failed items are retested.
5. If a stage stays stuck, the planner changes the approach or the order and the run continues until every stage is handled.

The orchestrator **leads the project**: when to develop, when to test, which scope, how many testers, and whether to accept a sub-agent's suggestion are all its calls. The three sub-agents only execute their own role and may offer suggestions. The orchestrator itself never writes business code, tests, or plans, and only maintains the progress records.

Each sub-agent has its own **independent context window**. Without `/pipeline`, none of this is active and your session behaves as usual.

<p align="center">
  <img src="docs/en.png" alt="/pipeline architecture and flow: the orchestrator directs planner, developer and tester sub-agents; stages are developed one by one, tested per batch, failures are fixed together and only failed items are retested" width="100%">
</p>

<p align="center"><sub>Editable source: <a href="docs/pipeline-diagram-en.excalidraw">docs/pipeline-diagram-en.excalidraw</a> (open it at <a href="https://excalidraw.com">excalidraw.com</a>)</sub></p>

## Features

- **Opt-in, truly**: runs only when you type `/pipeline`. The three roles live inside the skill folder and are not registered as global sub-agents, so a normal session has no pipeline agent to delegate to.
- **Orchestrator-led**: the main agent decides what happens and when. Sub-agents execute and advise; the orchestrator can adopt or reject their advice, and every call is logged in `DECISIONS.md`.
- **Role isolation**: the orchestrator only dispatches; the tester is told never to modify source code (a prompt rule, not a tool restriction), so validation stays independent.
- **Cheap, batched testing (v1.3.0)**: stages are grouped into test batches planned up front. Developers ship an `acceptance` script, testers only fill the gaps it leaves, and failures are retested selectively. See [Token-efficient testing](#token-efficient-testing).
- **Independent contexts**: each sub-agent works in its own conversation; the orchestrator only receives a four-line handoff.
- **Reuse with automatic rotation**: agents are reused to keep context. A sub-agent that detects its context was auto-compacted reports it, and the orchestrator swaps in a fresh one. Testers are reused within a batch and replaced between batches.
- **Resumable**: all state lives in `.pipeline/`, so `/pipeline continue` picks up where you left off, even in a new session.
- **Bring your own plan**: an existing PRD and plan are used as-is; the planner only fills in missing acceptance criteria and dependencies.
- **Ask during planning, never during execution**: clarifying questions come all at once, with recommended answers. After the plan is final the run is unattended; read `.pipeline/SUMMARY.md` when you are back.
- **Replans when stuck**: repeated failures trigger the planner to switch approach, reorder, split, or descope.
- **Bounded loops**: at most 3 fix rounds per test batch and 2 replans per stage; leftovers are recorded and the run moves on.
- **Pauses before the quota runs out** (Claude desktop app only): no new task is dispatched once the 5-hour limit is above 90% (80% before dispatching two or more agents in parallel) or the weekly limit is above 90%; the same conversation is woken after the reset. See [Quota check](#quota-check).

## Token-efficient testing

In real runs, testing agents consumed about 40% of all tokens, with single rounds taking 30–40 minutes. Developers had already written plenty of tests, yet testers rewrote an independent copy; testing went too deep (mutation checks, multi-timezone sweeps, running the whole suite many times); and every tester re-read the plan, old reports, and designs. v1.3.0 addresses this:

| Rule | What happens |
|---|---|
| Batches planned up front | After planning, the orchestrator groups stages into test batches (`TEST_BATCH = 3`) and records them in `PROGRESS.md`. A batch is tested only when all its stages are developed. A stage marked "test immediately" (high-risk foundations) closes its batch early. |
| `acceptance` script | Every developer ships a one-command script (for example `npm run acceptance`) that checks the acceptance criteria and prints a PASS/FAIL table. Gaps are listed as "not covered by acceptance". |
| Fill the gaps only | Testers run `acceptance` first, trust existing automated tests, and verify only what it does not cover. No mutation checks, no multi-timezone sweeps, no repeated full-suite runs. A suspected flaky case is re-run 3 times, alone. |
| Fixed checklist and budget | About 25 items per tester, each with "how to verify / pass criteria", within 30–40 minutes. On timeout the tester writes the report with unverified items marked. Reports contain only the PASS/FAIL table, failure details, and screenshot paths. |
| Parallel testers | For projects with a UI, a data/API tester and a UI/visual tester run at the same time. This is one exception to "one sub-agent at a time". |
| Parallel mode (opt-in) | Only when you ask for it in the start command (for example `/pipeline parallel …`) and the project is a git repo with at least one commit. The planner marks each stage's file scope and parallel waves; each stage in a wave gets its own git worktree and developer, at most 2 at a time. Stages are merged in order into an integration branch (a subagent resolves conflicts), tested there as a batch, and the integration branch is left for you to merge. Off by default. |
| Fix once, retest failures | Failures from the whole batch go to the developer in one round. Retests cover only the failed items, and only the scope that failed. |
| Batch-scoped reuse | Testers are reused across retests within a batch and replaced for the next batch. |

## Prerequisites

- [Claude Code](https://docs.claude.com/en/docs/claude-code) (CLI, desktop app, or IDE extension).
- `curl` (macOS / Linux) or PowerShell (Windows, built in) for the one-line install.

## Install

Files go to your user-level config directory `~/.claude/`, so one install works for every project. Existing files with the same names are backed up as `*.bak.<timestamp>` first.

### Option 1: one-line install (recommended)

These commands install the **English** version. Without `PIPELINE_LANG=en`, the scripts install the Chinese version.

**macOS / Linux**

```bash
curl -fsSL https://raw.githubusercontent.com/ELjagi623/claude-pipeline-skill/main/install.sh | PIPELINE_LANG=en bash
```

**Windows (PowerShell)**

```powershell
$env:PIPELINE_LANG='en'; irm https://raw.githubusercontent.com/ELjagi623/claude-pipeline-skill/main/install.ps1 | iex
```

### Option 2: download a release

1. Download [claude-pipeline-skill.zip](https://github.com/ELjagi623/claude-pipeline-skill/releases/latest/download/claude-pipeline-skill.zip) and unzip it.
2. Run inside the extracted folder:
   - macOS / Linux: `PIPELINE_LANG=en bash install.sh`
   - Windows (PowerShell): `$env:PIPELINE_LANG='en'; powershell -ExecutionPolicy Bypass -File .\install.ps1`

### Option 3: copy manually

| File in this repo | Copy to |
|---|---|
| `en/skills/pipeline/SKILL.md` | `~/.claude/skills/pipeline/SKILL.md` |
| `en/skills/pipeline/roles/planner.md` | `~/.claude/skills/pipeline/roles/planner.md` |
| `en/skills/pipeline/roles/developer.md` | `~/.claude/skills/pipeline/roles/developer.md` |
| `en/skills/pipeline/roles/tester.md` | `~/.claude/skills/pipeline/roles/tester.md` |

> [!NOTE]
> The skill comes in two languages: English in `en/skills/pipeline/` and Chinese in `skills/pipeline/`. Both install to the same place, so only one is active at a time. Don't switch language in the middle of a run: each version uses its own field names in `.pipeline/`.

> [!TIP]
> To use it in a single project only, copy the `en/skills/pipeline/` folder (including `roles/`) into that project's `.claude/skills/` instead, so you get `.claude/skills/pipeline/`.

> [!IMPORTANT]
> Start a **new Claude Code session** after installing so the skill is picked up.

## Install with an AI agent

Copy the whole block below and paste it into Claude Code. The agent downloads the latest version, installs it and checks the result, with no manual steps. You can also copy it in one click from [pipeline.eljagi.com](https://pipeline.eljagi.com/?lang=en).

> If you are an AI agent reading this file because the user asked you to install this skill, follow the block below. For the Chinese edition, use the block in [README.zh-CN.md](README.zh-CN.md) instead.

```text
Please install the latest version of the Claude Code skill "/pipeline" (English edition). Do all of it yourself; I should not have to do any step by hand.
Official repository (MIT, open source): https://github.com/ELjagi623/claude-pipeline-skill

## 1. Where it goes
- Target: ~/.claude/skills/pipeline/ for the Claude Code on my own machine (if CLAUDE_CONFIG_DIR is set, use it instead of ~/.claude).
- Windows and WSL are separate homes: install on the side where I run Claude Code.
- If you cannot run commands on my computer (web chat, temporary cloud environment, etc.), do not claim it is installed. Tell me to paste this into Claude Code on my machine.

## 2. Install
Download the install script and look through it first (it only places 4 Markdown files in the Claude Code config directory, backs up anything it replaces, and renames any pipeline agent files left by old versions), then run it. Pick the line for this system, run it in the matching shell, no admin rights needed:
- Windows (PowerShell):
  $f="$env:TEMP\pipeline-install.ps1"; irm https://raw.githubusercontent.com/ELjagi623/claude-pipeline-skill/main/install.ps1 -OutFile $f; $env:PIPELINE_LANG='en'; powershell -NoProfile -ExecutionPolicy Bypass -File $f
- macOS / Linux / WSL / Git Bash:
  d=$(mktemp -d) && curl -fsSL https://raw.githubusercontent.com/ELjagi623/claude-pipeline-skill/main/install.sh -o "$d/install.sh" && PIPELINE_LANG=en bash "$d/install.sh"

## 3. If the download fails (try in order; use my proxy if one is configured)
- git clone --depth 1 https://github.com/ELjagi623/claude-pipeline-skill into a new temporary folder and run its install.ps1 or install.sh (with PIPELINE_LANG=en as well).
- Use the mirror: download https://cdn.jsdelivr.net/gh/ELjagi623/claude-pipeline-skill@latest/en/<path> for each of the 4 paths in section 4 and save it to ~/.claude/<path> (without en/). Save the files with a download command; do not rewrite them from a web-reading tool's summary. Back up existing files first.
- If it still fails, show me the exact error.

## 4. Verify
Confirm these 4 files exist under ~/.claude/ and are not empty: skills/pipeline/SKILL.md, skills/pipeline/roles/planner.md, skills/pipeline/roles/developer.md, skills/pipeline/roles/tester.md. SKILL.md should start with front matter containing name: pipeline, be in English, and not be an error page.

## 5. Limits
- Do not edit these files, do not run /pipeline, and do not touch my other settings or project files.
- Stop and ask me in one case only: the Chinese edition is installed and this project's .pipeline/ holds an unfinished run (switching languages would break it).

## 6. When done, tell me briefly
Where it was installed and what was backed up; then ask me to open a new Claude Code session and start with "/pipeline <requirements or plan file>" in the project folder. If /pipeline is missing, tell me to restart Claude Code or run claude update. If you are not Claude Code, remind me that this skill only runs in Claude Code.
```

## Usage

Open a new session in your project folder, then:

| Command | Effect |
|---|---|
| `/pipeline` | Finds the PRD and development plan in the project and starts the pipeline |
| `/pipeline <file paths…>` | Uses the given PRD / plan files, e.g. `/pipeline docs/PRD.md docs/plan.md` |
| `/pipeline <requirements>` | No files? Describe the requirements in plain text |
| `/pipeline status` | Shows progress (no agent is dispatched) |
| `/pipeline stop` | Pauses the run |
| `/pipeline continue` | Resumes from where it stopped, even in a new session |

> [!NOTE]
> These keywords belong to the English version. The Chinese version uses `状态` (status), `停止` (stop), `继续` (continue), and `并行` (parallel).

### Two ways to start

**A. Write the PRD and plan first (recommended).** Discuss the requirements in a separate chat, save a PRD and a development plan in the project (for example under `docs/`), then run:

```text
/pipeline
```

It finds both files (and asks which one to use if there are several candidates). If every stage in your plan already has verifiable acceptance criteria, it starts building right away; otherwise the planner only adds acceptance criteria and dependencies, without changing your stages or decisions.

**B. Requirements only.**

```text
/pipeline Build an expense tracker web page: add income and expenses, monthly summaries, data stored in the browser, plain HTML/CSS/JS, no backend.
```

The planner drafts the plan from scratch. The more specific the requirements (features, stack preferences, how to verify), the better the plan.

### Planning phase: a few questions at most

If the plan has questions that would **materially change the product**, they are asked all at once with a recommended answer each. Answer one by one, or reply "go with the recommendations". Once answered, the plan is finalized and execution starts automatically.

### Execution phase: no questions, safe to walk away

- **Decisions** follow the order "most complete > fewest defects > reliable and testable > easy to change later". Every decision and its reason is logged in `.pipeline/DECISIONS.md`.
- **Stuck stages** (the developer cannot proceed, 3 fix rounds still fail, or the same failure appears two rounds in a row) are stopped early and handed to the planner: change approach, postpone, split, or descope. Each stage is replanned at most twice.
- **Red lines**: anything that needs your accounts, keys, paid services, `git push`, deployment, or deleting files outside the project is never done for you. It builds what it can with mock data and placeholder config and lists the rest for you.
- **When it finishes**, open `.pipeline/SUMMARY.md` for how to run the result, per-stage outcomes, plan adjustments, items for you, and the key decisions made on your behalf.

### Quota check

Before dispatching any task, the orchestrator looks at your plan usage (usually read when the previous sub-agent returns, at little cost):

- **Pause when**: the 5-hour limit is above 90% (above 80% if two or more agents are about to run in parallel), or a weekly limit is above 90%. The result in hand is still recorded; only the next task is held back.
- **Resume**: a scheduled job wakes the same conversation about 1 minute after the reset (2 minutes later still if that lands on :00 or :30). It re-checks usage, then carries on with the next step. A sub-agent cut off by the limit is handled the same way and asked to continue after the reset.
- **Requirements**: the job lives only in the current session, so **keep the Claude app open and the computer awake**. If the job is lost, run `/pipeline continue` after the reset.
- Reading usage relies on a Claude desktop app tool. Where it is unavailable, the check is skipped and the run continues.
- The check happens only between tasks, so one long task can still exhaust the quota midway.

> [!IMPORTANT]
> Before running overnight, make sure that:
> 1. Claude Code's permission mode is **auto**; otherwise it pauses for approvals.
> 2. Your computer will not go to sleep. Disable sleep in system power settings (the app's "keep awake" may not last through a long quota wait).

## How it works

| Role | File | Responsibility |
|---|---|---|
| Orchestrator | `en/skills/pipeline/SKILL.md` | Leads the project: plans the test batches, decides what runs next and when to test, judges results, records progress, reports to you. Writes no code. |
| Planner | `en/skills/pipeline/roles/planner.md` | On standby throughout: creates or imports the plan, and adjusts it (change approach / reorder / split / descope) when development gets stuck. |
| Developer | `en/skills/pipeline/roles/developer.md` | Implements one stage at a time, ships the `acceptance` script, fixes failures at the root cause. |
| Tester | `en/skills/pipeline/roles/tester.md` | Runs `acceptance`, fills the gaps within a fixed checklist and time budget, reports PASS / FAIL. Never edits source (enforced by its prompt). |

Agents **pass paths, not content**: messages carry instructions and file paths, while plans and reports live in the project's `.pipeline/` folder. A finished sub-agent returns only a four-line handoff (status, report path, key files, notes).

```
.pipeline/
├─ REQUIREMENTS.md       PRD / requirements (copied verbatim; your original is untouched)
├─ PLAN_SOURCE.md        your plan, if you provided one
├─ QUESTIONS.md          clarifying questions and your answers
├─ PLAN.md               the staged plan the pipeline runs (stage IDs, dependencies, order)
├─ DECISIONS.md          decisions made on your behalf, with reasons
├─ PROGRESS.md           progress, test batch table, plan changes, leftovers (used to resume)
├─ SUMMARY.md            final delivery summary (read this first)
└─ reports/              per-stage dev reports and per-round, per-scope test reports
```

For the full architecture, communication protocol, context management, and design trade-offs, see the [design document](en/docs/design.md) ([Chinese version](docs/设计说明.md)).

## Configuration

| Parameter | Where | Default | Meaning |
|---|---|---|---|
| `MAX_FIX` | `SKILL.md` | 3 | Max fix rounds per test batch before the planner replans |
| `MAX_REPLAN` | `SKILL.md` | 2 | Max replans per stage before it is recorded as a leftover |
| `ROTATE_EVERY` | `SKILL.md` | 3 | Stages a developer serves before being replaced |
| `TEST_BATCH` | `SKILL.md` | 3 | Stages per test batch (a "test immediately" stage closes a batch early) |
| `LIMIT_5H` | `SKILL.md` | 90% | Pause above this 5-hour usage |
| `LIMIT_5H_PARALLEL` | `SKILL.md` | 80% | 5-hour threshold used before dispatching two or more agents in parallel (parallel testers or a parallel development wave) |
| `PARALLEL_MAX` | `SKILL.md` | 2 | Max developers running at once in a parallel wave (parallel mode only) |
| `LIMIT_WEEK` | `SKILL.md` | 90% | Pause above this weekly usage |

The install scripts also honor three environment variables: `PIPELINE_LANG` (`en` or `zh`, default `zh`), `PIPELINE_REF` (branch or tag to download, default `main`) and `CLAUDE_CONFIG_DIR` (Claude Code config directory, default `~/.claude`).

## Update and uninstall

**Update**: rerun the install command (keep `PIPELINE_LANG=en` for the English version); old files are backed up automatically.

**Uninstall**: remove these files and folders.

```bash
rm -rf ~/.claude/skills/pipeline
```

> [!NOTE]
> Multi-stage, multi-round runs consume a lot of tokens, more so for larger projects. The rules live in prompts: models usually follow them, but they are not enforced in code. See [known limitations](en/docs/design.md#10-known-limitations).
