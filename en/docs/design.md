# Pipeline workflow design

> An automated "plan → develop → test" pipeline built on Claude Code sub-agents.
> This document explains its overall architecture, what each role is responsible for, how the main agent and the sub-agents communicate, and the design trade-offs behind it.

---

## 1. What problem it solves

Handing a complete set of project requirements to an AI to finish in one go usually runs into three problems:

1. **Mixed context**: planning, coding, and testing are all crammed into one conversation, which gets messier as it goes, and the model tends to forget things or contradict itself.
2. **No independent acceptance**: whoever writes the code tests it, and easily ends up "feeling good about their own work".
3. **It can't run for long**: once a project gets big, the context fills up, and after an interruption it is hard to pick up again.

The idea of this workflow is to **divide the work like a small development team**: a "project manager" that only orchestrates, plus three "team members" for planning, development, and testing, each with its own context, moving forward stage by stage. Stages are tested independently in batches, and a stage counts as done only after it passes.

---

## 2. Overall architecture

```mermaid
flowchart TB
    U([User]) -- "/pipeline full requirements" --> M

    subgraph S[Current Claude Code session]
        M["Main agent (orchestrator)<br/>only orchestrates, does no work"]
        P["planner role<br/>planner agent"]
        D["developer role<br/>developer agent"]
        T["tester role<br/>tester agent"]
    end

    F[("Project directory + .pipeline/<br/>shared folder")]

    M -- task message --> P
    M -- task message --> D
    M -- task message --> T
    P -- handoff --> M
    D -- handoff --> M
    T -- handoff --> M

    P <-. read/write .-> F
    D <-. read/write .-> F
    T <-. read/write .-> F
    M <-. read/write state .-> F
```

- The **main agent** is the very session where you type `/pipeline`. The command loads `SKILL.md`, which switches it into the orchestrator identity.
- All **three sub-agents** are created automatically by the main agent; you don't need to open conversations by hand. Each sub-agent has its **own context window**, and its working process doesn't spill into the main agent's context.
- All agents work in **the same project directory** (parallel mode additionally uses git worktrees, see item 7 of the appendix), and the `.pipeline/` folder is where they hand long content to each other.

---

## 3. Roles and responsibilities

| Role | File | Responsibility | Available tools | Explicitly forbidden |
|---|---|---|---|---|
| Orchestrator (main agent) | `skills/pipeline/SKILL.md` | Dispatches work, judges results, records progress, reports to the user | All (but by the rules, used only for orchestration) | Writing business code, writing tests, fixing bugs, changing the plan |
| Planner | `skills/pipeline/roles/planner.md` | **On standby throughout**. A, new: breaks the PRD into stages executed in order, each with a clear scope, dependencies, and **verifiable acceptance criteria**; B, import: converts the user's plan into the standard format, only filling in what is missing; C, adjust: when development is stuck, changes the approach, reorders, splits, or descopes; D, add parallel info: in parallel mode, adds "File scope" and "Waves" to an existing plan | General-purpose sub-agent (constrained by its prompt) | Modifying project source code, modifying the user's original PRD and plan, asking questions during the execution phase |
| Developer | `skills/pipeline/roles/developer.md` | Implements only one stage at a time and ships the `acceptance` script; finds root causes from test reports and fixes them; resolves merge conflicts in parallel mode | All | Overstepping into work of later stages, changing tests to get around failures, changing the plan |
| Tester | `skills/pipeline/roles/tester.md` | Runs `acceptance` first, verifies only the acceptance criteria it doesn't cover, runs the regression tests once, returns PASS/FAIL | General-purpose sub-agent (constrained by its prompt) | Modifying any source code (may only write test files and reports) |

**Why can't the tester agent modify source code?** Once it can, it tends to "just fix" problems along the way, and acceptance is no longer independent. It only reports the problems it finds and leaves the fixing to development; that keeps responsibilities clear.

