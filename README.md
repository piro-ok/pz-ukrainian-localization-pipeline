# Project Zomboid Ukrainian localization: how the work is done

A showcase of the workbench behind the Ukrainian localization of Project Zomboid (Build 42) and of large Workshop mods.
It shows how the work is organised and checked. The full pipeline and the translation data stay in the author's private
repository; access can be given on request.

## Results (measured 2026-12-03)

| Project | Scope |
|---|---|
| Project Zomboid, base game (Workshop 3819618748) | 47 149 keys in the build (99.7 % of the English text); ~22 700 keys, ~162 000 words translated or rewritten from scratch; the game's built-in Ukrainian checked and cleaned; radio and TV broadcasts, tapes, newspapers, songs; a glossary of 10 901 terms; 5 releases across game versions 42.21 to 42.23 |
| Lifestyle: Hobbies (Workshop 3821096885) | 4 746 keys, ~24 500 words, 100 % of the mod's text, from scratch |
| Project A-Life (Workshop 3824196283) | 94 336 keys, ~778 000 Ukrainian words; ~87 300 keys extracted from the mod's Lua code and data, because the mod ships only a small part of its text in translation files; gendered forms for speaker and listener; a companion Lua hook ([pz-alife-translation-hook](https://github.com/piro-ok/pz-alife-translation-hook), MIT) |

These are fan translations, not affiliated with or endorsed by the game's or the mods' authors.

## How the work is organised

- **Batches with fixed gates.** Text is split into parts of a few hundred lines. Every part goes through translation,
  automatic validation (keys, placeholders, tags, line breaks, JSON, encoding), a glossary check and an independent QA
  review before it is promoted into the build; a part that fails is not promoted. The build then gets a lint report
  (terms, wording, numbers, line breaks, fonts), and some of its checks must be clean before a commit.
- **AI agents with narrow roles** (Claude Code, `.claude/agents`): a data miner (finds missing keys and term candidates,
  never translates), a localizer (translates one part with the glossary subset and the project rules), a QA overseer
  (adversarial review, never trusts the localizer's report) and a tech integrator. Path-scoped rules (`.claude/rules`) load
  only where they apply; hooks validate every write and block any edit to reference data.
- **The translator decides.** Term disputes go to a log and are decided by the author; locked glossary terms change only
  through such a decision. Releases are tested in the game before upload.
- **Engine knowledge as data.** What the engine really does (fonts without Cyrillic, how line breaks are stored, how mods
  override each other) is verified in the game or in its code and recorded (`games/project-zomboid/docs/engine_facts.md`).
- **Respect for others' work.** Game and mod text is never embedded in the tools; this repository itself was built by
  `_shared/scripts/lab_publish.ps1`, which refuses to publish any file that contains text from the game or the mods.

## What is in this repository

| Path | What it shows |
|---|---|
| `games/project-zomboid/tools/CLAUDE.md` | the full list of pipeline scripts and what each does |
| `games/project-zomboid/tools/pz_validator.ps1`, `pz_lint.ps1` | the validation gate and the quality report |
| `.claude/` | agents, rules, slash commands, hooks |
| `_shared/scripts/lab_spellcheck.ps1` | advisory Ukrainian spelling and grammar report (offline LanguageTool + Hunspell) |
| `_shared/scripts/lab_publish.ps1` | the export that keeps third-party text and personal data out of public repositories |
| `docs/architecture.md`, `games/project-zomboid/docs/` | layout and decisions; verified engine facts; reading the game log |

The scripts here are excerpts: they depend on the rest of the private pipeline and on data that is not published, so they
are meant to be read, not run.

## License

Copyright (c) 2026 Bohdan Plotnikov (plofis). All rights reserved: no license is granted. The code is published to be
read; copying, modifying or redistributing it needs the author's permission.
