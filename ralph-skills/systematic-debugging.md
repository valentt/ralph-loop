# SKILL: Systematic Debugging

RULE: Find root cause BEFORE attempting fixes. No guessing.

## Process (follow in order)

### Phase 1: Investigate
1. Read error messages carefully (stack trace, line numbers, error codes)
2. Reproduce the issue consistently
3. Check what changed recently (git diff, config changes)
4. Trace the data flow: where does the bad value come from?

### Phase 2: Analyze
1. Find working examples of similar code
2. Compare working vs broken: list every difference
3. Understand dependencies and assumptions

### Phase 3: Hypothesis
1. State clearly: "I think X causes this because Y"
2. Make the SMALLEST change to test your hypothesis
3. One variable at a time. Did it work? If not, new hypothesis.
4. If 3+ fixes failed: the architecture is wrong. Stop fixing symptoms.

### Phase 4: Fix
1. Create a test that reproduces the bug
2. Implement ONE fix for the root cause
3. Verify the fix works
4. Verify nothing else broke

## Red Flags (STOP, return to Phase 1)
- "Quick fix, investigate later"
- "Just try changing X"
- "I don't understand but this might work"
- Proposing solutions before investigating
- Each fix reveals new problems in different places

## Anti-patterns
- Guessing without evidence = wasted time
- Fixing symptoms instead of root cause = recurring bugs
- Multiple changes at once = can't isolate what worked