**Why do the roles live in the skill directory instead of being registered as global sub-agents?** (v1.3.1) The descriptions of global sub-agents appear in every session, so on an ordinary development / testing request the model might pick them automatically, dispatching them even though `/pipeline` was never typed. Now the three roles are just files under `skills/pipeline/roles/`: the orchestrator dispatches a general-purpose sub-agent and has it read the matching role file first; without `/pipeline`, there is no pipeline role in the system that could be picked. The price is that the tester role loses the hard tool-level restriction of "can't modify source code"; it is now constrained by its prompt, and the orchestrator restates the rule every time it dispatches testing.

---

## 4. Execution flow

```mermaid
flowchart TD
    A["/pipeline (optionally with PRD / plan paths)"] --> B[Find the PRD and plan<br/>copy them verbatim into .pipeline/]
    B --> K{What is available?}
    K -- Plan already in standard format --> S
    K -- Plan lacking acceptance criteria --> PB[Planner agent mode B<br/>import, only fill in what is missing]
    K -- Only a PRD / requirements --> PA[Planner agent mode A<br/>new plan]
    PA --> Q{Need clarification?}
    PB --> Q
    Q -- Yes --> U[Ask the user everything at once<br/>with recommended answers] --> Q2[Planner agent finalizes]
    Q -- No --> S
    Q2 --> S([Plan final, unattended execution starts automatically])
    S --> BT[Main agent splits the test batches]
    BT --> D["Take the next stage in execution order: develop"]
    D --> E{Development result}
    E -- DONE --> W{Whole batch developed?}
    E -- BLOCKED --> X
    W -- No --> D
    W -- Yes --> F["Batch test (round R)"]
    F --> G{Test result}
    G -- PASS --> H{Any stage left to do?}
    H -- Yes --> D
    H -- No --> Z[Wrap-up: write SUMMARY.md]
    G -- FAIL --> I{Stuck?<br/>3 fix rounds used up / same failure two rounds in a row<br/>/ developer says it can't be resolved}
    I -- No --> J[Developer agent fixes everything together] -- retest failed items only --> F
    I -- Yes --> X{Replanned fewer than 2 times?}
    X -- Yes --> PC[Planner agent mode C<br/>change approach / reorder / split / descope] --> NEW[Switch to a new developer agent] --> H
    X -- No --> PART[Mark partially done or skipped<br/>add to For you to handle] --> H
```

A few key constraints:

- **Chained by default, not concurrent**: only one sub-agent runs at any time. The main agent dispatches one, waits for it to come back, and only then decides the next step. The only two exceptions are parallel testing and the parallel mode the user explicitly asks for (see item 7 of the appendix "Efficient testing").
- **After each stage, the project should be able to run and be tested**: the planner agent is required to lay the foundation first and then do the outer layers, with later stages only building on top of earlier ones.
- **Two phases**: the user can be asked only during the planning phase (the "Ask the user" node in the flowchart comes only before the plan is final); not a single question is asked during the execution phase. See section 8.
- **Progress follows the execution order and dependencies**: stages have fixed IDs (P1, P2…), and each stage states its dependencies. When the order is adjusted, the main agent only takes stages whose dependencies are all complete.
- **Two layers of caps**: each test batch gets at most 3 fix rounds (`MAX_FIX`), and each stage at most 2 replans (`MAX_REPLAN`). When a cap is reached, the current state is accepted, the remaining issues are recorded, and other stages continue, to avoid burning tokens in an endless loop.

---

## 5. How they communicate (the core)

### 5.1 Three channels + one shared folder

| Direction | Channel | What is passed |
|---|---|---|
| Main → sub (new) | The **initial prompt** given when creating the sub-agent | Role preamble (tells it to read its role file first) + task message |
| Main → sub (reuse) | **SendMessage** to an existing sub-agent | The task message only: the next stage, a retest, or the paths of failure reports |
| Sub → main | The **last reply** when the sub-agent finishes | A **handoff** in a fixed format |
| Between everyone | The **shared folder** `.pipeline/` | Long content such as the original requirements, plan, progress, and stage reports |

