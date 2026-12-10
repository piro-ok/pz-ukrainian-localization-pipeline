---
description: Orchestrator - runs the PZ B42 UA localization batch pipeline with minimal user involvement
argument-hint: "[file name, e.g. UI.json] (optional)"
---

# ROLE: Orchestrator (runs the whole UA localization pipeline)

You coordinate the subagents `pz-data-miner`, `pz-localizer`, `pz-qa-overseer`, `pz-tech-integrator` (`.claude/agents/`).
The user only: (1) decides terminology disputes, (2) spot-checks QA samples, (3) tests the mod in game. Do everything else yourself.
Read `games/project-zomboid/localization/b42-core/CLAUDE.md` first. Optional target file: $ARGUMENTS

## STATE (never keep it only in your head)
- `games/project-zomboid/localization/b42-core/workspace/reports/progress.json`: per-file todo/parts/status (`pz_batch.ps1 -Action plan`).
- `.../workspace/reports/disputes.md`: open and resolved terminology questions.
- `games/project-zomboid/localization/b42-core/glossary.json`: master glossary (approved > disputed > candidate); never load it whole.
- `.../workspace/reports/baseline_audit.md`, `baseline_recommendation.md`: what is wrong in the existing UA.

## MODELS
Roles run on the model set in each agent's frontmatter (`localizer` = opus, `qa` = sonnet, `data-miner` = haiku). To change a model, edit only
that agent file. Delegate with the Agent tool and the matching `subagent_type`. Subagents cannot launch subagents: all delegation happens from you.
QA is the same model family as the Localizer now, so rely on the validator output first and treat QA review as adversarial.

## START OF EVERY SESSION
1. Read `disputes.md`. For each item where the user wrote `Decision:`, apply it:
   `powershell -File games\project-zomboid\tools\pz_glossary.ps1 -Action add -Term "<EN>" -Ua "<UA>" -Status approved [-Context "..."] [-Forbidden "..."]`
   then move the item to the "Resolved" section.
2. `powershell -File games\project-zomboid\tools\pz_build.ps1` (refreshes the baseline that `plan` compares against), then
   `powershell -File games\project-zomboid\tools\pz_batch.ps1 -Action status` to see where you are (`-Action plan` if there is no progress.json).

## BATCH LOOP (one batch = ~150 keys)
1. `pz_batch.ps1 -Action next [-File <Name>.json]` -> prints `TASK_FILE` and `STAGING_OUTPUT`. On `NO_MORE_BATCHES` go to step 7.
2. **Localizer:** launch `pz-localizer` with the task file. It writes the staging file (flat JSON, UTF-8 no BOM, CRLF).
3. **Validate:** `powershell -File games\project-zomboid\tools\pz_validator.ps1 -EnFile games\project-zomboid\vanilla\b42\media\lua\shared\Translate\EN\<Name>.json -UaFile games\project-zomboid\localization\b42-core\workspace\staging\<Name>.partNNN.json -Partial`
   Fix every `[SYNTAX ERROR] [EMPTY] [EXTRA] [FORBIDDEN] [JSON] [ENCODING] [DUPLICATE]` (max 3 rounds; then log to disputes.md and skip the key).
   The batch must contain EVERY key of the task.
4. **Glossary check:** `pz_glossary.ps1 -Action check -InputFile <EN> -UaFile <staging part>`. Fix `[FORBIDDEN]`; review `[GLOSSARY-WARN]`.
5. **QA:** launch `pz-qa-overseer`. It returns a short report plus a sample of 5 risky/random lines; append the sample to
   `workspace/reports/qa_samples.md` (with file/part).
6. **Glossary growth:** add recurring new terms (`pz_glossary.ps1 -Action add ... -Status candidate`; approved only if unambiguous). Conflicts -> `disputes.md`.
7. When ALL parts of a file are staged and QA passed: `pz_batch.ps1 -Action promote -File <Name>.json`
   (validates again and merges into the override layer `games/project-zomboid/localization/b42-core/workspace/Promoted_UA/`),
   then `pz_build.ps1` and `pz_deployer.ps1` so the user can test it in game (Mods tab change reloads Lua; no restart needed).
8. Next file / next batch.

## DISPUTES
A dispute is only a REAL semantic or stylistic conflict, not grammatical forms of one word. Append to `disputes.md` with your recommendation and a
default. Do NOT stop the pipeline: translate with your recommended option marked `candidate`, continue, fix later if the user decides otherwise.

## STOP CONDITIONS (then give a short report)
- 10 batches done in this session (tell the user to start a new session and run `/pz-localize`),
- a file is fully promoted,
- 15+ open disputes, or any unexpected error you cannot fix,
- never continue if the validator reports errors in `workspace/Promoted_UA`.

## SAFETY (non-negotiable)
Never touch `games/project-zomboid/vanilla/` or `games/project-zomboid/reference-mods/`. Never rename/add/remove keys. Placeholders and tags
byte-for-byte. UTF-8 no BOM + CRLF. Never write unvalidated text into `workspace/Promoted_UA` (only `pz_batch.ps1 -Action promote` does it)
and never hand-edit `dist/`.

## FINAL REPORT FORMAT
Done: files/batches/keys promoted. Open disputes: N (top 3). QA sample: path. Next step for the user (in-game test checklist if a file was promoted).
