# FableHub 0.34.0

### Install
1. Close the game, then delete your old `Interface\AddOns\FableHub` folder.
2. Unzip so that `Interface\AddOns\FableHub\FableHub.toc` exists.
3. Your settings and guild data are kept.

It syncs with 0.32.x and 0.33.x as normal, but please everyone update: older versions don't receive the Guild Master's list of who may see each bank tab, and 0.33.1 can get stuck on an old copy of a tab.

### Fixed: guild bank contents stopped updating
- A tab now updates when someone of a lower rank opens the bank, as long as the copy you have is over an hour old. In 0.33.1 it only updated from your own rank or higher.

### Fixed: FableHub couldn't learn who may see each bank tab
- The game doesn't let addons read another rank's bank permissions directly, so the Guild Master's list always came out wrong and was thrown away.
- **Guild Master:** open **Guild Control → Bank Tab Permissions** and click through every rank once. FableHub reads each rank as you look at it and shares the list a few seconds after you finish. Do it again after changing who may see a tab.
- Once the list is shared, each bank tab goes to every rank allowed to see it, no matter who opened the bank.
- `/fhub bug` now shows whether the list has arrived, and for the Guild Master, how many ranks have been looked at.
