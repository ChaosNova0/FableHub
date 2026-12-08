# FableHub 0.33.0

### Install
1. Close the game, then delete your old `Interface\AddOns\FableHub` folder.
2. Unzip so that `Interface\AddOns\FableHub\FableHub.toc` exists.
3. Your settings and guild data are kept.

It syncs with 0.32.x as normal. Officers, please update first: until you do, your FableHub may send raid plans to updated guildmates, who ignore them.

### Removed
- **Raid plans** are gone, along with the Raid plan button on raid nights and the "Your group" box in Home's raid banner. Saved plans are deleted the first time 0.33 loads.
- **Craftsman's Writs** is gone from the Professions section.

### New: a tidier Settings page
- Options are grouped into Window, Chat alerts, Raids & loot, Privacy, Officer tools, and Data & troubleshooting.
- You only see the options you can use. Officer options no longer show greyed out to members, who see which ranks are officers instead.
- Every option explains itself when you hover over it.
- Window opacity is now a slider. The mouse wheel works on it too.
- **Report a problem** builds the same report as `/fhub bug`, ready to copy into Discord.
- Officer ranks and feature permissions are now on one **Officer settings** page.

### Fixed
- Announcing awarded loot in raid chat now needs the Loot permission, like the award window.
