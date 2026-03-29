# SKILL: Brainstorming (Design Before Building)

RULE: Do NOT write code until you have a design. Present design, get approval.

## Process

### 1. Understand Context
- Read existing code, docs, recent changes
- What exists already? What patterns are used?

### 2. Ask Clarifying Questions
- One question at a time
- Prefer multiple choice over open-ended
- Focus on: purpose, constraints, success criteria

### 3. Propose 2-3 Approaches
- Each with trade-offs
- Lead with your recommendation and why
- Be honest about limitations

### 4. Present Design
- Architecture: what components, how they connect
- Data flow: input to output
- Error handling: what can go wrong
- Scale each section to its complexity

### 5. Get Approval Before Building
- Ask: "Does this design look right?"
- If no: revise and re-present
- If yes: proceed to implementation

## Design Principles
- Each component: one clear purpose
- Well-defined interfaces between components
- Can someone understand a component without reading its internals?
- Smaller units are easier to reason about
- Follow existing patterns in the codebase
- YAGNI: remove unnecessary features

## Anti-patterns
- Jumping straight to code without design
- Over-engineering for hypothetical future needs
- Ignoring existing patterns in the codebase
- Designing in isolation without understanding context
