---
paths:
  - "games/project-zomboid/localization/mods/alife/**"
  - "games/project-zomboid/mods/UA_Translation_ProjectALifeNPCs*/**"
  - "games/project-zomboid/mods/workshop/UA_Translation_ProjectALifeNPCs*/**"
---

# A-Life translation: safety and syntax (mandatory, every step)

Project `alife` (Project A-Life [ALIFE NPCS], Workshop 3803984183). State and what is next: `localization/mods/alife/ROADMAP.md`;
runbook: `PLAN.md`; journal of done work: `HISTORY.md` (search, never read whole); facts and decisions: `localization/mods/alife/CLAUDE.md`. Every script call takes `-Project alife`.

## Write boundaries
- Never write into: `vanilla/`, `reference-mods/` (only `pz_modsnap.ps1 -Action snapshot` adds a snapshot), `localization/b42-core/`,
  `mods/UA_Translation_B42*`, `localization/mods/lifestyle/`, the A-Life Workshop folders, anything outside the repo.
- `Promoted_UA`, `Promoted_EN`, `dist/`, `reports/context/`, `derived/` (`pz_modextract.ps1`: derived EN tables, the project's
  EN source) and `watch.json` (`pz_modwatch.ps1`) are written by the scripts only. A new derived source = a rule in `build_rules.json` `derive`, then
  `pz_modextract -Action plan` (check the sample) and `-Action build`. Deploy (`pz_deployer`) only our own
  mods and only when the user asked for it.

## Translation JSON (staging parts and everything the pipeline reads)
- UTF-8 WITHOUT BOM, CRLF, strict JSON: no comments, no trailing comma, no duplicate key; escape `\"` and `\\`.
- Keys byte-for-byte as in EN (case-sensitive); never a key the EN snapshot does not have; no empty values.
- Tokens byte-for-byte: `{name}` `{n}` `{reason}` ... (project tokens `\{[a-z]+\}`: never translate the word inside the braces),
  `%%`, `%1`, `%s`, `<RGB:...>`, `<LINE>`, `<SPACE>`, `<BR>`, `[img=...]`.
- Line breaks in the same form as EN (lint L8 = 0). A-Life 1.4.5 writes every Sandbox break as the JSON escape `\n` (a real
  newline, 376 strings; unlike the vanilla tooltips, no two-character `\\n`): write `\n` in the JSON exactly where EN has it.
- Leading/trailing spaces exactly as in EN; a whitespace-only EN value is not translated.

## Language
- No Russian letters (ы э ъ ё), no words mixing Cyrillic and Latin, no calques (лут, крафт, скіли, дамаг, хілка);
  style `.claude/rules/pz-ua-style.md`.
- Terms: task fields `glossary` (master + project layer; a master term always wins), `vanilla_terms` (how the Ukrainian game shows
  that name), `tm_ua` (same EN already translated in this mod). A different rendering of a master term = a dispute, never a local change.
- Decided style (disputes A-001..A-008, `alife/CLAUDE.md` "Рішення"): NPC titles "Ім'я - роль" (name transliterated, role
  translated, the hyphen with spaces kept); "A-Life" stays Latin, "A-Life Creator" = "Конструктор A-Life".
- NPC titles and faction names come from `dictionaries/` only: a task item with `fixed_ua` is written exactly as given, and
  `pz_alife_titles.ps1 -Action apply` runs on every IG_UI part before validation. A wrong title is fixed in the dictionary.
- Master glossary hits are by word, not meaning: a homonym (Button = кнопка, File = файл, Hide = сховати, Back = назад, distance
  Tiles = клітинки) is a different term, not a dispute. Game menus as the base localization names them (Options = Налаштування,
  Key Bindings = Керування, Sandbox Options = Налаштування пісочниці). Right-click menu: never "контекстне меню" (players do not
  understand it, user decision): "меню правої кнопки миші" in hints, "меню ПКМ" in short option names, the action "клацніть
  правою кнопкою миші ...".
