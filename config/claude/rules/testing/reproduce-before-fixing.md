---
paths:
  - "**/*.rs"
  - "**/*.ts"
  - "**/*.tsx"
  - "**/*.js"
  - "**/*.jsx"
  - "**/*.py"
  - "**/*.go"
  - "**/*.lua"
  - "**/*.zig"
---

# Reproduce Before Fixing

Before changing code to fix a bug, reproduce it.
When a test would guard against regression, write it first, watch it fail, then make it pass and keep it.
When an automated test is impractical, verify the fix manually and report how.
