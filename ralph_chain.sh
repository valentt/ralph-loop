#!/bin/bash
#
# Ralph Chain - Worker + Reviewer sequential loop
#
# Usage:
#   ./ralph_chain.sh --task ./my-task --worker-iterations 10 --reviewer-iterations 3
#
# Architecture:
#   1. Runs Ralph WORKER loop for N iterations (generates/expands content)
#   2. Worker's STATE.md is copied into reviewer's input
#   3. Runs Ralph REVIEWER loop for M iterations (validates/critiques)
#   4. Reviewer's REPORT.md is the final output
#   5. Notifies supervising agent (optional)
#
# Sequential execution = no double VRAM usage (same GPU, one model at a time)
#
# Task directory structure:
#   my-task/
#   ├── worker/
#   │   ├── PROMPT.md     (task instructions)
#   │   └── STATE.md      (auto-generated, accumulates work)
#   └── reviewer/
#       ├── PROMPT.md     (review instructions)
#       └── STATE.md      (auto-generated, review findings)
#

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Defaults
TASK_DIR=""
WORKER_ITERATIONS=10
REVIEWER_ITERATIONS=3
MODEL="qwen3.5:latest"
OLLAMA_URL="http://localhost:11434"
TEMPERATURE=0.7
NOTIFY=""
SKILLS=""
USE_TOOLS=false

while [[ $# -gt 0 ]]; do
  case $1 in
    --task)
      TASK_DIR="$2"
      shift 2
      ;;
    --worker-iterations|-w)
      WORKER_ITERATIONS="$2"
      shift 2
      ;;
    --reviewer-iterations|-r)
      REVIEWER_ITERATIONS="$2"
      shift 2
      ;;
    --model|-m)
      MODEL="$2"
      shift 2
      ;;
    --ollama-url)
      OLLAMA_URL="$2"
      shift 2
      ;;
    --temperature|-t)
      TEMPERATURE="$2"
      shift 2
      ;;
    --notify)
      NOTIFY="$2"
      shift 2
      ;;
    --no-notify)
      NOTIFY=""
      shift
      ;;
    --skills|-s)
      SKILLS="$2"
      shift 2
      ;;
    --tools)
      USE_TOOLS=true
      shift
      ;;
    --help|-h)
      echo "Ralph Chain - Worker + Reviewer sequential loop"
      echo ""
      echo "Usage: ./ralph_chain.sh --task <dir> [options]"
      echo ""
      echo "Options:"
      echo "  --task <dir>              Task directory with worker/ and reviewer/ subdirs (required)"
      echo "  --worker-iterations <n>   Worker loop iterations (default: 10)"
      echo "  --reviewer-iterations <n> Reviewer loop iterations (default: 3)"
      echo "  --model <name>            Ollama model (default: qwen3.5:latest)"
      echo "  --ollama-url <url>        Ollama API URL (default: http://localhost:11434)"
      echo "  --temperature <n>         Temperature 0.0-1.0 (default: 0.7)"
      echo "  --notify <agent>          Agent to notify when done (optional)"
      echo "  --no-notify               Skip notification"
      echo "  --skills <list>           Comma-separated skills or 'all' (passed to worker+reviewer)"
      echo "  --tools                   Enable tool use for worker (read/write files, run commands)"
      echo ""
      echo "Task directory must contain:"
      echo "  worker/PROMPT.md    - Task instructions for the worker"
      echo "  reviewer/PROMPT.md  - Review criteria for the reviewer"
      echo ""
      echo "Flow: Worker (N iterations) -> STATE copied to reviewer -> Reviewer (M iterations) -> REPORT"
      exit 0
      ;;
    *)
      echo "ERROR: Unknown option: $1"
      exit 1
      ;;
  esac
done

if [ -z "$TASK_DIR" ]; then
  echo "ERROR: --task is required"
  exit 1
fi

if [ ! -d "$TASK_DIR" ]; then
  echo "ERROR: Task directory not found: $TASK_DIR"
  exit 1
fi

TASK_DIR="$(cd "$TASK_DIR" && pwd)"
WORKER_DIR="$TASK_DIR/worker"
REVIEWER_DIR="$TASK_DIR/reviewer"
CHAIN_LOG="$TASK_DIR/chain.log"

# Validate structure
if [ ! -d "$WORKER_DIR" ] || [ ! -f "$WORKER_DIR/PROMPT.md" ]; then
  echo "ERROR: Missing worker/PROMPT.md in $TASK_DIR"
  exit 1
fi

if [ ! -d "$REVIEWER_DIR" ] || [ ! -f "$REVIEWER_DIR/PROMPT.md" ]; then
  echo "ERROR: Missing reviewer/PROMPT.md in $TASK_DIR"
  exit 1
fi

CHAIN_START=$(date +%s)

echo "========================================="
echo "  RALPH CHAIN: Worker + Reviewer"
echo "========================================="
echo "Task:       $TASK_DIR"
echo "Model:      $MODEL"
echo "Worker:     $WORKER_ITERATIONS iterations"
echo "Reviewer:   $REVIEWER_ITERATIONS iterations"
echo "Skills:     ${SKILLS:-none}"
echo "Notify:     ${NOTIFY:-none}"
echo "========================================="
echo ""

echo "[$(date '+%Y-%m-%d %H:%M:%S')] CHAIN START" >> "$CHAIN_LOG"