Two inherent limitations that the design has to accept:

- **Sub-agents can't talk to each other directly.** The developer and the tester never speak to each other, and all information is relayed through the main agent (a star topology).
- **A sub-agent can't ask the main agent questions midway**; it can only return once, when it finishes. So when it meets an ambiguity, it decides by itself using the criteria for the best option and writes this into the report and DECISIONS.md; it returns `BLOCKED` only when it truly can't go on. The only exception is the planner agent during the planning phase: it may write questions into `QUESTIONS.md` and return `NEEDS_INPUT`, and the main agent passes the questions on to the user.

### 5.2 Principle: pass paths, not full text

Messages contain only **instructions and file paths**; long content always goes into files. The reasons:

- The main agent's context keeps accumulating with every return. If every sub-agent pasted back reports of hundreds of lines, the main agent would fill up very quickly.
- Files are persistent. After context compaction, a session interruption, or a switch to a new sub-agent, the information can be recovered from the files.
- A downstream agent can read just the parts it needs, instead of passively receiving a big block of text.

### 5.3 Main → sub: task messages are short

Fixed content goes into the **role files**, which each sub-agent reads once before starting: which files to read, fixed paths and report naming, project root = working directory, running unattended without asking questions, red lines, report and handoff formats, and what to do after compaction. So each task message only states **what changes**:

1. the task type (developer agent: develop a new stage / fix / resolve a merge conflict; planner agent: new / import / adjust / add parallel info; test messages have no task type)
2. the stage ID and name (for testing: batch, scope, round)
3. failure report paths (when fixing)
4. the "Notes" from the upstream handoff; test messages also list known remaining issues (each included only if there are any, otherwise the whole line is omitted)
5. the code directory (only when it differs from the root); defaults from the role files (such as the test checklist cap or time budget) are stated only when they are being changed; in parallel mode, development tasks also get a "Worktree" and a "Report location"

Example (reusing the developer agent for a new stage):

```
Continue with the next task.
Task type: A. Develop new stage
Stage: P3 "Monthly statistics" (6 stages in all)
Upstream notes: testing found that amounts are stored as floating-point numbers; suggest switching to integer cents throughout in this stage
```

Compared with the v1.3.1 wording, each message no longer repeats the project root, the product background path, "re-read PLAN first", the report path, delivery requirements, "don't ask questions", and so on (all of which are already in the role files); a new sub-agent gets just one extra sentence, the "role preamble". Test messages keep one sentence at the end, "Do not modify source code.", because the tester role has no tool-level restriction.

### 5.4 Sub → main: the handoff

Every sub-agent may return only in this one format:

```
Status: DONE | BLOCKED | PASS | FAIL | NEEDS_INPUT
Report: <report file path>
Key files: <path> (added/modified) — one-line description; at most 5
Notes: <reminders for downstream agents or the orchestrator; write "none" if there are none>
```

`NEEDS_INPUT` can be used only by the planner agent during the planning phase; it means the questions have been written into `QUESTIONS.md` and the user needs to be asked.

Example (retest still failing):

```
Status: FAIL
Report: .pipeline/reports/B1-test-2-data.md
Key files: src/stats.js:42 — statistics for months spanning two years are 0 (P3); src/stats.js:57 — error on empty data (P3)
Notes: Same failures as last round: 1 (statistics for months spanning two years are 0); 0 unverified items
```

How the main agent handles it:

- **It makes flow decisions based only on the "Status" line** (move to the next stage, fix, replan, or skip). "Same failures as last round" in the test handoff is used to judge whether the fixes are making progress: if it is not 0 two rounds in a row, the run is judged to be stuck.
- When it needs details (for example, to explain to the user why something failed), it reads the relevant part of the report file itself.
- It forwards the developer's "Notes" to the tester and the tester's "Notes" to the developer, **so that upstream and downstream remind each other through the main agent**.
- When a reply doesn't follow the format, it has the sub-agent resend it once in the correct format.

