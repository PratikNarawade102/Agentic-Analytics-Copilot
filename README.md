# Agentic Analytics Copilot

Ask a business question in plain English; a multi-agent layer selects a registered
analytical tool, validates the arguments, executes deterministic Python, and
returns the answer with the parameters it used.

**The model never computes a number.** It routes and fills parameters. Every
figure in every answer comes from code in `app/tools.py`. That single design rule
is what makes the output safe to put in front of business users.

```bash
pip install -r requirements.txt
uvicorn app.api:app --reload
curl -s localhost:8000/ask -H 'content-type: application/json' \
     -d '{"question":"What are the top 3 products by revenue in 2025?"}' | jq
```

```json
{
  "status": "ok",
  "tool": "top_entities",
  "parameters": {"dimension":"product","metric":"revenue","n":3,
                 "start":"2025-01-01","end":"2025-12-31"},
  "answer": "Top 3 by revenue: Delta (71,745,093), Gamma (59,897,355), Beta (41,959,448).
             Delta leads with 35.8% of the filtered total.",
  "steps": [{"step":"plan", ...},{"step":"validate", ...},{"step":"execute", ...}]
}
```

---

## Why this exists

Business users have a constant stream of small analytical questions - top N,
trend, share, period comparison. Each one is a ticket for an analyst, and the
turnaround means people stop asking questions they would like answered. This
puts the questions directly in their hands without giving up correctness.

## Architecture

```
question
   |
   v
PLANNER            LLM (tool catalogue in the prompt, strict JSON out)
                   or offline heuristic router - same interface
   |  {tool, parameters}
   v
VALIDATOR          tool exists? required params present?
                   values inside the data's actual coverage?
                   -> otherwise a clarifying question, never a guess
   |  clean parameters
   v
TOOL REGISTRY      plain Python functions with declared schemas
   |  result dict
   v
NARRATOR           deterministic templates - no model, no drift
   |
   v
answer + full trace (plan, validation, execution, latency)
```

### The two planners

| | `LLMPlanner` | `HeuristicPlanner` |
|---|---|---|
| How | OpenAI-compatible chat API, tool catalogue in the prompt, `temperature=0`, JSON response format | keyword routing |
| Needs | `OPENAI_API_KEY` | nothing |
| Used for | production-style routing on messy phrasing | offline default, CI, and the control arm in evaluation |

Keeping both is deliberate: the same evaluation set scores either one, so
"does the LLM actually beat keywords here?" is a number rather than an opinion.

## Evaluation

An agent without an evaluation harness is a demo. `eval/questions.yaml` holds
18 cases with the tool each should pick and the parameters that matter,
including four that **must be refused or clarified** rather than answered.

```bash
python -m eval.run_eval                       # offline heuristic planner
OPENAI_API_KEY=... python -m eval.run_eval --planner llm
```

Offline planner, current suite:

| Metric | Result |
|---|---|
| Tool accuracy (answerable questions) | **100.0%** (14/14) |
| Parameter accuracy | **96.6%** (28/29) |
| Refusal behaviour (out-of-scope handled safely) | **100.0%** (4/4) |
| Median latency | 1.1 ms |

### The one failure, and why it is in the README

`"Give me the product mix of revenue for the South region"` - the heuristic sees
the word *region* and splits by region, when the user asked for the **product**
mix *filtered to* a region. It is a keyword collision between the dimension and
the filter, and it is exactly the class of failure a language model handles
better than string matching. It stays in the suite as a regression test.

Running the LLM planner on the same suite gives a directly comparable set of
numbers - that comparison is the argument for using a model at all.

## Safety and correctness

- **Computation is never delegated to the model.** Numbers come from `app/tools.py`.
- **Nothing proposed reaches the data unvalidated.** Unknown products, invalid
  metrics and impossible dates are caught in `app/validate.py` and turned into a
  clarifying question.
- **Ambiguity is answered with a question, not a guess** - the failure mode that
  gets someone quoting the wrong period in a meeting.
- **Dates just outside coverage are clamped with an explicit note** rather than
  silently extended.
- **Every answer carries its trace**: the plan, the validation result, the exact
  parameters executed, and latency. A system whose decisions you cannot see is a
  system you cannot debug.

## Repository layout

```
app/data.py       synthetic 24-month business dataset (deterministic)
app/tools.py      tool registry: top_entities, trend_over_time, share_by_segment,
                  compare_periods, summary_stats - each with a declared schema
app/validate.py   schema + coverage validation, clarification messages
app/planner.py    LLMPlanner (OpenAI-compatible) and HeuristicPlanner
app/agent.py      orchestration: plan -> validate -> execute -> narrate, with trace
app/api.py        FastAPI: POST /ask, GET /tools, GET /health
eval/             question set and scoring harness
tests/            22 tests: tools, routing, validation, API
```

## Run it

```bash
make install     # pip install -r requirements.txt
make test        # 22 tests
make eval        # scores the planner, writes results/eval_heuristic.json
make run         # uvicorn on :8000, docs at /docs
make docker      # build and run the container
```

CI (`.github/workflows/ci.yml`) runs the tests and the evaluation harness on
every push and uploads the evaluation results as an artifact.

## Limitations - read before judging it

- The dataset is synthetic and small; nothing here addresses warehouse-scale data.
- The narrator is template-based, so answers are rigid by design. Phrasing variety
  would mean letting a model write the sentence, which reintroduces the risk of a
  fluent but wrong statement.
- No authentication, rate limiting, or per-user data permissions. A production
  version needs all three.
- The LLM planner has no caching or cost controls yet; both belong in the next
  iteration alongside clarification as a first-class behaviour rather than an
  exception path.
