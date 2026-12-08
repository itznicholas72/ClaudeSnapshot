# Claude Snapshot (WoW Forever)

Saves each character's info to SavedVariables so Claude can read it:
level/class/stats/gold, equipped gear (with stats), bags, bank, professions, talents and quest log.

## Install
Copy `ClaudeSnapshot.toc` and `ClaudeSnapshot.lua` into
`World of Warcraft/_forever_/Interface/AddOns/ClaudeSnapshot/`.

## Use
- Saves automatically ~5 s after login and whenever gear or bags change (never at logout, when the game has already unloaded character data).
- The bank can only be read while it's open: open and close a banker once per character; the last bank read is kept.
- `/snap` saves right away. WoW only writes the file on `/reload` or logout.
- One entry per character in `WTF/Account/<account>/SavedVariables/ClaudeSnapshot.lua`.

## Auction House recorder
While the AH is open, every search you run is saved to `ClaudeSnapshotAH` (name, quality, required level, slot, armor type, lowest price; full stats when you click into an item).
- `/snapah scan` (AH open) runs a full AH scan and keeps green+ gear the current character can use, from 12 levels below to 3 above (once per 15 min). Auctionator's Full Scan is captured too.
- `/snapah` shows how many items are recorded, `/snapah clear` resets them.
- `/reload` to write them to disk.