# ===== PHASE 1: WORKER =====
echo ">>> PHASE 1: WORKER ($WORKER_ITERATIONS iterations)"
echo "---"

WORKER_SKILLS_ARG=""
[ -n "$SKILLS" ] && WORKER_SKILLS_ARG="--skills $SKILLS"
WORKER_TOOLS_ARG=""
[ "$USE_TOOLS" = true ] && WORKER_TOOLS_ARG="--tools-verbose"

bash "$SCRIPT_DIR/ralph.sh" \
  --agent "$WORKER_DIR" \
  --iterations "$WORKER_ITERATIONS" \
  --model "$MODEL" \
  --ollama-url "$OLLAMA_URL" \
  --temperature "$TEMPERATURE" \
  $WORKER_SKILLS_ARG \
  $WORKER_TOOLS_ARG \
  --no-notify

WORKER_EXIT=$?

if [ $WORKER_EXIT -ne 0 ]; then
  echo ""
  echo "WARNING: Worker exited with code $WORKER_EXIT (may have partial results)"
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] Worker exited with code $WORKER_EXIT" >> "$CHAIN_LOG"
fi

# Check if worker produced any output (STATE.md must exist and be non-empty)
if [ ! -s "$WORKER_DIR/STATE.md" ]; then
  echo "ERROR: Worker produced no output. Aborting chain."
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] CHAIN ABORT: No worker output" >> "$CHAIN_LOG"
  exit 1
fi

echo ""
echo "[$(date '+%Y-%m-%d %H:%M:%S')] Worker completed" >> "$CHAIN_LOG"

# ===== BRIDGE: Copy worker output to reviewer input =====
echo ">>> BRIDGE: Passing worker output to reviewer"
echo "---"

# Prepend worker's final STATE to reviewer's PROMPT context
REVIEWER_INPUT="$REVIEWER_DIR/_worker_output.md"
{
  echo "## Worker Output (from $WORKER_ITERATIONS iterations)"
  echo ""
  cat "$WORKER_DIR/STATE.md"
  echo ""
  echo "---"
  echo ""
  echo "## Full Worker Log"
  echo ""
  # Include last 50 lines of worker log for context
  tail -50 "$WORKER_DIR/ralph.log" 2>/dev/null || echo "(no log available)"
} > "$REVIEWER_INPUT"

echo "    Worker STATE.md ($(wc -c < "$WORKER_DIR/STATE.md") bytes) -> reviewer input"
echo ""

# ===== PHASE 2: REVIEWER =====
echo ">>> PHASE 2: REVIEWER ($REVIEWER_ITERATIONS iterations)"
echo "---"

# I7 fix: always overwrite reviewer state with fresh worker output
if [ -s "$REVIEWER_DIR/STATE.md" ]; then
  echo "    (overwriting previous reviewer state with fresh worker output)"
fi
cp "$REVIEWER_INPUT" "$REVIEWER_DIR/STATE.md"

REVIEWER_SKILLS_ARG=""
[ -n "$SKILLS" ] && REVIEWER_SKILLS_ARG="--skills verification,code-review"

bash "$SCRIPT_DIR/ralph.sh" \
  --agent "$REVIEWER_DIR" \
  --iterations "$REVIEWER_ITERATIONS" \
  --model "$MODEL" \
  --ollama-url "$OLLAMA_URL" \
  --temperature "$TEMPERATURE" \
  $REVIEWER_SKILLS_ARG \
  --no-notify

REVIEWER_EXIT=$?

echo ""
echo "[$(date '+%Y-%m-%d %H:%M:%S')] Reviewer completed" >> "$CHAIN_LOG"

# ===== RESULTS =====
CHAIN_END=$(date +%s)
CHAIN_DURATION=$((CHAIN_END - CHAIN_START))

echo "========================================="
echo "  RALPH CHAIN: Complete"
echo "========================================="
echo "Duration:       ${CHAIN_DURATION}s"
echo "Worker output:  $WORKER_DIR/STATE.md"
echo "Reviewer output: $REVIEWER_DIR/STATE.md"
echo "Chain log:      $CHAIN_LOG"
echo "========================================="

echo "[$(date '+%Y-%m-%d %H:%M:%S')] CHAIN DONE in ${CHAIN_DURATION}s" >> "$CHAIN_LOG"

# Cleanup temp files
rm -f "$REVIEWER_INPUT"

# Notify supervising agent (C2 fix: truncate summaries to avoid ARG_MAX)
if [ -n "$NOTIFY" ]; then
  WORKER_SUMMARY=$(head -5 "$WORKER_DIR/STATE.md" 2>/dev/null | head -c 300)
  REVIEWER_SUMMARY=$(head -5 "$REVIEWER_DIR/STATE.md" 2>/dev/null | head -c 300)

  MESSAGE="RALPH CHAIN DONE ($(basename "$TASK_DIR")): Worker ${WORKER_ITERATIONS}it + Reviewer ${REVIEWER_ITERATIONS}it in ${CHAIN_DURATION}s. Model: $MODEL. Review: $REVIEWER_DIR/STATE.md"

  node "$SCRIPT_DIR/send-to-agent.js" --to "$NOTIFY" --from "ralph-chain" --message "$MESSAGE" 2>/dev/null || \
    echo "WARNING: Could not notify $NOTIFY"

  echo "Notified: $NOTIFY"
fi
