#!/bin/bash
#
# Ralph - Supervised Agent Loop Runner (Qwen 3.5 via Ollama)
#
# Usage:
#   ./ralph.sh --agent ./my-agent --iterations 10
#   ./ralph.sh --agent ./my-agent --iterations 5 --model qwen3.5:latest --notify reviewer
#   ./ralph.sh --agent ./my-agent --skills debugging,verification --iterations 5
#
# Based on: https://ghuntley.com/ralph/
#
# Runs a local LLM agent in a loop for N iterations.
# Each iteration: reads PROMPT.md + STATE.md, sends to Ollama, writes response to STATE.md.
# On completion: notifies reviewer agent via send-to-agent.js.
#

# No set -e: we handle errors explicitly per iteration

# Resolve script directory (absolute path for helper scripts)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Cleanup temp files on exit/interrupt (S1)
cleanup() {
  rm -f "$AGENT_DIR/_ralph_user_prompt.tmp" "$AGENT_DIR/ralph_error.tmp" "$AGENT_DIR/ralph_extract_err.tmp" "$AGENT_DIR/_ralph_system_prompt.tmp"
}
trap cleanup EXIT

# Defaults
ITERATIONS=10
NOTIFY=""
AGENT_DIR=""
PROMPT_FILE="PROMPT.md"
STATE_FILE="STATE.md"
MODEL="qwen3.5:latest"
OLLAMA_URL="http://localhost:11434"
TEMPERATURE=0.7
SKILLS=""
SKILLS_DIR="$SCRIPT_DIR/ralph-skills"
USE_TOOLS=false
TOOLS_VERBOSE=false
TOOLS_MAX_ROUNDS=15
TOOLS_CMD_TIMEOUT=30
LOG_FILE=""

# Parse arguments
while [[ $# -gt 0 ]]; do
  case $1 in
    --agent)
      AGENT_DIR="$2"
      shift 2
      ;;
    --iterations|-n)
      ITERATIONS="$2"
      shift 2
      ;;
    --notify)
      NOTIFY="$2"
      shift 2
      ;;
    --prompt)
      PROMPT_FILE="$2"
      shift 2
      ;;
    --state)
      STATE_FILE="$2"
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
    --tools-verbose)
      USE_TOOLS=true
      TOOLS_VERBOSE=true
      shift
      ;;
    --max-rounds)
      TOOLS_MAX_ROUNDS="$2"
      shift 2
      ;;
    --cmd-timeout)
      TOOLS_CMD_TIMEOUT="$2"
      shift 2
      ;;
    --help|-h)
      echo "Ralph - Supervised Agent Loop Runner (Qwen 3.5 via Ollama)"
      echo ""
      echo "Usage: ./ralph.sh --agent <dir> [options]"
      echo ""
      echo "Options:"
      echo "  --agent <dir>       Agent directory with PROMPT.md (required)"
      echo "  --iterations <n>    Number of loop iterations (default: 10)"
      echo "  --notify <agent>    Agent to notify when done (optional)"
      echo "  --no-notify         Skip notification"
      echo "  --prompt <file>     Prompt file name (default: PROMPT.md)"
      echo "  --state <file>      State file for persistence (default: STATE.md)"
      echo "  --model <name>      Ollama model (default: qwen3.5:latest)"
      echo "  --ollama-url <url>  Ollama API URL (default: http://localhost:11434)"
      echo "  --temperature <n>   Temperature 0.0-1.0 (default: 0.7)"
      echo "  --skills <list>     Comma-separated skills or 'all' (default: none)"
      echo "                      Available: debugging, verification, brainstorming,"
      echo "                                 planning, tdd, code-review"
      echo "  --tools             Enable tool use (read/write files, run commands)"
      echo "  --tools-verbose     Enable tools with verbose logging"
      echo "  --max-rounds <n>    Max tool call rounds per iteration (default: 15)"
      echo "  --cmd-timeout <n>   Command timeout in seconds (default: 30)"
      echo ""
      echo "Agent directory must contain:"
      echo "  PROMPT.md  - Task description and instructions"
      echo "  STATE.md   - (auto-created) Persistent state between iterations"
      echo ""
      echo "Examples:"
      echo "  ./ralph.sh --agent ./dev-task --iterations 5"
      echo "  ./ralph.sh --agent ./dev-task --skills debugging,tdd -n 5"
      echo "  ./ralph.sh --agent ./review --skills all --model qwen3.5:35b-a3b -n 3"
      exit 0
      ;;
    *)
      echo "ERROR: Unknown option: $1"
      exit 1
      ;;
  esac
