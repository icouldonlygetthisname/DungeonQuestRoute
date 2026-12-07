# Dungeon Quest Route

The user's own addon, for WoW Forever only (16001). You pick a dungeon, it lists the dungeon's quests this character still needs (from QuestieDB via LibQuestieDB, contract 2), and it routes to every quest giver through Shortest Path Forever's public API. There is no remote.

## Regenerating the guide data

`Guide.lua` is generated offline from QuestieDB and Zygor's Forever guides. Regenerate it after either updates. tools/README.md has the exact commands, run with Lua 5.1 from PowerShell. Zygor's guides are GPL, so `Guide.lua` credits them in its header. Never copy `tools\` into the game folder.

## Working with the user here

- **Don't build features out of remarks about plans.** In December 2026 a "Transmog run" tick box and mode were added (`ns.TransmogRun`, commit `7e95188`) when the user had only said that high-level quests like Rot and Regret are worth doing later, overlevelled, for transmog. That code is still in the addon. Ask before extending it, and ask whether it should stay.
- Step directions follow the same rules as DeadDropGuide/CLAUDE.md: landmarks relative to bosses, warnings first, nothing unverified stated as fact.
