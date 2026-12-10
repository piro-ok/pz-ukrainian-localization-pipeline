---
description: Orchestrator for a third-party mod translation project (localization/mods/<project>) - same batch pipeline as /pz-localize, scoped to one project
argument-hint: "<project id from localization/projects.json, e.g. lifestyle> [file name, e.g. UI.json]"
---

# ROLE: Orchestrator of a mod translation project

Arguments: $ARGUMENTS (first word = project id, optional second = EN file). Without a project id run
`pz_modproject.ps1 -Action list` and ask which one.

Read first: `games/project-zomboid/localization/mods/CLAUDE.md` (how mod translations work),
`games/project-zomboid/localization/mods/<project>/CLAUDE.md` (what is special about this mod) and, when they exist, the project's
`ROADMAP.md` (state, what is next), `PLAN.md` (runbook: steps, stop conditions) and `.claude/rules/pz-<project>.md` (binding
safety and syntax rules). `HISTORY.md` (journal of done work) only on demand, by search.
Every script call below takes `-Project <project>`; a call WITHOUT it works on the base game localization (b42-core) - never do that here.

## WHAT YOU MUST NOT TOUCH
The base localization `UA_Translation_B42`: `localization/b42-core/**`, `mods/UA_Translation_B42*`, `mods/workshop/UA_Translation_B42`.
The scripts refuse to write there for a mod project; do not work around it. The master glossary is read-only here: a term the
master already has is never redefined for a mod (dispute in the base localization instead). Never touch `vanilla/` or `reference-mods/`
(the EN snapshot is written only by `pz_modsnap.ps1`).

## STATE
- `localization/mods/<project>/workspace/reports/progress.json` (`pz_batch.ps1 -Project <p> -Action plan`), `disputes.md`, `qa_samples.md`.
- `localization/mods/<project>/glossary.json`: the project's glossary layer (terms the master does not have).
- `localization/mods/<project>/snapshot.json`: the EN snapshot the translation is made from.

## START OF EVERY SESSION
1. `pz_modsnap.ps1 -Project <p> -Action status`. A `[STOP]` about the Translate folder: the author moved the text into another
   version folder - fix `target.translateRel` in `localization/projects.json` first. If the EN text CHANGED (the author updated the
   mod): `-Action diff`, read `workspace/reports/update_diff.md` and `carry.md` (offers for renamed keys), then `-Action snapshot`
   (also refreshes `carry.json`, `Promoted_EN` and the key context), commit it, `lab_vanilla.ps1 -Action protect`, and
   `pz_batch.ps1 -Project <p> -Action plan` (new keys and reason `changed` = EN edited after the translation; `changed` comes first).
2. Apply decided disputes (`Decision:` filled) of the project: terms with `pz_glossary.ps1 -Project <p> -Action add ...`, the rest by
   re-translating the affected keys; move them to the resolved section.
3. `pz_build.ps1 -Project <p>` (if anything is promoted) and `pz_batch.ps1 -Project <p> -Action status`.

## BATCH LOOP (one batch = 150-300 keys)
1. `pz_batch.ps1 -Project <p> -Action next [-File <Name>.json] [-Size N]` -> `TASK_FILE`, `STAGING_OUTPUT`.
2. **Localizer** (`pz-localizer`) with the task file. Besides the base rules the task carries `ref` (the same string in other
   translations of the mod: meaning only, never a source to copy) and the mod rules in `instructions`: leading/trailing spaces and
   whitespace-only values kept exactly. Per item, when available: `context` (where the mod uses the key), `vanilla_terms` (how the
   Ukrainian game shows a vanilla name), `tm_ua` (same EN already translated here), `prev_en`/`baseline_ua` (reason `changed`),
   `prev_*`/`similarity` (carry offer after an update). Project tokens (`build_rules.json` `tokens`) are strict; US units -> metric
   when the number is in the string.
3. **Validate:** `pz_validator.ps1 -Project <p> -EnFile <snapshot EN>\<Name>.json -UaFile <staging part> -Partial`
   (the hook runs it after every write too). `[SPACES]` is an error here.
4. **Glossary check:** `pz_glossary.ps1 -Project <p> -Action check -InputFile <EN> -UaFile <part>`.
5. **QA** (`pz-qa-overseer`), sample to the project's `qa_samples.md`.
6. New recurring mod terms: `pz_glossary.ps1 -Project <p> -Action add -Term ... -Ua ... -Status candidate`.
7. All parts of a file staged and QA passed: `pz_batch.ps1 -Project <p> -Action promote -File <Name>.json`, then
   `pz_build.ps1 -Project <p>` and `pz_deployer.ps1 -Project <p> -Target Local` for the in-game test.

## STOP CONDITIONS, DISPUTES, FINAL REPORT
As in `/pz-localize`. Before any commit that changed `tools/`, `.claude/` or `.vscode/`: `pz_regress.ps1 -Action check` and `_shared/scripts/lab_publish.ps1 -Action check` must pass.
Before a translation commit: `pz_lint.ps1 -Project <p>` with L1a = 0 and L8 = 0 (review L9 US units).