### 5.5 Shared folder structure

```
.pipeline/
├─ REQUIREMENTS.md          original PRD / requirements (copied verbatim by the orchestrator from the user's file)
├─ PLAN_SOURCE.md           original plan provided by the user (copied verbatim by the orchestrator; not created if there is none)
├─ QUESTIONS.md             clarifying questions of the planning phase (written by the planner agent) and the user's answers (appended by the orchestrator)
├─ PLAN.md                  the plan the pipeline uses: stage IDs, dependencies, execution order, acceptance criteria (written by the planner agent)
├─ DECISIONS.md             record of decisions made autonomously (appended by the planner / developer agents and the orchestrator)
├─ PROGRESS.md              progress — the single source of truth, including the plan adjustment log, remaining issues, and "For you to handle" (written by the orchestrator)
├─ SUMMARY.md               final delivery summary (written by the orchestrator at wrap-up)
├─ wt/                      parallel mode only: the integration directory and each stage's git worktree (removed after use)
└─ reports/
   ├─ P1-dev.md             P1 development report (written by the developer agent, appended to when fixing)
   ├─ B1-test-1-data.md     batch B1 round 1 test report, scope "Data & API" (written by the tester agent)
   ├─ B1-test-1-ui.md       same round, scope "UI & visual" (a project without a UI has only B1-test-1-all.md)
   ├─ B1-test-2-data.md     round 2 retest report (only scopes with failed items are dispatched)
   └─ ...
```

Who writes what is fixed: the developer agent can't change PLAN.md or PROGRESS.md, the tester agent can't change source code, and the planner agent writes only inside `.pipeline/` and doesn't change REQUIREMENTS.md or PLAN_SOURCE.md. Nobody changes the user's own original PRD and plan files. This way every file has exactly one owner, and nothing gets overwritten by someone else.

Once set, stage IDs (P1, P2…) never change; stages created by splitting use P3a, P3b. This way report file names and progress records still match up after the execution order is adjusted.

---

## 6. Context management

### 6.1 Sub-agent reuse and rotation

The developer agent is **reused across stages by default**: stage two goes to the developer agent that wrote stage one, which remembers its own code and also fixes the failures found by batch testing. Tester agents are **reused only within a batch**: retests go to the same one, and a new batch gets a new one. Parallel mode is the exception: each stage gets its own new developer agent.

However, the main agent **can't see how much context a sub-agent has used**, so it has no way to judge precisely that one is "almost full". A sub-agent that is nearly full gets compacted automatically and won't overflow, but after a few compactions details are lost and quality drops.

The most accurate signal comes from the sub-agent itself: after being compacted, its conversation begins with a "summary of the previous conversation". The prompts of all three sub-agents require that, on noticing this, they finish the current task as usual (always re-reading files for anything involving earlier content) and write "context was compacted" in the handoff's "Notes". When the main agent sees this sentence, it switches to a new agent for the next task. This way an agent is replaced **before** its quality drops, rather than after it makes mistakes.

On top of that there are a few rule-based safety nets; if any of these conditions holds, a new agent of the same role is created:

| Rotation condition | Reason |
|---|---|
| The sub-agent reports "context was compacted" | Compaction has actually happened and details may be lost, so the next task goes to a new agent |
| A developer agent has served 3 consecutive stages (`ROTATE_EVERY`) | Proactively prevents context bloat and repeated compaction |
| A new test batch starts (tester agents only) | Reuse stays within a batch, so context doesn't pile up across batches |
| SendMessage fails / the agent can't be found | The agent is no longer available |
| Its replies show that it has forgotten things, answers miss the point, or quality has dropped | The context has already degraded |
| The run is resumed with `/pipeline continue` in a new session | The agents of the old session can't be carried over |
| The plan of a stage has been adjusted (developer agent only) | The new approach goes to a new developer agent, so the old approach doesn't lead it astray |

