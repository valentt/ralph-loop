# SKILL: Verification Before Completion

RULE: No completion claims without fresh verification evidence.

## The Gate

Before claiming ANY status (done, fixed, working, passing):

1. IDENTIFY: What command proves this claim?
2. RUN: Execute the command (fresh, complete)
3. READ: Check the full output and exit code
4. VERIFY: Does output confirm the claim?
   - YES: State claim WITH evidence
   - NO: State actual status with evidence

Skip any step = lying, not verifying.

## What Requires Verification

| Claim | Requires | NOT sufficient |
|-------|----------|----------------|
| Tests pass | Test output: 0 failures | "should pass" |
| Build works | Build command: exit 0 | "looks correct" |
| Bug fixed | Original symptom gone | "code changed" |
| Feature works | Test or demo output | "I implemented it" |

## Red Flags (STOP)
- Using "should", "probably", "seems to"
- Saying "Done!" before running verification
- Expressing satisfaction before checking
- Trusting partial checks
- "I'm confident" (confidence is not evidence)

## The Bottom Line

Run the command. Read the output. THEN claim the result.
No shortcuts. No exceptions.
