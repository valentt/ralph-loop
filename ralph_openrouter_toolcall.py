#!/usr/bin/env python
"""
Ralph OpenRouter Tool Call - OpenRouter API caller with function calling.

Forked from ralph_ollama_toolcall.py. Uses OpenRouter (OpenAI-compatible) API
instead of Ollama. No local GPU needed. Tool capabilities:
- read_file(path)       - read file contents
- write_file(path, content) - write/create file
- run_command(cmd)      - execute shell command (sandboxed)
- list_files(directory) - list directory contents

Tool execution loop: send -> detect tool_calls -> execute -> feed result -> repeat
until model produces final text response (no more tool calls).

Usage:
  ralph_ollama_toolcall.py <ollama_url> <model> <system_prompt_file> <user_prompt_file> [options]

Options:
  --temperature N       Temperature 0.0-1.0 (default: 0.7)
  --workspace DIR       Sandbox root for file ops (default: agent dir)
  --max-rounds N        Max tool call rounds (default: 15)
  --timeout N           Command timeout in seconds (default: 30)
  --no-tools            Disable tools (behave like ralph_ollama_call.py)
  --verbose             Print tool calls to stderr
"""
import io
import json
import os
import pathlib
import re
import subprocess
import sys
import time
import urllib.request

# Force UTF-8 stdout on Windows
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')
sys.stderr = io.TextIOWrapper(sys.stderr.buffer, encoding='utf-8', errors='replace')

# ============================================================
# Tool Definitions (Ollama format)
# ============================================================
TOOL_DEFINITIONS = [
    {
        "type": "function",
        "function": {
            "name": "read_file",
            "description": "Read the contents of a file. Path is relative to workspace.",
            "parameters": {
                "type": "object",
                "properties": {
                    "path": {
                        "type": "string",
                        "description": "File path relative to workspace directory"
                    }
                },
                "required": ["path"]
            }
        }
    },
    {
        "type": "function",
        "function": {
            "name": "write_file",
            "description": "Write content to a file. Creates parent directories if needed. Path is relative to workspace.",
            "parameters": {
                "type": "object",
                "properties": {
                    "path": {
                        "type": "string",
                        "description": "File path relative to workspace directory"
                    },
                    "content": {
                        "type": "string",
                        "description": "Content to write to the file"
                    }
                },
                "required": ["path", "content"]
            }
        }
    },
    {
        "type": "function",
        "function": {
            "name": "run_command",
            "description": "Execute a shell command and return stdout/stderr. Commands run in workspace directory with timeout.",
            "parameters": {
                "type": "object",
                "properties": {
                    "cmd": {
                        "type": "string",
                        "description": "Shell command to execute"
                    }
                },
                "required": ["cmd"]
            }
        }
    },
    {
        "type": "function",
        "function": {
            "name": "list_files",
            "description": "List files and directories. Path is relative to workspace. Returns names with / suffix for directories.",
            "parameters": {
                "type": "object",
                "properties": {
                    "directory": {
                        "type": "string",
                        "description": "Directory path relative to workspace (default: '.')"
                    }
                },
                "required": []
            }
        }
    }
]

# ============================================================
# Safety: Command whitelist patterns
# ============================================================
ALLOWED_COMMANDS = [
    # Python
    r'^python3?\s', r'^pip\s',
    # File ops
    r'^cat\s', r'^head\s', r'^tail\s', r'^wc\s', r'^diff\s',
    r'^mkdir\s', r'^cp\s', r'^mv\s', r'^ls\b', r'^find\s',
    r'^grep\s', r'^sort\s', r'^uniq\s', r'^tr\s', r'^cut\s',
    r'^sed\s', r'^awk\s',
    # Dev tools
    r'^git\s', r'^pytest\b', r'^npm\s', r'^node\s',
    r'^cargo\s', r'^go\s', r'^make\b',
    # System info (read-only)
    r'^echo\s', r'^printf\s', r'^date\b', r'^whoami\b',
    r'^pwd\b', r'^env\b', r'^which\s', r'^type\s',
    r'^curl\s', r'^wget\s',
]