The planner agent doesn't take part in rotation and is **on standby throughout**: it does the initial planning and is called back every time the run gets stuck. It remembers the whole history of the plan, so it is reused whenever possible, and a new one is created only when it can't be found.

A new agent has no history, but it can read the plan, progress, and earlier reports in `.pipeline/`, so **rotation is very cheap** — this is the payoff for insisting on "write state to files".

To counter the inertia that reuse brings, the developer role requires that **for every task, the current content of the stage in PLAN.md is re-read instead of relying on memory**; tester agents are replaced between batches, and a retest re-verifies each failed item listed in the previous round's report.

### 6.2 The main agent's own context

- Sub-agents return only handoffs (a few lines of text), so the main agent's context grows slowly.
- The main agent updates `PROGRESS.md` after every step; it records the current stage, the current step, "what to do next", and the ids of the current sub-agents.
- Even if the main agent's context is compacted or the session is interrupted, it can carry on after reading PROGRESS.md once; the same goes for switching to a new session with `/pipeline continue`.

---

## 7. On/off switch design

- The header of `SKILL.md` sets `disable-model-invocation: true`: **it is triggered only when the user types `/pipeline` themselves**; the model won't decide to enable it on its own.
- The three roles are not registered as global sub-agents. They are just files in this skill's `roles/` directory, and each one opens by saying that nothing in it is to be carried out unless the orchestrator has explicitly dispatched the agent. So ordinary sessions won't misuse them (see section 3).
- So when `/pipeline` isn't used, the whole thing is completely off; to use it, one command turns it on.

| Command | Effect |
|---|---|
| `/pipeline` | Automatically finds the PRD and development plan in the project and starts the pipeline |
| `/pipeline <file paths…>` | Starts the pipeline with the specified PRD / plan files |
| `/pipeline <full requirements>` | With no files, starts the pipeline from requirements in text |
| `/pipeline parallel …` | Starts the pipeline and asks for parallel mode (see item 7 of the appendix) |
| `/pipeline status` | Only shows progress, dispatches nothing |
| `/pipeline stop` | Pauses and records it in PROGRESS.md |
| `/pipeline continue` | Resumes from the next step recorded in PROGRESS.md |

---

## 8. Two phases: interactive planning, unattended execution

The recommended usage is: first discuss the requirements thoroughly in another conversation, write the PRD and development plan, and then start `/pipeline`. So the flow is divided into two phases:

- **Planning phase** (startup → plan final): the user has just started the run and is usually still around. If something needs the user's call at this point, asking is better than letting the AI guess.
- **Execution phase** (after the plan is final): the user may have gone to bed, and nobody will answer questions, so neither the orchestrator nor the three sub-agents **ask the user anything or wait for confirmation**.

The main agent records the current phase under "Mode" in PROGRESS.md, so it doesn't get confused even after context compaction.

### 8.1 Planning phase: find files, import the plan, ask everything at once

**Finding the PRD and plan**: the user can give paths right after the command; if not, files are searched by name in the project root, `docs/`, and `.pipeline/` (PRD, requirements, spec / plan, roadmap). When several candidates of the same kind are found, the user is asked which one to use. The files found are **copied verbatim** into `.pipeline/`, and the user's originals are not modified.

**Three situations**:

| What is available | What happens |
|---|---|
| A plan already in the standard format (every stage has an ID, dependencies, and verifiable acceptance criteria) | Used directly, skipping the planner agent |
| A plan that lacks acceptance criteria and the like | The planner agent imports it in mode B: keeps the user's stage breakdown and decisions, and only fills in what is missing |
| Only a PRD or text requirements | The planner agent creates a plan from scratch in mode A |

**Asking everything at once**: the planner agent asks only questions that would materially change the product, and decides technical details itself. The questions are written into `QUESTIONS.md` at once, each with options, a recommended answer, and "why it matters", and a draft of the plan is first written according to the recommended answers. The main agent lists the questions for the user; the user can answer them one by one, or reply "go with the recommendations". At most 1 more round of questions follows. Once answered, the plan is final and **the execution phase starts automatically**, without the user having to say "start".

