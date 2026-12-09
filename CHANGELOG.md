# FableHub 0.35.0

### Install
1. Close the game, then delete your old `Interface\AddOns\FableHub` folder.
2. Unzip so that `Interface\AddOns\FableHub\FableHub.toc` exists.
3. Your settings and guild data are kept.

It syncs with 0.26.x and newer as normal.

This is a behind-the-scenes release getting FableHub ready for 1.0. Nothing looks different.

### Fixed
- Coming back after three months or more away no longer wipes your own guild's saved data. Only guilds you haven't opened for 90 days are tidied away.
- When your old realm-named data is moved over, its backup is now really kept for 90 days.
- A damaged saved data file no longer causes errors at login. The broken parts are dropped and refill from guildmates.
- A guildmate's FableHub version shown on the roster can only be changed by that guildmate.
- Fake version numbers can no longer hide the "a newer FableHub is out" notice.
- A guildmate with a modified game can no longer stall sharing for everyone by flooding half-finished messages.

### New
- `/fhub bug` shows which FableHub version last ran on your account.
