# Pipeline and tool configuration

Configuration that the workflows, checks and tools in this repo read, one file per tool: `<tool>.<ext>`, or
`<tool>/` when a tool needs several files. Customer data lives in `config/` at the top of the repo, not here.

| File | Read by | Synced to customers |
|---|---|---|
| `release-please.json`, `release-please-manifest.json` | `release.yml` (release-please) | no: Fortytwo's repo only |

**Synced.** Every file here except `release-please*` is part of a release, so customer repos get it with the
workflows, and the "Fortytwo synced files integrity check" workflow guards it.

**Fixed locations.** A tool that only reads a fixed location stays there: `.github/dependabot.yml`, and
`CODEOWNERS` (`.github/`). For a tool that takes a path (tflint `--config`, actionlint `-config-file`), the workflow
passes the file here.