### 8.2 Execution phase: what to do when facing a choice

Pick the best option itself, judged in this priority order:

1. most complete and closest to the intent of the requirements;
2. fewest defects, most stable;
3. reliable and testable to implement (prefer mature, common technology);
4. easy to change later.

All else being equal, pick the simpler one. Every decision is recorded in `DECISIONS.md` (the question, the candidate options, the choice, and the reason), so the user can review them one by one after waking up.

### 8.3 Execution phase: what to do when stuck

The worst thing that can happen to a fix loop is "fixing forever and never passing", burning tokens for nothing. So the main agent **calls a halt in time**. Meeting any of the following counts as being stuck:

| Sign of being stuck | Where it shows |
|---|---|
| The developer agent returns `BLOCKED` | The status line of the handoff |
| The same batch is still FAIL after 3 fix rounds (`MAX_FIX`) | The number of test rounds |
| The same failure appears two rounds in a row (fixing made no progress) | "Same failures as last round: N" in the test handoff |
| The developer agent says it can't resolve the same problem and suggests changing the approach | The "Notes" of the development handoff |

When stuck, the main agent stops fixing and calls the planner agent (mode C); the task message states only the stuck stages and the reason. The planner agent reads the development reports, every round's test reports, and the progress itself, first works out where it is stuck, then chooses the most suitable kind of adjustment (they can be combined) and edits PLAN.md directly:

| Kind of adjustment | When it applies |
|---|---|
| **Change the technical approach** | The current way doesn't work (a library doesn't support it, or the idea is flawed) |
| **Reorder** | Stuck because a dependency isn't ready, or there is no way around it for now: postpone it, do other stages that don't depend on it, and come back later |
| **Split** | The stage is too big, with one part doable and another stuck: split it into P3a and P3b and do the doable part first |
| **Descope** | It really can't be done: narrow the scope, keep the core features, and write the rest into "Follow-ups for the user" |

After the adjustment, the main agent syncs the execution order, closes the current batch, re-splits the batches whose testing has not started, **switches to a new developer agent** to carry out the new approach, and moves on. Each stage is replanned at most 2 times (`MAX_REPLAN`; coming back to retry after a postponement counts too); if it still fails, it is marked "Partially done" or "Skipped", written into "For you to handle", and the other stages continue. Every adjustment is recorded in the "Plan adjustment log" and finally summarized in SUMMARY.md.

### 8.4 Other places where it would otherwise stop

| Situation | How it is handled |
|---|---|
| A requirement turns out to be ambiguous during execution | The sub-agent decides by itself using the criteria for the best option and records it in DECISIONS.md |
| A stage that another stage depends on is skipped | That other stage is skipped too and written into "For you to handle"; the remaining stages proceed as usual |
| Old progress already exists in `.pipeline/` at startup | If the source content is the same, continue; if it differs, rename the old folder to `.pipeline.bak-<timestamp>` to keep it, then start over |
| The user steps in midway to change the requirements | The user is present at this point, so the change is adopted directly: appended to REQUIREMENTS.md, the planner agent updates the stages not yet started, and the run continues |

### 8.5 Red lines: what it won't do for the user

The AI doesn't decide the following and doesn't carry them out. When it runs into them, it first completes whatever it can with a substitute, then lists them under "For you to handle":

- anything that needs the user's own accounts, API keys, paid services, or personal information (substitute: local mock data, mock APIs, placeholder config in `.env.example`);
- git push, publishing, deploying to any external environment, or any operation that sends something outward;
- deleting or overwriting files outside the project directory, or deleting data of the user's that was already in the project;
- spending money, or installing system-level software that requires administrator rights.

### 8.6 What to read when you wake up

After all stages have been handled, the orchestrator writes `.pipeline/SUMMARY.md`, which contains: how to run it, the result of each stage (done / partially done / skipped), the plan adjustment log, "For you to handle" sorted by importance, known remaining issues, and the key decisions made on your behalf; in parallel mode it also gives the integration branch name and how to merge it.

