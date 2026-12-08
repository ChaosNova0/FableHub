# FableHub 0.32.0

### Install
1. Close the game, then delete your old `Interface\AddOns\FableHub` folder.
2. Unzip so that `Interface\AddOns\FableHub\FableHub.toc` exists.
3. Your settings and guild data are kept.

It syncs with 0.31.x as normal. Guildmates on older versions won't see the new transmute cooldowns until they update.

### New: everyone's rolls on the roll popup
- Clicking Main spec or Off spec still rolls for you, but the popup now stays open and shows what you rolled.
- Below it, everyone's rolls fill in as they come in: main spec first, then off spec, highest first, with ties marked and each person's prio place for the item ("1st prio").
- Pass now shows "You passed" and keeps the list open. It still sends nothing to anyone.
- The list grows to 8 rows, then scrolls. When the roll ends it says Done, stays 5 seconds and fades out.
- `/fhub testroll` shows sample rolls when you click a button, so you can see the list without rolling for real.

### New: export loot history to That's My BIS (officers)
- Loot history has an **Export for That's My BIS** button for ranks that can edit loot.
- Copy the text and paste it into That's My BIS under Loot > Assign Loot > Import Loot From CSV.
- Choose new loot since your last export, the last 7 or 30 days, or everything. Long exports come in parts of 150.

### New: resizable award window
- Drag the award window's bottom-right corner to resize it. `/fhub resetwindow` puts it back.

### Updated for Forever
- Onyxia's Lair can now be picked for raid nights.
- Raid buffs now match Forever's classes. Divine Spirit and Blessing of Kings count for every priest and paladin, and Hunter's Mark is listed. Blessings of Salvation, Light and Sanctuary, Tranquil Air Totem and Curse of Shadow are gone, as they aren't on Forever.
- The ready check knows Forever's new flasks and elixirs, and counts up to 3 paladin blessings.
- Transmute cooldowns are now shown as two: Arcanite / Legionite, and the elemental transmutes.
- Most Craftsman's Writs now say who to hand them in to.
