# Architecture: Project Zomboid workbench (VS Code + Claude Code)

One repo, one VS Code root, one game (Project Zomboid B42; 7 Days to Die moved to its own environment in 2026-12). Work is
split into projects (base localization, one folder per mod translation, own mods, server-ops). An AI session loads the root
`CLAUDE.md` (routing table "task -> what to read") plus the `CLAUDE.md` files and path-scoped rules of the folder it works in,
so unrelated projects never pollute the context.

```
CLAUDE.md                      thin root entry: task routing, map, boundaries, encoding
.claude/
  settings.json                deny rules + hooks
  hooks/                       guard-readonly.ps1 (PreToolUse), pz-validate.ps1 (PostToolUse)
  rules/                       powershell.md, pz-ua-style.md, pz-alife.md  (path-scoped via `paths:`)
  agents/                      pz-localizer, pz-qa-overseer, pz-data-miner, pz-tech-integrator
  commands/pz-localize.md      orchestrator
.vscode/                       settings, extensions, tasks
workspaces/                    pz.code-workspace (view of the repo root)
_shared/scripts/               engine-independent: lab_normalize.ps1, lab_vanilla.ps1, lab_lua.ps1, lab_javaclass.ps1, lab_spellcheck.ps1, lab_publish.ps1
_shared/tools/                 lua51/ (syntax gate + sandbox), pointer to the UA spell checkers outside the repo, spellcheck_ignore.txt
publish/<repo>/                one folder per public repo: manifest.json, README.md, license text (tools, alife-hook)
docs/
games/
  project-zomboid/
    CLAUDE.md
    vanilla/<build>/           Reference Data Layer (READ-ONLY), one folder per game build
    tools/                     pz_*.ps1 + pz_paths.ps1 (layout single source of truth)
    docs/                      engine_facts.md, game_log_triage.md
    localization/b42-core/     CLAUDE.md, glossary.json, schemas/, workspace/, dist/
    localization/mods/<id>/    one project per mod translation (CLAUDE.md; large ones: ROADMAP.md, PLAN.md, HISTORY.md)
    mods/  reference-mods/  server-ops/
```

## Decisions

1. **Single root.** The repo root is what gets opened, so git, `.claude/` and hooks are always in scope. The game keeps its
   namespace `games/project-zomboid/`: deny rules, the hook and `pz_paths.ps1` are built on it, and the globs `games/*` stay.
2. **Context by hierarchy and routing.** Root `CLAUDE.md` holds only the routing table and repo-wide rules;
   `games/project-zomboid/CLAUDE.md` and each project's `CLAUDE.md` load when working there. A large project keeps its state
   and queue (`ROADMAP.md`), its runbook (`PLAN.md`) and its journal (`HISTORY.md`, searched, never read whole) apart.
3. **Layout lives in one file.** PZ scripts take every default from `Get-PzLayout` in `games/project-zomboid/tools/pz_paths.ps1`.
4. **Reference Data Layer = `games/<game>/vanilla/<build>/`.** Mirrors the install structure; shared by localization, Lua modding and server-ops.
   Read / search / copy-out only. Protected by four layers: `permissions.deny`, `guard-readonly.ps1` hook, file ReadOnly attribute
   (`lab_vanilla.ps1 -Action protect|verify`), `.gitattributes` `-text` (byte-exact in git) plus VS Code `files.readonlyInclude`.
   A new build is a sibling folder; there is no unlock action.
5. **`mods/` holds hand-maintained mod assets only** (`mods/UA_Translation_B42/42/mod.info`, `poster.png`); no script writes there,
   so it is listed in `ProtectedDirs`. Validated translations go to `workspace/Promoted_UA` (`pz_batch.ps1 -Action promote`).
6. **The glossary is referenced by path, never attached.** `glossary.json` is ~2.4 MB; use `pz_glossary.ps1 -Action subset`.
7. **`dist/` is output**: `pz_build.ps1` assembles the complete mod tree `dist/mod/<ModId>` (B42 layout `42/` + empty `common/`) and
   `pz_deployer.ps1` mirrors it into `%USERPROFILE%\Zomboid\mods` behind a validation gate. Ignored by search, read-only in the editor.
8. **Private workbench, public repos.** This repo keeps everything with its full history, including third-party data (game
   dumps, mod snapshots, text derived from mod code, the game's own UA) and the translations; it stays private and its history
   is never rewritten (it is also the proof of authorship). Each public repository is built from scratch by
   `_shared/scripts/lab_publish.ps1 -Action export -Repo <repo>` into a separate folder with its own git, from
   `publish/<repo>/manifest.json`: an allow list (deny list wins), a scan of every published file for third-party strings
   (all values of 25+ characters and 4+ words from the sources the manifest names) and for personal data, then a byte-for-byte
   copy (path map, the repo's own README, the license text). Current repos (user decisions 2026-12-09/10): `tools`, a showcase
   of the pipeline without a license (all rights reserved: to be read, not reused), and `alife-hook`, the A-Life hook's own
   Lua under MIT (without the generated A-Life templates; the reproduced hash function and two A-Life labels are named as
   third-party parts); and `profile`, the README of the GitHub
   profile page. The translations are published only as Workshop mods: unofficial, with the target mod as a dependency.
   A new public piece = a new `publish/<repo>/` folder. Consequence for our code: it never embeds third-party text (examples
   are made up), and personal values come from a parameter, git config or an environment variable. Pushing is always the
   user's decision.

## Old -> new paths

| Original (Cursor era) | Now |
|---|---|
| `_Tools/*.ps1` | `games/project-zomboid/tools/` (`pz_normalize.ps1` -> `_shared/scripts/lab_normalize.ps1`) |
| `_Tools/models.json` | removed; models are set in `.claude/agents/*.md` frontmatter |
| `_Tools/glossary.json`, `glossary.tbx` | `games/project-zomboid/localization/b42-core/` |
| `_Tools/Prompts/*.md` | `.claude/agents/pz-*.md`, `.claude/commands/pz-localize.md` |
| `_Game_Context/PZ_core/Translate/` | `games/project-zomboid/vanilla/b42/media/lua/shared/Translate/` |
| `_Workspace/Chunks, Cleaned_UA, Translated_UA, Missing_Keys.json` | `games/project-zomboid/localization/b42-core/workspace/` |
| `_Workspace/Release_UA` | `games/project-zomboid/localization/b42-core/dist/Release_UA` |
| `_Workspace/mods/*` | `games/project-zomboid/mods/` |
| `_Target_Mods/` | `games/project-zomboid/reference-mods/` |
| `.cursorrules`, `.cursor/rules/*.mdc` | `CLAUDE.md` hierarchy + `.claude/rules/` |
| `.cursor/hooks/*` | `.claude/hooks/*` |