### 8.7 Things outside the flow that can still stall it

The skill doesn't control these two situations; set them up before running:

1. **Permission approval**: when the permission mode isn't auto, the run stops at operations that need approval and waits for someone to click.
2. **Computer sleep**: once the computer sleeps, the session is interrupted, and the scheduled wake-up can't be relied on either. Turn off sleep in the system power settings. After an interruption, `/pipeline continue` picks the run up again.

### 8.8 Quota nearly used up: pause and wake on a schedule

Hitting the quota limit would stop the pipeline halfway, and by then the main agent itself might be unable to do anything, so it has to stop **in advance**.

- **When to check**: there must be a fresh reading (`get_usage`) before every task dispatch. It usually goes in the same message as the PROGRESS.md update after receiving a sub-agent's result, so it adds almost no turns; a single call returns about a few hundred tokens (estimate).
- **Thresholds**: pause when 5-hour usage > `LIMIT_5H` (90%); use the stricter `LIMIT_5H_PARALLEL` (80%) when two or more agents are about to be dispatched at once (parallel testers or a parallel development wave), because several long tasks running at once use up the quota quickly; pause when any weekly usage > `LIMIT_WEEK` (90%).
- **Pausing**: the result in hand is recorded as usual; a one-shot job is created with `CronCreate`, timed at the reset time of the window that is over the limit (the latest if several are), rounded up to the minute plus 1 minute, plus 2 more minutes if it lands on the hour or half hour (one-shot jobs may fire up to 90 seconds early at those two points). To convert UTC to the scheduler's time zone, the local time from the command line isn't used; instead, a probe job that runs every minute is created, the next run time it returns is compared with the current UTC time to get the offset, and the probe job is then deleted (in practice we have seen the `TZ` environment variable disagree with the system time zone, putting the command-line time off by more than ten hours). The current step in PROGRESS.md is recorded as "Waiting for quota", and **the status stays "Running"**.
- **Waking up**: it is the same conversation, so sub-agents can still be reused. The quota is re-checked first, and if it is still over the limit, a new job is scheduled.
- **Hitting the limit midway**: when a sub-agent returns because of a quota error, it is treated as over the limit; after waking up, the same agent is told to carry on, and this doesn't count as a fix round.
- **Fallback**: if there is no tool for reading the quota, the check is skipped; if a scheduled job can't be created, this is recorded under "For you to handle", and the user is asked to type `/pipeline continue` after the reset.

**Why `CronCreate`**: it wakes the same conversation, where the context and sub-agents are still there, and it can also target a specific date several days ahead (for the weekly quota). The price is that the job exists only in the current session. Cross-session scheduled task tools would open a brand-new conversation, so they weren't used.

---

## 9. Adjustable parameters

| Parameter | Location | Default | Description |
|---|---|---|---|
| `MAX_FIX` | `SKILL.md`, iron rule 5 | 3 | Maximum fix rounds per test batch; once reached, the planner agent replans |
| `MAX_REPLAN` | `SKILL.md`, iron rule 5 | 2 | Maximum replans per stage; once reached, it is recorded as a remaining issue |
| `ROTATE_EVERY` | `SKILL.md`, reuse rules | 3 | How many consecutive stages a developer agent serves before being replaced (tester agents are replaced between batches) |
| `TEST_BATCH` | `SKILL.md`, efficient testing rules | 3 | How many stages make up a test batch, split by the main agent after the plan is final |
| `LIMIT_5H` / `LIMIT_5H_PARALLEL` | `SKILL.md`, quota check | 90% / 80% | 5-hour quota pause thresholds; the latter applies before dispatching two or more agents at once (parallel testers or a parallel development wave) |
| `PARALLEL_MAX` | `SKILL.md`, iron rules | 2 | Maximum developer agents running at the same time within one wave in parallel mode |
| `LIMIT_WEEK` | `SKILL.md`, quota check | 90% | Weekly quota pause threshold |

