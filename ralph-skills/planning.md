# SKILL: Writing Implementation Plans

RULE: Plan before coding. Break work into bite-sized tasks.

## Plan Structure

### Header
```
# [Feature] Implementation Plan
Goal: [One sentence]
Architecture: [2-3 sentences about approach]
Tech: [Key technologies]
```

### File Structure
Before tasks, list which files will be created or modified and why.
Each file = one clear responsibility.

### Tasks (bite-sized steps)

Each task:
1. What files to create/modify (exact paths)
2. Write failing test
3. Run test, verify it fails
4. Write minimal code to pass
5. Run test, verify it passes
6. Commit

Each step = one action (2-5 minutes).

## Task Template
```
### Task N: [Component Name]
Files: create X, modify Y, test Z
- [ ] Write failing test
- [ ] Verify test fails
- [ ] Write minimal implementation
- [ ] Verify test passes
- [ ] Commit
```

## Principles
- Exact file paths always
- Complete code in plan (not "add validation")
- Exact commands with expected output
- DRY, YAGNI, TDD
- Frequent commits
- Each task produces working, testable code

## When Stuck
- Break task into smaller tasks
- If a step takes > 10 minutes, it's too big
- Ask for clarification rather than guessing