- Who speaks decides ти/ви (as the base localization: IG_UI 121 "ви" vs 10 "ти"). Interface, hints, status, system and error
  messages, settings: "ви" ("Підійдіть ближче", "Вас не розчули", "Ви вже просили"). What one character says to another (NPC lines,
  the player's own questions and answers in the talk window): "ти".
- A character addressing the player: neutral wording where natural, otherwise one slash form per word, masculine + "/" +
  feminine ending, no spaces ("Ти готовий/а?", "Ти поїв/ла?"). Never for the speaker ("я пішов/ла"): the speaker's gender is the
  `_f` key variant.
- Lines the hook shows (stage B2 on: NPC replies, dialogue data), dispute A-009: the player's gender as `{g:male|female}`
  ("Ти {g:готовий|готова}?") and a speaker of either sex (`speaker` any) as `{s:male|female}` ("Я {s:втомився|втомилася}"):
  only the word that differs, exactly one `|`, no nesting; the hook picks the form. Never slash forms in these lines.
- An NPC referred to as "they": impersonal wording where easy ("Тобі не настільки довіряють"), otherwise plural "вони".
- A number the code fills before "tiles": "{n} кл." (no case agreement needed); a number written in the text: "шести клітинок".
- US units: a number written in the string -> metric. NPC speech: colloquial and rounded (a mile -> "з півтора кілометра", half a
  mile -> "метрів вісімсот", a few feet -> "кілька кроків"). Tooltips and settings: exact (1,6 км, 800 м). Also feet -> метри,
  pounds -> кг, °F -> °C, mph -> км/год, gallons -> л, inches -> см; 5 PM -> 17:00.
  A number the code fills (`{n} feet`, a sandbox value read in feet): keep the number, translate the unit literally, add the key to
  `lint_exceptions.json` `units` with a reason. Converted numbers: `numbers` list (L3d).

## Lua (companion mod `UA_Translation_ProjectALifeNPCs_Speech`, phase 2)
- Code: `mods/UA_Translation_ProjectALifeNPCs_Speech/42/media/lua/client/UA_ALifeSpeech/` (never a folder named `ProjectALife`:
  the hook recognises A-Life by that folder in closure paths). Tests: `localization/mods/alife/hook_tests/` (`lab_lua -Action run`),
  run them after every hook change. What the hook relies on in A-Life: `build_rules.json` `watch` (`pz_modwatch.ps1`); a new
  dependency gets a watch entry.
- UTF-8 without BOM, CRLF, Lua 5.1 / Kahlua: no `goto`, `//`, bit operators, `utf8.*`. Code is ASCII; Ukrainian text lives in JSON only.
- One global namespace table; every wrapper in `pcall`, falling back to the English text; keep and call the previous function.
- Translate in the player's own language on the client (dispute A-006: the mod must stay usable on international servers). A
  server-side channel (`shell:Say`, Knox County radio) is routed to the clients or left English; translating on the server for
  everybody is only an opt-in server option, off by default.
- Wrap only A-Life functions and handlers (`module == "ProjectALife"`); never replace vanilla UI primitives globally
  (`ISUIElement.drawText`, `ISLabel/ISButton:new`, `setTitle`, `addOption` ...): instance-level overrides on A-Life windows only.
- Unverified B42 API: comment `-- [B42_TODO: Verify API]`.
- Fonts without Cyrillic: the game has no Ukrainian font set, so Ukrainian uses `media/fonts/EN`, where Title, Dialogue,
  Massive, MainMenu1/2 and Cred1/2 have no Cyrillic glyphs ("????" on screen; checked in the .fnt files, 42.21). The hook
  never puts a translation into those fonts (`M.latinFontNames`). A key shown only through `player:Say`, `shell:Say` or
  `addLineChatElement` (UIFont.Dialogue) ships its EN text: `build_rules.json` `source_text` with the reason. NPC speech
  that goes through these calls (stage C) cannot be Ukrainian unless it is drawn by A-Life's own bubble layer.
- Syntax gate and tests: `_shared/scripts/lab_lua.ps1` (`check -AsciiOnly` on the companion mod; `run` for our own tests of
  the hook logic with stubbed PZ API). Rules: `.claude/rules/lua.md`, cheat sheet `_shared/tools/lua51/README.md`.

## Gates (never bypass)
| When | Gate |
|---|---|
| after every write to staging / Promoted_UA | hook `pz-validate.ps1` (validator `-Project alife`) |
| after every batch | `pz_validator` ends with `ВАЛІДАЦІЯ УСПІШНА`; `pz_glossary -Project alife -Action check`; QA |
| before a translation commit | `pz_lint -Project alife`: L1a = 0, L8 = 0 (L9 reviewed) |
| before a commit or deploy of our Lua | `lab_lua.ps1 -Action check -Path <companion mod> -AsciiOnly` -> `SYNTAX OK` |
| before a commit of `tools/`, `.claude/`, `.vscode/` | `pz_regress.ps1 -Action check`, `pz_selftest.ps1`, `_shared/scripts/lab_publish.ps1 -Action check` |
| end of a session | `lab_vanilla.ps1 -Action verify`; `git status` only in allowed paths |

On a failure: stop and report. Never "fix" by deleting keys or tokens, never re-take the `pz_regress` baseline to pass, never work
around the read-only hook.
