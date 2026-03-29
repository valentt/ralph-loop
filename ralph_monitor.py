#!/usr/bin/env python3
"""Ralph Monitor - Watch and guide Ralph while he works.

Usage:
    # Watch Ralph's progress (polls every 5s)
    python ralph_monitor.py --watch <agent_dir>

    # Show current state
    python ralph_monitor.py --status <agent_dir>

    # Send mid-loop guidance (Ralph reads it next iteration)
    python ralph_monitor.py --guide <agent_dir> --message "Focus on X, skip Y"

    # Send guidance from file
    python ralph_monitor.py --guide <agent_dir> --file guidance.md
"""

import argparse
import json
import os
import sys
import time
from datetime import datetime
from pathlib import Path

# Fix Windows cp1252 encoding for Unicode output (emoji in STATE.md)
if sys.stdout.encoding and sys.stdout.encoding.lower().startswith("cp"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")


def get_iteration_from_state(state_path: Path) -> tuple[int, int]:
    """Parse current iteration from STATE.md header."""
    if not state_path.exists():
        return 0, 0
    try:
        text = state_path.read_text(encoding='utf-8', errors='replace')
        # Pattern: "iteration X/Y" or "Iteration: X/Y"
        import re
        m = re.search(r'iteration[:\s]+(\d+)/(\d+)', text, re.IGNORECASE)
        if m:
            return int(m.group(1)), int(m.group(2))
        # Pattern from Ralph header: "Updated by Ralph (iteration X/Y)"
        m = re.search(r'\(iteration (\d+)/(\d+)\)', text)
        if m:
            return int(m.group(1)), int(m.group(2))
    except Exception:
        pass
    return 0, 0


def get_log_entries(log_path: Path, last_n: int = 10) -> list[str]:
    """Read last N log entries."""
    if not log_path.exists():
        return []
    try:
        lines = log_path.read_text(encoding='utf-8', errors='replace').strip().split('\n')
        return lines[-last_n:]
    except Exception:
        return []


def get_files_in_workspace(agent_dir: Path) -> list[dict]:
    """List files Ralph has created/modified."""
    files = []
    for f in sorted(agent_dir.rglob('*')):
        if f.is_file() and not f.name.startswith('_ralph') and f.name != 'ralph.log':
            rel = f.relative_to(agent_dir)
            # Skip pycache
            if '__pycache__' in str(rel):
                continue
            try:
                size = f.stat().st_size
                mtime = datetime.fromtimestamp(f.stat().st_mtime).strftime('%H:%M:%S')
                files.append({
                    'path': str(rel),
                    'size': size,
                    'modified': mtime,
                })
            except Exception:
                pass
    return files


def show_status(agent_dir: Path):
    """Show current Ralph status."""
    state_path = agent_dir / 'STATE.md'
    log_path = agent_dir / 'ralph.log'
    guidance_path = agent_dir / 'GUIDANCE.md'

    current, total = get_iteration_from_state(state_path)

    print(f"{'=' * 60}")
    print(f"  RALPH MONITOR: {agent_dir.name}")
    print(f"{'=' * 60}")

    # Iteration progress
    if total > 0:
        pct = int(current / total * 100)
        bar = '#' * (pct // 5) + '-' * (20 - pct // 5)
        print(f"  Progress: [{bar}] {current}/{total} ({pct}%)")
    else:
        print("  Progress: Not started or no state")

    # Log entries
    entries = get_log_entries(log_path, 5)
    if entries:
        print(f"\n  Recent log:")
        for e in entries:
            print(f"    {e}")

    # Pending guidance
    if guidance_path.exists() and guidance_path.stat().st_size > 0:
        print(f"\n  PENDING GUIDANCE: {guidance_path.stat().st_size} bytes (will be read next iteration)")
    else:
        print(f"\n  Guidance: none pending")

    # Applied guidance
    applied = sorted(agent_dir.glob('_guidance_applied_iter*.md'))
    if applied:
        print(f"  Applied guidance: {len(applied)} iteration(s)")

    # Files in workspace
    files = get_files_in_workspace(agent_dir)
    if files:
        print(f"\n  Workspace files ({len(files)}):")
        for f in files:
            size_str = f"{f['size']:,}B" if f['size'] < 10000 else f"{f['size']/1024:.1f}KB"
            print(f"    {f['modified']}  {size_str:>8}  {f['path']}")

    # State preview
    if state_path.exists():
        text = state_path.read_text(encoding='utf-8', errors='replace')
        preview = text[:300].replace('\n', '\n    ')
        print(f"\n  State preview:")
        print(f"    {preview}")
        if len(text) > 300:
            print(f"    ... ({len(text)} total chars)")

    print(f"\n{'=' * 60}")


def watch_loop(agent_dir: Path, interval: int = 5):
    """Watch Ralph's progress in a loop."""
    print(f"Watching {agent_dir} (Ctrl+C to stop, interval={interval}s)")
    print(f"To send guidance: python ralph_monitor.py --guide {agent_dir} --message \"...\"")
    print()

    last_iteration = 0
    last_file_count = 0

    try:
        while True:
            current, total = get_iteration_from_state(agent_dir / 'STATE.md')
            files = get_files_in_workspace(agent_dir)

            # Only show full status on changes
            if current != last_iteration or len(files) != last_file_count:
                os.system('cls' if os.name == 'nt' else 'clear')
                show_status(agent_dir)
                last_iteration = current
                last_file_count = len(files)
            else:
                # Heartbeat
                ts = datetime.now().strftime('%H:%M:%S')
                print(f"\r  [{ts}] Waiting... (iter {current}/{total}, {len(files)} files)", end='', flush=True)

            # Check if Ralph finished (log contains DONE)
            log_path = agent_dir / 'ralph.log'
            if log_path.exists():
                log_text = log_path.read_text(encoding='utf-8', errors='replace')
                if 'RALPH DONE' in log_text:
                    print(f"\n\nRalph FINISHED!")
                    show_status(agent_dir)
                    break

            time.sleep(interval)
    except KeyboardInterrupt:
        print(f"\n\nStopped watching.")
        show_status(agent_dir)


def send_guidance(agent_dir: Path, message: str = None, file_path: str = None):
    """Write GUIDANCE.md for Ralph to read on next iteration."""
    guidance_path = agent_dir / 'GUIDANCE.md'

    if file_path:
        content = Path(file_path).read_text(encoding='utf-8')
    elif message:
        content = message
    else:
        print("ERROR: Provide --message or --file")
        sys.exit(1)

    # Write guidance
    guidance_path.write_text(content, encoding='utf-8')
    print(f"Guidance written to {guidance_path} ({len(content)} chars)")
    print(f"Ralph will read this at the START of his next iteration.")
    print(f"Content preview: {content[:200]}")


def main():
    parser = argparse.ArgumentParser(description="Ralph Monitor - Watch and guide Ralph")
    parser.add_argument('agent_dir', help="Agent/task directory to monitor")
    parser.add_argument('--watch', '-w', action='store_true', help="Watch progress in a loop")
    parser.add_argument('--status', '-s', action='store_true', help="Show current status")
    parser.add_argument('--guide', '-g', action='store_true', help="Send mid-loop guidance")
    parser.add_argument('--message', '-m', help="Guidance message text")
    parser.add_argument('--file', '-f', help="Guidance from file")
    parser.add_argument('--interval', '-i', type=int, default=5, help="Watch poll interval (default: 5s)")

    args = parser.parse_args()
    agent_dir = Path(args.agent_dir).resolve()

    if not agent_dir.exists():
        print(f"ERROR: Directory not found: {agent_dir}")
        sys.exit(1)

    if args.guide:
        send_guidance(agent_dir, args.message, args.file)
    elif args.watch:
        watch_loop(agent_dir, args.interval)
    else:
        # Default: show status
        show_status(agent_dir)


if __name__ == '__main__':
    main()