done

# Validate
if [ -z "$AGENT_DIR" ]; then
  echo "ERROR: --agent is required"
  exit 1
fi

# I6: validate iterations is a positive integer
if ! [[ "$ITERATIONS" =~ ^[0-9]+$ ]] || [ "$ITERATIONS" -lt 1 ]; then
  echo "ERROR: --iterations must be a positive integer (got: $ITERATIONS)"
  exit 1
fi

if [ ! -d "$AGENT_DIR" ]; then
  echo "ERROR: Agent directory not found: $AGENT_DIR"
  exit 1
fi

# Resolve to absolute paths
AGENT_DIR="$(cd "$AGENT_DIR" && pwd)"
PROMPT_PATH="$AGENT_DIR/$PROMPT_FILE"
STATE_PATH="$AGENT_DIR/$STATE_FILE"
LOG_FILE="$AGENT_DIR/ralph.log"

if [ ! -f "$PROMPT_PATH" ]; then
  echo "ERROR: Prompt file not found: $PROMPT_PATH"
  exit 1
fi

# Initialize state file if it doesn't exist
if [ ! -f "$STATE_PATH" ]; then
  echo "# State - Auto-managed by Ralph" > "$STATE_PATH"
  echo "" >> "$STATE_PATH"
  echo "## Iteration Log" >> "$STATE_PATH"
  echo "" >> "$STATE_PATH"
fi

# Load skills into system prompt if requested
SYSTEM_PROMPT_PATH="$PROMPT_PATH"
if [ -n "$SKILLS" ]; then
  SYSTEM_PROMPT_TMP="$AGENT_DIR/_ralph_system_prompt.tmp"

  # Map skill names to files
  declare -A SKILL_MAP
  SKILL_MAP[debugging]="systematic-debugging.md"
  SKILL_MAP[verification]="verification.md"
  SKILL_MAP[brainstorming]="brainstorming.md"
  SKILL_MAP[planning]="planning.md"
  SKILL_MAP[tdd]="tdd.md"
  SKILL_MAP[code-review]="code-review.md"

  # Build skill list
  SKILL_FILES=()
  if [ "$SKILLS" = "all" ]; then
    for f in "$SKILLS_DIR"/*.md; do
      [ "$(basename "$f")" = "README.md" ] && continue
      [ -f "$f" ] && SKILL_FILES+=("$f")
    done
  else
    IFS=',' read -ra SKILL_LIST <<< "$SKILLS"
    for skill in "${SKILL_LIST[@]}"; do
      skill=$(echo "$skill" | tr -d ' ')  # trim whitespace
      if [ -n "${SKILL_MAP[$skill]}" ]; then
        SKILL_FILE="$SKILLS_DIR/${SKILL_MAP[$skill]}"
        if [ -f "$SKILL_FILE" ]; then
          SKILL_FILES+=("$SKILL_FILE")
        else
          echo "WARNING: Skill file not found: $SKILL_FILE"
        fi
      else
        echo "WARNING: Unknown skill '$skill'. Available: ${!SKILL_MAP[*]}"
      fi
    done
  fi

  # Combine skills + task prompt into system prompt
  if [ ${#SKILL_FILES[@]} -gt 0 ]; then
    {
      echo "# Active Skills"
      echo ""
      echo "Follow these skills as part of your work process:"
      echo ""
      for sf in "${SKILL_FILES[@]}"; do
        cat "$sf"
        echo ""
        echo "---"
        echo ""
      done
      echo "# Task Prompt"
      echo ""
      cat "$PROMPT_PATH"
    } > "$SYSTEM_PROMPT_TMP"
    SYSTEM_PROMPT_PATH="$SYSTEM_PROMPT_TMP"
    echo "Skills loaded: ${SKILL_FILES[*]##*/}"
  fi
fi

# Check Ollama is running
if ! curl -sf "$OLLAMA_URL/api/tags" > /dev/null 2>&1; then
  echo "ERROR: Ollama not reachable at $OLLAMA_URL"
  echo "Start Ollama first or set --ollama-url"
  exit 1
fi

