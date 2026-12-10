# Як читати журнал гри після тесту

Журнал останнього запуску: `%USERPROFILE%\Zomboid\console.txt` (перезаписується при кожному запуску; версія гри —
`Zomboid\version.txt`). Журнал пропусків хука A-Life: на 42.22 — `Zomboid\Lua\UA_ALifeSpeech_misses.txt`, на 42.23 —
`Zomboid\mod_storage\ua_translation_projectalifenpcs_speech\UA_ALifeSpeech_misses.txt` (гра 42.23 перенаправляє файли
модів у `mod_storage`, див. `engine_facts.md`). Брати новіший із двох.

## Що шукати про наші моди

1. Чи завантажились: `grep -n "loading UA_Translation" console.txt`. Порядок важливий: основний мод має йти після модів,
   що везуть копії вбудованого UA (рядки `mod "<id>" overrides media/lua/shared/translate/ua/...`).
2. Попередження про id: `grep -n "broken modid"` — наших модів там бути не повинно.
3. Помилки з нашими ключами або файлами: шукати назви наших модів і ключі з `Translator` у рядках `WARN`/`ERROR`;
   для кожного знайденого ключа звірити токени нашого тексту з EN (`pz_validator`), перш ніж вважати його нашим.
4. Lua-помилки компаньйона A-Life: `UA_ALifeSpeech` у `ERROR`/`STACK TRACE`.

Відкинути відомий шум одним фільтром:
```
grep -n "ERROR\|WARN\|Exception" console.txt | grep -v "template \"\|AngelCodeFont\|Sanitizing\|debugScriptSound\|Could not find icon\|LoadComponentInfo\|createTagBits\|CustomSandboxOptions\|broken modid"
```

## Відомий шум (не наш), перевірено 2026-12-02 на 42.22.2 і 42.23.0-RC1

| Запис | Чий |
|---|---|
| `broken modid "GanydeBielovzki's Frockin …"` (11 шт.) | моди Frockin: апостроф і `!` в id (правила 42.23) |
| `reportMissingArgumentsFromPastAbuse … Sandbox_TakeABathAndShower_*`, `Sandbox_MFSCommunityFix*`, `Sandbox_ExplosivesOptions_*` | `%` у текстах цих модів |
| `reportMissingArgumentsFromPastAbuse … ContextMenu_TieHair` | гра 42.22.2 викликає рядок без аргументу; наш текст має `%1`, як EN |
| `Could not find icon: Build_AnvilStone, script = Кам'яне ковадло` | ванільний скрипт без іконки; у `script =` гра пише перекладену назву |
| `AngelCodeFont failed to load page 0 texture …` | гра |
| `template "DAMN…" not found`, `Sanitizing container name` | моди машин і рідин |
| `no such sound "…"` (`debugScriptSound`) | моди зброї |
| `require("…") failed`, `recursive require()` | ванільний Lua й інші моди |
| `IntegerConfigOption.parse() "ALife.Combat_BulletPenetration"`, `EvolvingTraitsWorld.*` | налаштування модів у збереженні |
| `[ALIFE-SERVER] verdict=WARN … files=unknown` | самодіагностика A-Life, не наш компаньйон |
| `mod <id> calls getFileReader/getFileWriter at …; use getModStorage():… instead` (42.23, рівень LOG) | порада гри модам; для `UA_Translation_ProjectALifeNPCs_Speech` — відомо, задача в A-Life `ROADMAP.md` (T1) |
| `LuaManager$GlobalObject.reloadLuaFile is not available to mods` (42.23-RC2) | Yet Another PZ Library: гра заборонила модам цю функцію |
| `ImportedSkeleton … bone index`, `skinningData is null`, `CellLoader missing tile`, `Basements … duplicate RoomDef` | гра / моди моделей і мап |