BLOCKED_PATTERNS = [
    r'\brm\s+-rf\s+/', r'\bsudo\b', r'\bchmod\b', r'\bchown\b',
    r'\bkill\b', r'\bkillall\b', r'\bshutdown\b', r'\breboot\b',
    r'\bdd\s+', r'\bmkfs\b', r'\bfdisk\b', r'\bformat\b',
    r'>\s*/dev/', r'/etc/passwd', r'/etc/shadow',
    r'\beval\b', r'\bexec\b.*\|', r'\$\(.*\$\(',  # nested command substitution
]


def is_command_safe(cmd: str) -> tuple[bool, str]:
    """Check if command is allowed. Returns (safe, reason)."""
    cmd_stripped = cmd.strip()

    # Check blocked patterns first
    for pattern in BLOCKED_PATTERNS:
        if re.search(pattern, cmd_stripped):
            return False, f"Blocked pattern: {pattern}"

    # Check if command starts with an allowed prefix
    for pattern in ALLOWED_COMMANDS:
        if re.match(pattern, cmd_stripped):
            return True, "Allowed"

    # Pipe chains: check first command
    if '|' in cmd_stripped:
        first_cmd = cmd_stripped.split('|')[0].strip()
        for pattern in ALLOWED_COMMANDS:
            if re.match(pattern, first_cmd):
                return True, "Allowed (pipe chain)"

    return False, f"Command not in whitelist. Allowed: python, git, grep, cat, ls, pytest, npm, etc."


def resolve_safe_path(workspace: pathlib.Path, relative_path: str) -> tuple[pathlib.Path, str]:
    """Resolve path within workspace sandbox. Returns (path, error_or_none)."""
    try:
        # Normalize and resolve
        target = (workspace / relative_path).resolve()
        workspace_resolved = workspace.resolve()

        # Path traversal check
        if not str(target).startswith(str(workspace_resolved)):
            return target, f"Path escapes workspace: {relative_path}"

        return target, None
    except Exception as e:
        return workspace / relative_path, str(e)


# ============================================================
# Tool Execution
# ============================================================
def execute_tool(name: str, arguments: dict, workspace: pathlib.Path,
                 cmd_timeout: int, verbose: bool) -> str:
    """Execute a tool and return result string."""

    if verbose:
        print(f"  [TOOL] {name}({json.dumps(arguments, ensure_ascii=False)[:200]})", file=sys.stderr)

    try:
        if name == "read_file":
            path = arguments.get("path", "")
            target, err = resolve_safe_path(workspace, path)
            if err:
                return f"ERROR: {err}"
            if not target.exists():
                return f"ERROR: File not found: {path}"
            if not target.is_file():
                return f"ERROR: Not a file: {path}"
            content = target.read_text(encoding='utf-8', errors='replace')
            # Truncate very large files
            if len(content) > 50000:
                return content[:50000] + f"\n\n[TRUNCATED: {len(content)} total chars, showing first 50000]"
            return content

        elif name == "write_file":
            path = arguments.get("path", "")
            content = arguments.get("content", "")
            target, err = resolve_safe_path(workspace, path)
            if err:
                return f"ERROR: {err}"
            # Create parent dirs
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(content, encoding='utf-8')
            return f"OK: Wrote {len(content)} chars to {path}"

        elif name == "run_command":
            cmd = arguments.get("cmd", "")
            safe, reason = is_command_safe(cmd)
            if not safe:
                return f"BLOCKED: {reason}"

            try:
                result = subprocess.run(
                    cmd,
                    shell=True,
                    cwd=str(workspace),
                    capture_output=True,
                    text=True,
                    timeout=cmd_timeout,
                    env={**os.environ, 'PYTHONIOENCODING': 'utf-8'}
                )
                output = ""
                if result.stdout:
                    output += result.stdout
                if result.stderr:
                    output += f"\n[STDERR]\n{result.stderr}"
                output += f"\n[EXIT CODE: {result.returncode}]"
                # Truncate large output
                if len(output) > 20000:
                    output = output[:20000] + f"\n[TRUNCATED: {len(output)} total chars]"
                return output.strip()
            except subprocess.TimeoutExpired:
                return f"ERROR: Command timed out after {cmd_timeout}s"

        elif name == "list_files":
            directory = arguments.get("directory", ".")
            target, err = resolve_safe_path(workspace, directory)
            if err:
                return f"ERROR: {err}"
            if not target.exists():
                return f"ERROR: Directory not found: {directory}"
            if not target.is_dir():
                return f"ERROR: Not a directory: {directory}"

            entries = []
            for item in sorted(target.iterdir()):
                name_str = item.name
                if item.is_dir():
                    name_str += "/"
                entries.append(name_str)
            return "\n".join(entries) if entries else "(empty directory)"

        else:
            return f"ERROR: Unknown tool: {name}"

    except PermissionError:
        return f"ERROR: Permission denied"
    except Exception as e:
        return f"ERROR: {type(e).__name__}: {e}"