# Check model is available (C1 fix: no shell injection, use env var)
if ! curl -sf "$OLLAMA_URL/api/show" -d "{\"name\": \"$MODEL\"}" > /dev/null 2>&1; then
  echo "WARNING: Model '$MODEL' not found. Attempting to pull..."
  curl -sf "$OLLAMA_URL/api/pull" -d "{\"name\": \"$MODEL\", \"stream\": false}" > /dev/null 2>&1 || {
    echo "ERROR: Failed to pull model '$MODEL'"
    exit 1
  }
fi

# ============================================================
# PREFLIGHT CHECKS (automated enforcement, automated)
# ============================================================

# P1: Check workspace files for >300 line limit
LARGE_FILES=()
if [ "$USE_TOOLS" = true ]; then
  while IFS= read -r -d '' f; do
    if [[ "$f" == *.py || "$f" == *.js || "$f" == *.ts || "$f" == *.sh || "$f" == *.md ]]; then
      LINE_COUNT=$(wc -l < "$f" 2>/dev/null || echo 0)
      if [ "$LINE_COUNT" -gt 300 ]; then
        LARGE_FILES+=("$(basename "$f"):${LINE_COUNT}L")
      fi
    fi
  done < <(find "$AGENT_DIR" -maxdepth 2 -type f -print0 2>/dev/null)
fi

if [ ${#LARGE_FILES[@]} -gt 0 ]; then
  echo "WARNING: Large files detected in workspace (>300 lines):"
  for lf in "${LARGE_FILES[@]}"; do
    echo "  - $lf"
  done
  echo "  Ralph struggles with files >300 lines. Split first!"
  echo "  Continuing in 5s (Ctrl+C to abort)..."
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] PREFLIGHT WARNING: Large files: ${LARGE_FILES[*]}" >> "$LOG_FILE"
  sleep 5
fi

# P2: Count tasks in PROMPT.md (lines starting with "## Task" or "### Task")
TASK_COUNT=$(grep -cEi '^#{2,3}\s+(task|zadatak)' "$PROMPT_PATH" 2>/dev/null || echo 0)
if [ "$TASK_COUNT" -gt 2 ]; then
  echo "ERROR: PROMPT.md has $TASK_COUNT tasks. Max 2 per Ralph run!"
  echo "  Split into separate runs with 1-2 tasks each."
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] PREFLIGHT BLOCKED: $TASK_COUNT tasks in PRD (max 2)" >> "$LOG_FILE"
  exit 1
fi

# P3: Check if referenced external files (modify/edit targets) are >300 lines
REFERENCED_FILES=$(grep -oiE '(modify|edit|change|update|fix)[[:space:]]+[`"]*[^ `"]+\.(py|js|ts|sh)' "$PROMPT_PATH" 2>/dev/null | grep -oE '[^ `"]+\.(py|js|ts|sh)' || true)
if [ -n "$REFERENCED_FILES" ]; then
  for ref_file in $REFERENCED_FILES; do
    # Try to find the file relative to maja-asistent root
    MAJA_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
    FOUND_PATH=""
    for try_path in "$MAJA_ROOT/$ref_file" "$MAJA_ROOT/scripts/$ref_file" "$AGENT_DIR/$ref_file"; do
      if [ -f "$try_path" ]; then
        FOUND_PATH="$try_path"
        break
      fi
    done
    if [ -n "$FOUND_PATH" ]; then
      REF_LINES=$(wc -l < "$FOUND_PATH" 2>/dev/null || echo 0)
      if [ "$REF_LINES" -gt 300 ]; then
        echo "ERROR: Referenced file '$ref_file' has ${REF_LINES} lines (>300 limit)."
        echo "  Split this file into modules before giving to Ralph!"
        echo "[$(date '+%Y-%m-%d %H:%M:%S')] PREFLIGHT BLOCKED: $ref_file has $REF_LINES lines" >> "$LOG_FILE"
        exit 1
      fi
    fi
  done
fi

echo "=== RALPH: Starting supervised loop ==="
echo "Agent:      $AGENT_DIR"
echo "Model:      $MODEL"
echo "Iterations: $ITERATIONS"
echo "Prompt:     $PROMPT_PATH"
echo "State:      $STATE_PATH"
echo "Skills:     ${SKILLS:-none}"
echo "Tools:      ${USE_TOOLS}"
echo "Notify:     ${NOTIFY:-none}"
echo "Ollama:     $OLLAMA_URL"
echo "======================================="
echo ""

