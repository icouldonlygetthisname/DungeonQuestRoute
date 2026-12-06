# Tools (offline, not part of the addon)

Regenerate `Guide.lua` after QuestieDB or Zygor Guides Viewer (Forever) updates. Run with Lua 5.1 from PowerShell:

1. Quest list: every dungeon quest in QuestieDB plus every prerequisite step before it.

   ```
   cd "E:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\QuestieDB"
   lua E:/VScode/DungeonQuestRoute/tools/questids.lua . E:/VScode/DungeonQuestRoute/tools questids.txt
   ```

   `questids.lua` reads QuestieDB's baked `.toc` metadata with `cborlib.lua` (base64 + CBOR).

2. Directions from Zygor's Forever leveling and dungeon guides for those quests:

   ```
   lua E:/VScode/DungeonQuestRoute/tools/zygor.lua "E:/Program Files (x86)/World of Warcraft/_forever_/Interface/AddOns/ZygorGuidesViewerForever/Guides-Forever" questids.txt E:/VScode/DungeonQuestRoute/Guide.lua
   ```

Zygor's guides are GPL; `Guide.lua` credits them in its header. Don't copy `tools\` into the game folder.