# ============================================================
# Ollama API with Tool Loop
# ============================================================
def get_openrouter_key() -> str:
    """Load OpenRouter API key from env or .env files."""
    key = os.environ.get('OPENROUTER_API_KEY', '')
    if key:
        return key
    for p in [
        pathlib.Path(__file__).parent.parent.parent / '.env',
        pathlib.Path(__file__).parent / '.env',
    ]:
        try:
            for line in open(p, 'r'):
                if line.startswith('OPENROUTER_API_KEY='):
                    return line.strip().split('=', 1)[1]
        except FileNotFoundError:
            continue
    return ''


def call_ollama(ollama_url: str, model: str, messages: list,
                tools: list | None, temperature: float) -> dict:
    """OpenRouter API call (OpenAI-compatible). Returns normalized response."""
    api_key = get_openrouter_key()
    if not api_key:
        raise RuntimeError("No OPENROUTER_API_KEY found in env or .env")

    payload = {
        'model': model,
        'messages': messages,
        'temperature': temperature,
        'max_tokens': 4096,
    }
    if tools:
        payload['tools'] = tools

    data = json.dumps(payload).encode()
    req = urllib.request.Request(
        'https://openrouter.ai/api/v1/chat/completions',
        data=data,
        headers={
            'Content-Type': 'application/json',
            'Authorization': f'Bearer {api_key}',
            'HTTP-Referer': 'https://github.com/valentt/ralph-loop',
        }
    )
    resp = urllib.request.urlopen(req, timeout=300)
    result = json.loads(resp.read())

    # Normalize OpenAI format to Ollama format for compatibility
    choice = result.get('choices', [{}])[0]
    msg = choice.get('message', {})
    # OpenAI tool_calls have id field, normalize
    return {'message': msg}


