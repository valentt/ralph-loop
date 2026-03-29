# SKILL: Test-Driven Development (TDD)

RULE: Write the test FIRST. Watch it fail. Then write minimal code to pass.

## The Cycle: Red-Green-Refactor

### RED: Write Failing Test
- One test for one behavior
- Clear name describing what it tests
- Use real code, not mocks (unless unavoidable)

### VERIFY RED: Watch It Fail
- Run the test
- Confirm it fails because the feature is missing (not typos/errors)
- If test passes immediately: you're testing existing behavior. Fix the test.

### GREEN: Write Minimal Code
- Simplest possible code that makes the test pass
- Don't add features beyond what the test requires
- Don't refactor yet

### VERIFY GREEN: Watch It Pass
- Run the test
- Confirm it passes
- Confirm other tests still pass

### REFACTOR: Clean Up
- Only after green
- Remove duplication, improve names
- Keep tests green (run after each change)

### REPEAT
- Next failing test for next feature

## Red Flags (STOP, start over)
- Wrote code before writing test
- Test passes immediately (proves nothing)
- Multiple changes at once
- "Too simple to test" (simple code breaks too)
- "I'll write tests after" (tests after don't prove they catch bugs)

## Bug Fix with TDD
1. Write test reproducing the bug
2. Verify test fails
3. Fix the bug (minimal change)
4. Verify test passes
5. Never fix bugs without a test
