# FableHub 0.33.1

### Install
1. Close the game, then delete your old `Interface\AddOns\FableHub` folder.
2. Unzip so that `Interface\AddOns\FableHub\FableHub.toc` exists.
3. Your settings and guild data are kept.

It syncs with 0.32.x and 0.33.0, but please everyone update: older versions share guild bank tabs with the whole guild.

### Fixed: guild bank tabs you can see weren't showing
- Guild Bank > Contents now shows every tab the game lets you see when you open the guild bank, and shares it with guildmates of your rank and the ranks above.
- FableHub used to trust the Guild Master's copy of who may see each tab, and on Forever that copy can come out wrong. Now what your own game shows you counts first, and a copy that looks wrong is ignored.
- Bank tabs and their logs are now only sent privately to people allowed to see them. The guild's gold is still shared with everyone.
- After updating, the Contents page may be empty until someone opens the guild bank again.