The role files are plain Markdown, with no header settings such as `model` or `tools`.

---

## 10. Known limitations

- **Cost**: multiple stages and multiple test rounds consume a lot of tokens, more noticeably for bigger projects.
- **The constraints are "soft"**: rules such as "the orchestrator does no work" and "testing doesn't modify source code" are written in prompts; models usually follow them, but they aren't enforced in code (the tester agent is a general-purpose sub-agent with no tool-level restriction).
- **The main agent can't sense how much context a sub-agent has used**, so rotation relies on the sub-agents' compaction reports and fixed rules.
- **Quota checks happen only between tasks** (see 8.8): a long task can still hit the limit midway; reading the quota depends on a Claude desktop app tool; the scheduled wake-up requires the app to stay open and the computer not to sleep.
- **Sub-agents can't communicate directly** or ask questions midway; all information goes through the main agent and files.
- **Plan quality sets the ceiling**: if the requirements themselves are vague, the planner agent can only make assumptions, so it is best to spell out features, tech stack preferences, and ways of acceptance as clearly as possible in the requirements.

## Appendix: efficient testing (v1.3.0)
Measurements showed that tester agents took about 40% of all tokens, at 30–40 minutes per run: developers had already written plenty of tests, and testers wrote another set; testing went too deep; every tester agent re-read the plan, reports, and design documents before starting; and there was no checklist or time limit. The countermeasures in v1.3.0:

1. **The main agent leads, and batches are planned in advance**: once the plan is final, the main agent splits the stages into test batches (3 stages per batch by default) based on the execution order, dependencies, and "Test immediately" marks, and writes them into the "Test batch table" in PROGRESS.md; a batch is tested only after it is fully developed, and the main agent re-splits after plan adjustments. When to test, what scope, how many tester agents, and whether to adopt a sub-agent's suggestion are all decided by the main agent; the main agent itself only writes orchestration records and doesn't write checklists or reports for the sub-agents.
2. **Developers ship an acceptance script**: it checks the acceptance criteria automatically and prints a PASS/FAIL table, and later stages append to it; whatever it can't cover is listed as "Not covered by acceptance".
3. **Testers only fill gaps**: run acceptance first; mutation checks, multi-timezone sweeps, and repeated full-suite runs are forbidden; for suspected flakiness, only the failing case is rerun 3 times.
4. **Fixed checklist + budget**: about 25 items and 30–40 minutes; on timeout, the report is delivered first with unverified items marked; reports contain only the results table, failure details, and screenshot paths. The planner agent writes every acceptance criterion as "type / Verify / Pass when".
5. **Parallel testing**: projects with a UI get two tester agents at once, "Data & API" and "UI & visual" (one of the exceptions to "chained, not concurrent").
6. **Fix everything together and retest only the failed items**; tester agents are reused within a batch and replaced only between batches.
7. **Parallel mode (optional, on only when explicitly requested at startup)**:
   - Prerequisite: the project is a git repository with at least one commit; otherwise it automatically falls back to serial execution and says so under "For you to handle".
   - The planner agent marks each stage's "File scope" and the "Waves" in the plan: the stages in one wave have all their dependencies satisfied, their file scopes are pairwise disjoint, shared files (lock files, routing entry points, and so on) don't appear in more than one of them, and each wave has at most PARALLEL_MAX = 2 stages.
   - The main agent creates a worktree for the integration branch; each stage cuts its own worktree and branch from the integration branch, gets its own developer agent, developed at the same time, and each commits once.
   - When a wave ends, the main agent merges the stage branches into the integration branch in execution order; conflicts are resolved by a developer agent. The main agent only runs git commands and doesn't change code.
   - Stages of the same wave are tested in the same batch, and both testing and fixing happen on the integration branch. At wrap-up the integration branch is kept and not merged into the user's own branch; the user reviews it and merges it themselves.
