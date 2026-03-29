#!/usr/bin/env python
"""Ralph OpenRouter API caller - sends prompt to OpenRouter free models."""
import io
import json
import os
import sys
import urllib.request

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')
sys.stderr = io.TextIOWrapper(sys.stderr.buffer, encoding='utf-8', errors='replace')

def main():
    if len(sys.argv) < 4:
        print("Usage: ralph_openrouter_call.py <api_url> <model> <system_prompt_file> <user_prompt_file> [temperature]", file=sys.stderr)
        sys.exit(1)

    api_url = sys.argv[1]  # ignored, we use OpenRouter
    model = sys.argv[2]
    system_file = sys.argv[3]
    user_file = sys.argv[4]
    temperature = float(sys.argv[5]) if len(sys.argv) > 5 else 0.7

    # Load API key from environment or .env
    api_key = os.environ.get('OPENROUTER_API_KEY', '')
    if not api_key:
        tajne_paths = [
            os.path.join(os.path.dirname(__file__), '..', '..', '.env'),
            os.path.join(os.path.dirname(__file__), '.env'),
        ]
        for p in tajne_paths:
            try:
                with open(p, 'r') as f:
                    for line in f:
                        if line.startswith('OPENROUTER_API_KEY='):
                            api_key = line.strip().split('=', 1)[1]
                            break
            except FileNotFoundError:
                continue
            if api_key:
                break

    if not api_key:
        print("ERROR: No OPENROUTER_API_KEY found", file=sys.stderr)
        sys.exit(1)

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
        'temperature': temperature,
        'max_tokens': 4096,
    }).encode()

    req = urllib.request.Request(
        'https://openrouter.ai/api/v1/chat/completions',
        data=payload,
        headers={
            'Content-Type': 'application/json',
            'Authorization': f'Bearer {api_key}',
            'HTTP-Referer': 'https://github.com/valentt/ralph-loop',
        }
    )
    try:
        resp = urllib.request.urlopen(req, timeout=300)
        data = json.loads(resp.read())
        content = data.get('choices', [{}])[0].get('message', {}).get('content', '')
        print(content)
    except Exception as e:
        print(f'ERROR: {e}', file=sys.stderr)
        sys.exit(1)

if __name__ == '__main__':
    main()
