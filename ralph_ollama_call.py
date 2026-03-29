#!/usr/bin/env python
"""Ralph Ollama API caller - sends prompt to Ollama and returns response."""
import io
import json
import sys
import urllib.request

# Force UTF-8 stdout on Windows (prevents charmap codec errors with Unicode chars)
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')
sys.stderr = io.TextIOWrapper(sys.stderr.buffer, encoding='utf-8', errors='replace')

def main():
    if len(sys.argv) < 4:
        print("Usage: ralph_ollama_call.py <ollama_url> <model> <system_prompt_file> <user_prompt_file> [temperature]", file=sys.stderr)
        sys.exit(1)

    ollama_url = sys.argv[1]
    model = sys.argv[2]
    system_file = sys.argv[3]
    user_file = sys.argv[4]
    temperature = float(sys.argv[5]) if len(sys.argv) > 5 else 0.7

    with open(system_file, 'r', encoding='utf-8', errors='replace') as f:
        system_prompt = f.read()
    with open(user_file, 'r', encoding='utf-8', errors='replace') as f:
        user_prompt = f.read()

    payload = json.dumps({
        'model': model,
        'messages': [
            {'role': 'system', 'content': system_prompt},
            {'role': 'user', 'content': user_prompt},
        ],
        'stream': False,
        'options': {'temperature': temperature}
    }).encode()

    req = urllib.request.Request(
        f'{ollama_url}/api/chat',
        data=payload,
        headers={'Content-Type': 'application/json'}
    )
    try:
        resp = urllib.request.urlopen(req, timeout=300)
        data = json.loads(resp.read())
        content = data.get('message', {}).get('content', '')
        print(content)
    except Exception as e:
        print(f'ERROR: {e}', file=sys.stderr)
        sys.exit(1)

if __name__ == '__main__':
    main()
