# Branches and releases

- **main** holds shipped releases; stable versions are tagged on this branch.
- **develop** collects changes for the next release.
- Start a **feature/** branch from \`develop\`; merge it back after review.
- Cut **release/<version>** from \`develop\`, verify the ZIP and bundled CLI, then merge into \`main\`, tag and publish. Merge any release fixes back into \`develop\`.
- Start a **hotfix/** branch from \`main\` for urgent release fixes; merge it into both long-lived branches.

Do not commit voice references, scripts with private information, model weights, or local build output. See [AGENTS.md](AGENTS.md) for the public automation interface.
