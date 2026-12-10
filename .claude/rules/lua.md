---
paths:
  - "**/*.lua"
  - "_shared/tools/lua51/**"
  - "_shared/scripts/lab_lua.ps1"
---

# Lua (Project Zomboid / Kahlua = Lua 5.1 grammar)

Cheat sheet with the why and the details: `_shared/tools/lua51/README.md`.

- Tools: only `_shared/scripts/lab_lua.ps1` (`status`, `check`, `run`, `install`). Never call `lua5.1.exe`/`luac5.1.exe`
  directly: plain `lua5.1` can write and delete files, `luac` without `-p` writes `luac.out`, `-o` overwrites files.
- Syntax gate for Lua we write (before a commit or a deploy): `lab_lua.ps1 -Action check -Path <our mod folder> -AsciiOnly`
  ends with `SYNTAX OK`. A failure stops the work; fix the code, never skip the gate.
- Third-party and vanilla Lua: `check` only (read-only). Never `run` it; `run` is for our own test scripts inside the
  repository and executes them in a sandbox without `io`/`os`/loaders.
- Write Lua 5.1 only: no `goto`, `//`, bit operators, `utf8.*`, integer-division tricks, no `0.0f` number suffixes.
  UTF-8 without BOM, CRLF, ASCII code (Ukrainian text in JSON translation files).
- luac passing is not proof the code works in the game: check `console.txt` after a local deploy. Sandbox results on
  non-ASCII strings are not representative (Kahlua strings are Java strings).
- `bin/` is git-ignored and pinned by SHA256; a new Lua version or source or any other download needs the user's permission.
