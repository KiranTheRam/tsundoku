#!/bin/bash
# Keeps xcodebuild output readable in CI logs: compiler errors, failing
# tests, the test summary and the final result. The full log is kept
# separately (see the workflows' tee) and uploaded when a run fails.
grep -E --line-buffered '(: error: |: fatal error: |error: |Test Case .* failed|Failing tests:|Executed [0-9]+ tests|\*\* [A-Z ]+ (SUCCEEDED|FAILED) \*\*|The following build commands failed|^\s+[A-Za-z]+Compile )' || true
