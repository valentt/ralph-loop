# Ralph Skills (Superpowers for Ollama)

Adapted from Anthropic's Superpowers plugin for use with local LLMs via Ollama.
Compressed for small models (3-8B params). Each skill < 500 words.

## Usage

```bash
# Single skill
./ralph.sh --agent ./my-task --skills debugging --iterations 5

# Multiple skills
./ralph.sh --agent ./my-task --skills debugging,verification,tdd --iterations 10

# All skills
./ralph.sh --agent ./my-task --skills all --iterations 10
```

## Available Skills

| Skill | File | When to use |
|-------|------|-------------|
| debugging | systematic-debugging.md | Bug, test failure, unexpected behavior |
| verification | verification.md | Before claiming work is done |
| brainstorming | brainstorming.md | New feature, creative design work |
| planning | planning.md | Multi-step task, before coding |
| tdd | tdd.md | Any feature or bugfix |
| code-review | code-review.md | Before finishing, quality check |

## How it works

Skills get prepended to the system prompt. The LLM receives skill instructions
alongside the task PROMPT.md. Skills are short and directive to work well with
small models.

## Source

Based on: https://github.com/anthropics/claude-code (Superpowers plugin v5.0.0)
Adapted: 2026-03-13
