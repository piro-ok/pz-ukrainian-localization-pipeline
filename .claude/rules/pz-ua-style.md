---
paths:
  - "games/project-zomboid/localization/**/workspace/**/*.json"
  - "games/project-zomboid/localization/**/workspace/Promoted_UA/*.json"
---

# UA translation checklist

- Natural Ukrainian gamer language; NO Russian calques (лут, крафт, скіли, дамаг, хілка...). Check the master glossary first
  (`pz_glossary.ps1 -Action subset`, never load `glossary.json` whole).
- Keys identical to EN; no new/removed/renamed/duplicated keys; no empty values.
- Keep `%1 %2 %s %d %%`, `\n`, `<br>`, `<LINE>`, `<RGB:r,g,b>`, `<SIZE:...>`, `<CENTRE>`, `[img=music]`,
  `<type:parent, ...>` exactly as in EN. `[image]` in the press is plain text (photo placeholder): translate it as `[зображення]`.
- `<bzzt>`, `<fzzt>`, `<wzzt>`, `<szzt>` are the engine's static sounds (it compares whole radio lines with them and inserts them
  into weak signals): keep them in Latin, byte-for-byte. Other lowercase effects (`<sigh>`, `*static*`) are translatable text.
- Keep UI strings short (UA is ~1.2-1.5x longer than EN).
- Ukrainian apostrophe `'` or `ʼ`, quotes `«»` only if EN uses quotes; keep numbers/units as in EN.
- Valid JSON (escaped `\"` and `\\`), UTF-8 without BOM, CRLF.
- Disputed term? Use the glossary's recommended form and log it in `games/project-zomboid/localization/b42-core/workspace/reports/disputes.md`.
- Spelling / grammar aid (advisory): offline LanguageTool (uk) and Hunspell uk_UA outside the repo, run through
  `_shared/scripts/lab_spellcheck.ps1 -Path <part(s)> -Out <report.md>` (strips tokens and markup, expands `{g:}`/`{s:}`;
  details in `_shared/tools/pz_spellcheck_README.md`). Read each hit and decide by meaning: Hunspell does not know game words (античит, PvP, brands, names) and accepts some calques (крафт), so the
  glossary's forbidden list stays the gate; LanguageTool is good at calques and case agreement («завдає шкоди»). Never
  mass-replace by its suggestions, and a glossary term changes only through a dispute.

```json
{
    "Moodles_Hungry_lvl1": "Зголоднілість",
    "Moodles_thirst_lvl2": "Спрага"
}
```