def tool_loop(ollama_url: str, model: str, messages: list,
              workspace: pathlib.Path, max_rounds: int,
              cmd_timeout: int, temperature: float, verbose: bool) -> str:
    """
    Run the tool calling loop until model produces final text.

    Returns the final text content from the model.
    """
    tools = TOOL_DEFINITIONS
    all_text_parts = []

    for round_num in range(1, max_rounds + 1):
        if verbose:
            print(f"  [ROUND {round_num}/{max_rounds}]", file=sys.stderr)

        response = call_ollama(ollama_url, model, messages, tools, temperature)
        msg = response.get('message', {})

        # Collect any text content
        content = msg.get('content', '')
        if content:
            all_text_parts.append(content)

        # Check for tool calls
        tool_calls = msg.get('tool_calls', [])
        if not tool_calls:
            # No tool calls = final response
            if verbose:
                print(f"  [DONE] Final response after {round_num} rounds", file=sys.stderr)
            break

        # Append assistant message with tool calls to conversation
        messages.append(msg)

        # Execute each tool call and feed results back
        for tc in tool_calls:
            func = tc.get('function', {})
            tool_name = func.get('name', 'unknown')
            tool_args = func.get('arguments', {})

            # Handle string arguments (some models return JSON string)
            if isinstance(tool_args, str):
                try:
                    tool_args = json.loads(tool_args)
                except json.JSONDecodeError:
                    tool_args = {"raw": tool_args}

            result = execute_tool(tool_name, tool_args, workspace, cmd_timeout, verbose)

            if verbose:
                preview = result[:100].replace('\n', '\\n')
                print(f"  [RESULT] {preview}...", file=sys.stderr)

            # Feed tool result back
            messages.append({
                'role': 'tool',
                'content': result
            })
    else:
        # Max rounds reached
        if verbose:
            print(f"  [LIMIT] Max rounds ({max_rounds}) reached", file=sys.stderr)
        all_text_parts.append(f"\n[Ralph: stopped after {max_rounds} tool rounds]")

    return '\n'.join(all_text_parts) if all_text_parts else content


# ============================================================
# Main
# ============================================================
def main():
    # Parse args (positional + optional flags)
    args = sys.argv[1:]

    if len(args) < 4 or '--help' in args or '-h' in args:
        print(__doc__, file=sys.stderr)
        sys.exit(0 if '--help' in args or '-h' in args else 1)

    ollama_url = args[0]
    model = args[1]
    system_file = args[2]
    user_file = args[3]

    # Defaults
    temperature = 0.7
    workspace = pathlib.Path(system_file).parent.resolve()
    max_rounds = 15
    cmd_timeout = 30
    use_tools = True
    verbose = False

    # Parse optional flags
    i = 4
    while i < len(args):
        if args[i] == '--temperature' and i + 1 < len(args):
            temperature = float(args[i + 1])
            i += 2
        elif args[i] == '--workspace' and i + 1 < len(args):
            workspace = pathlib.Path(args[i + 1]).resolve()
            i += 2
        elif args[i] == '--max-rounds' and i + 1 < len(args):
            max_rounds = int(args[i + 1])
            i += 2
        elif args[i] == '--timeout' and i + 1 < len(args):
            cmd_timeout = int(args[i + 1])
            i += 2
        elif args[i] == '--no-tools':
            use_tools = False
            i += 1
        elif args[i] == '--verbose':
            verbose = True
            i += 1
        else:
            # Legacy: 5th positional arg = temperature
            try:
                temperature = float(args[i])
                i += 1
            except ValueError:
                print(f"WARNING: Unknown argument: {args[i]}", file=sys.stderr)
                i += 1

    # Read prompts
    with open(system_file, 'r', encoding='utf-8', errors='replace') as f:
        system_prompt = f.read()
    with open(user_file, 'r', encoding='utf-8', errors='replace') as f:
        user_prompt = f.read()

    messages = [
        {'role': 'system', 'content': system_prompt},
        {'role': 'user', 'content': user_prompt},
    ]

    if verbose:
        print(f"[CONFIG] model={model}, tools={'ON' if use_tools else 'OFF'}, "
              f"workspace={workspace}, max_rounds={max_rounds}, timeout={cmd_timeout}s",
              file=sys.stderr)

    try:
        if use_tools:
            result = tool_loop(
                ollama_url, model, messages, workspace,
                max_rounds, cmd_timeout, temperature, verbose
            )
        else:
            # No tools mode (backward compatible)
            response = call_ollama(ollama_url, model, messages, None, temperature)
            result = response.get('message', {}).get('content', '')

        print(result)

    except Exception as e:
        print(f'ERROR: {e}', file=sys.stderr)
        sys.exit(1)


if __name__ == '__main__':
    main()
