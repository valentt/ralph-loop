# SKILL: Code Review

RULE: Review your work before declaring it done.

## Self-Review Checklist

### Correctness
- [ ] Does the code do what was asked?
- [ ] Are edge cases handled?
- [ ] Are error conditions handled?
- [ ] Does it match the plan/spec?

### Quality
- [ ] No unnecessary complexity
- [ ] Clear variable/function names
- [ ] No duplicated logic
- [ ] Functions do one thing
- [ ] No hardcoded values that should be configurable

### Safety
- [ ] No command injection risks
- [ ] No path traversal vulnerabilities
- [ ] Input validated at boundaries
- [ ] Sensitive data not exposed

### Testing
- [ ] Tests cover the happy path
- [ ] Tests cover error cases
- [ ] Tests are readable and maintainable
- [ ] All tests pass

### Documentation
- [ ] Code is self-documenting where possible
- [ ] Complex logic has comments explaining WHY (not what)
- [ ] API/interface changes documented

## Review Process
1. Re-read the original requirements
2. Walk through the code change line by line
3. Check each item in the checklist
4. Fix issues found
5. Run verification (tests, build, lint)
6. THEN declare done

## Anti-patterns
- Skipping review because "it's simple"
- Ignoring issues found during review
- Reviewing while tired (take a break first)
- Reviewing only the happy path
