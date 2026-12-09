# FableHub 1.0.0

### Install
1. Close the game, then delete your old `Interface\AddOns\FableHub` folder.
2. Unzip so that `Interface\AddOns\FableHub\FableHub.toc` exists.
3. Your settings and guild data are kept.

It syncs with 0.26.x and newer as normal. Guildmates need 0.36 or newer for you to see their gear and talents.

### New: a new-look window
- A cleaner window for everyone: the guild's name and a search box across the top, and a sidebar that only opens the section you're in. Each page shows a short count beside its title (for example "152 members, 21 online").
- If the new window gives you trouble, type `/fhub oldui` and then `/reload` to get the old one back for now (`/fhub newui` to return). Please tell us in Discord what went wrong.

### New: search
- Start typing in the search box (or `/fhub find text`) to find guildmates, recipes (with who can make them), guild bank items (only tabs your rank can see) and loot history.
- Click a result, or press Enter, to open it on its page with the row marked.

### New: right-click any name
- Right-click a name on Members, Alts, Home, the recipe and crafter lists, loot history or craft requests for **Whisper**, **Inspect**, **Invite to group**, **Show alts** and **Copy name**.

### New: character panel (Inspect)
- Opens beside the window and shows one guildmate at a time, even while they're offline.
- **Overview**: item level, missing enchants, alts, talent points, and professions with cooldowns.
- **Gear**: what they're wearing, laid out like the character window, with item tooltips and a red mark on anything missing an enchant.
- **Talents**: their full talent trees. Scroll to zoom, drag to move, and **Pop out** to see all three trees side by side in a bigger window.
- **Loot**: what they've received and their That's My BIS prio spots.
- **Alts**: click one to switch to it.

### New: Members page
- An **Item lvl** column you can sort by, plus filters for rank, class, online, alts and who has FableHub.
- **Columns** brings back Played and Attendance if you want them.

### Changed
- Home has a new layout: announcements on the left; requests, who's online and a small upcoming raids card on the right. Raid sign-ups are in Discord now, so the raid banner and sign-up buttons are gone from Home (attendance is still recorded).
- The chat reminder for raid nights you haven't signed up for is now off unless you turn it on in Settings > Chat alerts. If you had turned it on before, it stays on.

### Fixed
- Several small fixes and extra safety checks on what FableHub accepts from other players.
