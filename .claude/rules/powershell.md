---
paths:
  - "**/*.ps1"
---

# PowerShell conventions

- Target runtime: Windows PowerShell 5.1. No `&&`/`||`, no ternary, no `??`/`?.`, no `ConvertFrom-Json -AsHashtable`.
- Run: `powershell -NoProfile -ExecutionPolicy Bypass -File <script>`.
- Encoding: `.ps1` containing non-ASCII -> UTF-8 WITH BOM + CRLF; ASCII-only hooks in `.claude/hooks/` stay BOM-less. Never change a file's BOM/EOL
  as a side effect of an edit (check `git diff --stat` for whole-file diffs). Normalize with `_shared/scripts/lab_normalize.ps1` (`-Bom` for `.ps1`).
- No hardcoded repo paths: resolve them from the game's layout module (PZ: `games/project-zomboid/tools/pz_paths.ps1`).
- Scripts must refuse to write into `vanilla/` and `reference-mods/`.
- PZ specifics: `games/project-zomboid/tools/CLAUDE.md`.