# Log start
echo "[$(date '+%Y-%m-%d %H:%M:%S')] RALPH START: $ITERATIONS iterations, model=$MODEL, skills=${SKILLS:-none}, tools=$USE_TOOLS" >> "$LOG_FILE"

cd "$AGENT_DIR"

COMPLETED=0
FAILED=0
START_TIME=$(date +%s)

for i in $(seq 1 $ITERATIONS); do
  echo ">>> Iteration $i/$ITERATIONS [$(date '+%H:%M:%S')]"

  # Build user prompt with state and iteration context
  USER_PROMPT_TMP="$AGENT_DIR/_ralph_user_prompt.tmp"
  {
    echo "## Current State"
    cat "$STATE_FILE"
    echo ""

    # Mid-loop guidance injection: supervisor can write GUIDANCE.md to steer Ralph
    GUIDANCE_FILE="$AGENT_DIR/GUIDANCE.md"
    if [ -s "$GUIDANCE_FILE" ]; then
      echo "## Supervisor Guidance (READ CAREFULLY - new instructions from supervisor)"
      echo ""
      cat "$GUIDANCE_FILE"
      echo ""
      echo "---"
      echo ""
      # Archive guidance so we don't repeat it, but supervisor can see what was sent
      mv "$GUIDANCE_FILE" "$AGENT_DIR/_guidance_applied_iter${i}.md"
      echo "[$(date '+%Y-%m-%d %H:%M:%S')] Guidance applied at iteration $i" >> "$LOG_FILE"
    fi

    echo "## Iteration"
    echo "This is iteration $i of $ITERATIONS."
    if [ $i -eq $ITERATIONS ]; then
      echo "This is the FINAL iteration. Summarize all work done and any remaining items."
    else
      echo "Continue working on the task. Update the state with your progress."
    fi
    echo ""
    echo "Respond with your work output, then end with a STATE_UPDATE section:"
    echo '```state'
    echo "[Updated state content here - this will be saved for next iteration]"
    echo '```'
  } > "$USER_PROMPT_TMP"

  # Call LLM via helper script (force UTF-8 for Windows)
  # Auto-detect: OpenRouter (cloud, no GPU) vs Ollama (local GPU)
  if [[ "$OLLAMA_URL" == *"openrouter"* ]]; then
    if [ "$USE_TOOLS" = true ]; then
      TOOLS_ARGS="--workspace $AGENT_DIR --max-rounds $TOOLS_MAX_ROUNDS --timeout $TOOLS_CMD_TIMEOUT"
      [ "$TOOLS_VERBOSE" = true ] && TOOLS_ARGS="$TOOLS_ARGS --verbose"
      RESPONSE=$(PYTHONIOENCODING=utf-8 python "$SCRIPT_DIR/ralph_openrouter_toolcall.py" "$OLLAMA_URL" "$MODEL" "$SYSTEM_PROMPT_PATH" "$USER_PROMPT_TMP" --temperature "$TEMPERATURE" $TOOLS_ARGS 2>"$AGENT_DIR/ralph_error.tmp")
    else
      RESPONSE=$(PYTHONIOENCODING=utf-8 python "$SCRIPT_DIR/ralph_openrouter_call.py" "$OLLAMA_URL" "$MODEL" "$SYSTEM_PROMPT_PATH" "$USER_PROMPT_TMP" "$TEMPERATURE" 2>"$AGENT_DIR/ralph_error.tmp")
    fi
  else
    if [ "$USE_TOOLS" = true ]; then
      TOOLS_ARGS="--workspace $AGENT_DIR --max-rounds $TOOLS_MAX_ROUNDS --timeout $TOOLS_CMD_TIMEOUT"
      [ "$TOOLS_VERBOSE" = true ] && TOOLS_ARGS="$TOOLS_ARGS --verbose"
      RESPONSE=$(PYTHONIOENCODING=utf-8 python "$SCRIPT_DIR/ralph_ollama_toolcall.py" "$OLLAMA_URL" "$MODEL" "$SYSTEM_PROMPT_PATH" "$USER_PROMPT_TMP" --temperature "$TEMPERATURE" $TOOLS_ARGS 2>"$AGENT_DIR/ralph_error.tmp")
    else
      RESPONSE=$(PYTHONIOENCODING=utf-8 python "$SCRIPT_DIR/ralph_ollama_call.py" "$OLLAMA_URL" "$MODEL" "$SYSTEM_PROMPT_PATH" "$USER_PROMPT_TMP" "$TEMPERATURE" 2>"$AGENT_DIR/ralph_error.tmp")
    fi
  fi

  if [ $? -eq 0 ] && [ -n "$RESPONSE" ]; then
    COMPLETED=$((COMPLETED + 1))

    # Extract state update if present (I8: capture stderr, don't swallow)
    STATE_UPDATE=$(echo "$RESPONSE" | PYTHONIOENCODING=utf-8 python -c "
import sys, re
text = sys.stdin.read()
m = re.search(r'\x60\x60\x60state\s*\n(.*?)\x60\x60\x60', text, re.DOTALL)
if m:
    print(m.group(1).strip())
else:
    print(text[-2000:] if len(text) > 2000 else text)
" 2>"$AGENT_DIR/ralph_extract_err.tmp")

    if [ $? -ne 0 ] || [ -z "$STATE_UPDATE" ]; then
      EXTRACT_ERR=$(cat "$AGENT_DIR/ralph_extract_err.tmp" 2>/dev/null)
      echo "    WARNING: State extraction failed${EXTRACT_ERR:+: $EXTRACT_ERR}, using truncated response"
      STATE_UPDATE="${RESPONSE:0:2000}"
    fi

    # Update state file atomically (I4: write to tmp then mv)
    STATE_TMP="$STATE_PATH.tmp.$$"
    {
      echo "# State - Updated by Ralph (iteration $i/${ITERATIONS})"
      echo ""
      echo "$STATE_UPDATE"
      echo ""
      echo "---"
      echo "_Last updated: $(date '+%Y-%m-%d %H:%M:%S') | Iteration: $i/${ITERATIONS}_"
    } > "$STATE_TMP" && mv -f "$STATE_TMP" "$STATE_FILE"

    # Save full response to log
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] Iteration $i: OK (${#RESPONSE} chars)" >> "$LOG_FILE"

    # Print summary
    PREVIEW=$(echo "$RESPONSE" | head -5)
    echo "    OK (${#RESPONSE} chars)"
    echo "    $PREVIEW"
    echo ""
  else
    FAILED=$((FAILED + 1))
    ERROR_MSG=$(cat "$AGENT_DIR/ralph_error.tmp" 2>/dev/null || echo "unknown error")
    echo "    FAILED: $ERROR_MSG"
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] Iteration $i: FAILED - $ERROR_MSG" >> "$LOG_FILE"
  fi

  rm -f "$AGENT_DIR/ralph_error.tmp" "$AGENT_DIR/_ralph_user_prompt.tmp"

  # Small delay between iterations (don't hammer Ollama)
  [ $i -lt $ITERATIONS ] && sleep 2
done

END_TIME=$(date +%s)
DURATION=$((END_TIME - START_TIME))

echo ""
echo "=== RALPH: Loop completed ==="
echo "Completed: $COMPLETED/$ITERATIONS ($FAILED failed)"
echo "Duration:  ${DURATION}s"
echo "State:     $STATE_PATH"
echo "Log:       $LOG_FILE"
echo "============================="

echo "[$(date '+%Y-%m-%d %H:%M:%S')] RALPH DONE: $COMPLETED/$ITERATIONS in ${DURATION}s" >> "$LOG_FILE"

# Notify reviewer agent (C2: truncate to avoid ARG_MAX on Windows)
if [ -n "$NOTIFY" ]; then
  FINAL_STATE=$(head -10 "$STATE_FILE" 2>/dev/null | head -c 500)
  MESSAGE="RALPH LOOP DONE: Agent '$(basename "$AGENT_DIR")' completed $COMPLETED/${ITERATIONS} iterations in ${DURATION}s (model: $MODEL). State summary: $FINAL_STATE"

  node "$SCRIPT_DIR/send-to-agent.js" --to "$NOTIFY" --from "ralph" --message "$MESSAGE" 2>/dev/null || \
    echo "WARNING: Could not notify $NOTIFY"

  echo "Notified: $NOTIFY"
fi

echo ""
echo "Ralph finished. Review $STATE_PATH and $LOG_FILE."
