# FableHub

**Guild management for WoW: Forever, built for the guild *Fable OCE*.**

![Version](https://img.shields.io/badge/version-1.0.0-c9a26b) ![Client](https://img.shields.io/badge/client-WoW%3A%20Forever-555) ![Status](https://img.shields.io/badge/status-launch%20build-green) ![License](https://img.shields.io/badge/license-MIT-blue)

FableHub puts the guild's organisation in one in-game window: who's who, who can craft what, raid nights and sign-ups, ready checks, loot priorities and the guild bank. Everything travels between guildmates over the game's hidden addon channel. There's no website, bot or account, and nothing leaves the game.

The **search box** in the middle of the window's title bar finds guildmates, recipes, guild bank items and loot history as you type (Enter opens the result on its page, already marked), and the sidebar only opens the section you're in. **Right-click any name** for Whisper, Inspect, Invite to group, Show alts and Copy name.

- **[Player guide](GUIDE.md)**: a walkthrough of every page
- **[Installation](#installation)** · **[Commands](#commands)** · **[For the Guild Master](#setting-up-for-the-guild-master)** · **[How sharing works](GUIDE.md#how-sharing-works)**

---

## What's in it

### Home
The page FableHub opens on.
- On the left: officer **announcements** (pinnable), the Message of the Day, recent loot and a **guild activity** feed (level and profession milestones, new rare recipes, joins and leaves).
- On the right: a **Getting started** card with any setup left for you (it disappears when it's done), craft requests you can make, open bank requests (officers), who's online, and a small list of upcoming raid nights (sign up in Discord).
- The chat reminder for raid nights you haven't signed up for is now off unless you turn it on in Settings > Chat alerts. If you had turned it on before, it stays on.

### Roster
- **Members**: level, rank, zone, notes, **item level** and last seen, with filters for rank, class, online and alts. The **Columns** button adds 30-day raid attendance and time played. The tooltip shows each member's FableHub version and **average item level**, from the gear their own FableHub shares (Settings > Privacy turns it off). Members who choose to share it also show their **time played** (sortable), and the tooltip adds their total with alts and, under 60, level progress with an XP bar, XP per hour and time to the next level.
- **Character panel**: Inspect a guildmate (right-click their name) to see beside the window their **gear** laid out like the character window, with missing enchants marked, their average item level, their **talent trees** (zoom, drag, or pop them out into a bigger window with all three side by side), professions and cooldowns, the loot they've received and their prio spots, and their alts.
- **Alts**: linked automatically from each player's own account and grouped under their main. Players pick their main; officers can fix links.

### Professions
- **Recipes**: every guildmate's recipes, searchable by recipe or crafted item, in rarity colours, highest item level first. Filter by gear slot, armour type and stats (all of them, or any).
- **Cooldowns**: transmutes, Mooncloth and the Salt Shaker next to each character, ready or with the time left. **Cooldown crafts** shows whose are ready across the guild.
- **Craft Requests**: ask the guild for an item; members who know the recipe are told. Claim, mark done, cancel.

### Raids
- **Raid nights**: one-off or weekly, in everyone's own time zone, with sign-ups (Accepted, Late, Tentative, Declined), roles and notes. Attendance is recorded automatically. Officers can import sign-ups from **Raid-Helper** (Discord).
- **Ready check**: flasks or elixirs, food, other consumables, class buffs, blessings and enchants for the whole raid, at every ready check.

### Loot
- Imports **That's My BIS** prio lists and wishlists. Officers can add, reorder or remove entries, and their changes survive re-imports.
- Prio, wishlist and "already has it" in every item tooltip (can be turned off).
- An **award window** for the master looter: start a **roll** (`/roll 100` main spec, `/roll 99` off spec) with a countdown, see the rolls next to prio lists, attendance and recent loot, and award the item. **Give** hands it over through master loot (after a second click), then records and announces it once it has really left the loot window; a plain **Award** records and announces it straight away (for an item you trade). Pugs can roll and be given loot too; only guild members' awards go into loot history. Drag its bottom-right corner to resize it.
- **Export loot history to That's My BIS**: officers copy new loot from Loot history and paste it into That's My BIS's loot import, so received items are marked there too.
- **Pug raids:** loot history only keeps loot from a guild group, where at least half the raid or party are guild members (exactly half counts). In a pug group awards are still announced but not recorded, and loot isn't recorded automatically either. Whether it's a pug group is decided when the award window opens in a group, and stays that way while it's open (people leaving don't change it). Awarding from Loot history after the raid (outside a group) and adding an entry by hand still record.
- A **roll popup** for everyone in the raid with FableHub: the item, a countdown, your prio or wishlist spot (or that you already have it), and **Main spec** / **Off spec** / **Pass** buttons. Once you've picked, it shows everyone's rolls as they come in (with their prio place) until the roll ends. Settings > Raids & loot turns it off; `/fhub testroll` shows a sample to drag into place. Using another loot addon such as Gargul? Turn the award window off in Settings > Officer tools; loot history is still recorded in guild raids.
- An automatic **loot history**: epic loot that guild members receive in a guild raid. Loot is only recorded automatically in a raid inside a raid instance, never in a party (awards from the award window work in a party too).

### Guild Bank
- Every tab, gold and transaction logs, viewable from anywhere, refreshed whenever a member opens the bank.
- **Follows the guild's own tab permissions**: restricted tabs only reach ranks allowed to view them.
- Members can **request items**; officers hand them over or decline.

### Settings
Everything in one place (the cog in the title bar), grouped into Window, Chat alerts, Raids & loot, Privacy (sharing your gear and talents, on by default; sharing your time played, off by default), Officer tools and Data & troubleshooting (including **Report a problem**). You only see the options your rank can use, and every option explains itself on hover. Officer ranks and **feature permissions** share one **Officer settings** page (below).

Officers also get a **Change log**: the last 20 officer actions their FableHub has seen (permission and officer rank changes, raid nights, attendance fixes, That's My BIS imports, loot priority edits, removed loot, announcements, alt links set by hand, and bank requests handed over or declined), with who did it and when. It needs no extra addon messages, and changes made while you were offline show up once catch-up brings them in.

The window can be resized and every page adapts to its width. Table columns can be resized by dragging the line between their titles, and FableHub remembers your widths. If [EllesmereUI](https://www.curseforge.com/wow/addons/ellesmereui) is installed, FableHub uses its accent colour.

---

## Installation

1. Download the latest `FableHub-x.y.z.zip` from **[Releases](../../releases)** (or get it from an officer).
2. Close the game.
3. Unzip it so the folder sits at
   `World of Warcraft\_forever_\Interface\AddOns\FableHub\FableHub.toc`
   (replace any older `FableHub` folder).
4. Start the game. On the character screen, open **AddOns** and make sure **FableHub** is ticked. If it's listed as out of date, tick **Load out of date AddOns**.
5. In game, type **`/fhub`**, then open each of your profession windows once so the guild can see your recipes.

FableHub is useful once a few guildmates have it, and more so once an officer does: officers record attendance and loot, and pass officer data on to people who log in later.

**Coming from the beta?** The first login with 0.19 or later clears the data FableHub saved during the beta (settings are kept) and says so in chat. It refills as guildmates log in.

---

## Commands

| Command | Does |
|---|---|
| `/fhub` | Open or close the window (the minimap button does the same) |
| `/fhub find text` | Open the window with that typed into the search box |
| `/fhub sync` | Ask the guild for anything you've missed |
| `/fhub scan` | Rescan your character (professions, talents) |
| `/fhub status` | What FableHub knows and who uses it |
| `/fhub minimap` | Show or hide the minimap button |
| `/fhub opacity 50-100` | Window opacity (default 85) |
| `/fhub resetwindow` | Put the window (and the award window and roll popup) back at their default size and spot |
| `/fhub bug` | A report to copy into Discord when something's wrong (version, client, name matching, traffic, recent errors) |
| `/fhub ping Name` | Test which spelling of a guildmate's name FableHub can whisper |
| `/fhub reset` | Clear stored guild data |

`/fh` and `/fablehub` work as well.

---

## Setting up (for the Guild Master)

1. **Officer ranks**: cog → Officer tools → *Officer settings* → *Officer ranks*. Ranks up to the one you pick are officers.
2. **Feature permissions** (optional): on the same Officer settings page, a grid of features and ranks where you tick who may use what:

   | Feature | Covers |
   |---|---|
   | Announcements | post, pin, delete |
   | Raid nights | create, edit, cancel; change anyone's sign-up; attendance; Raid-Helper import |
   | Loot | That's My BIS import, prio edits, award window, loot history |
   | Alts | link or unlink anyone's characters |
   | Bank requests | hand over or decline, officer alerts |
   | Craft requests | cancel anyone's request |
   | Ask the bank | ask for guild bank items (every rank by default) |

   Features you don't change follow the officer ranks. The Guild Master can always use everything.
3. **Open Guild Control → Bank Tab Permissions and click through every rank** with FableHub running, so it learns which ranks may view each tab. Do it again after changing who may see a tab. `/fhub bug` shows how many ranks it has seen.
4. **Officers: import That's My BIS** under Loot → Priorities.

---

## Known limitations

- `## Interface: 16001` matched the Forever beta client. If the live client marks FableHub out of date, `/fhub bug` shows the value it expects.
- Players on a connected realm send one copy of each message per FableHub user online, so catch-up is slower for them.
- Guild bank contents are only as fresh as the last time someone with FableHub opened the bank, and a member who can view a tab could misreport it.
- Forged copies of your data are only corrected while you're online.
- With fewer than three other FableHub users online, one answers your catch-up alone: a copy it changed is only caught when the owner's checksum is known.
- Enchant checks on other players need an inspect, which only works within about 28 yards.

---

## Credits and licences

- **LibDeflate** by Haoqian He, zlib licence (`Libs/LibDeflate-LICENSE.txt`)
- **json.lua** by rxi, MIT licence (`Libs/json-LICENSE.txt`)
- **Questrial** by Joe Prince and Laura Meseguer, © 2011 The Questrial Project Authors, SIL Open Font License 1.1 (`Media/Fonts/Questrial-OFL.txt`), included unmodified
- That's My BIS and Raid-Helper are separate services; FableHub only reads the export text they produce.

FableHub's own code is released under the [MIT License](LICENSE).
