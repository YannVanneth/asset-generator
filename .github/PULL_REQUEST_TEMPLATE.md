## Summary

<!-- Describe what this PR changes and why. -->

Closes #

## Type of Change

- [ ] Bug fix (non-breaking change that fixes an issue)
- [ ] New feature (non-breaking change that adds functionality)
- [ ] Breaking change (fix or feature that alters existing behavior)
- [ ] Documentation or example update
- [ ] Refactor / chore / CI

## Changes Made

- 

## Verification Checklist

- [ ] `dart format --output=none --set-exit-if-changed .` passes
- [ ] `dart analyze` passes with zero issues
- [ ] `dart test` passes (including tests for new behavior & error paths)
- [ ] `dart pub publish --dry-run` passes
- [ ] Rust checks pass (`cd native && cargo fmt --check && cargo clippy --locked --all-targets -- -D warnings && cargo test --locked`) *(if `native/` changed)*
- [ ] Flutter consumer tests pass (`bash tool/verify_flutter.sh`) *(if standalone templates/helpers changed)*
- [ ] Example builds and runs (`cd example && dart run build_runner build && dart analyze && dart run lib/main.dart`)
- [ ] Updated `README.md` and `CHANGELOG.md` *(if public behavior or configuration changed)*
