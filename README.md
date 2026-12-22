# Pasture Welfare 1.3.11.2

[Illustrated player guide](docs/Pasture-Welfare-Player-Guide.pdf) · [Derwen Modding downloads](https://github.com/MX5Marc/Derwen-Modding-Downloads/releases)

**Mod for Farming Simulator** · FS25 · PC

Decide when to move stock and when to bring it back. Pasture Welfare shows how wet ground, hoof damage, shelter and stocking levels affect the grazing available to your animals.

### Compare sites before building

While placing a supported pasture in Construction, press **Left Ctrl + Left Shift + P** to show pasture conditions. Move or rotate the footprint and compare locations. Press the same keys to hide the preview. Full soil readings require **Realistic Water & Soil Management** on the host.

### Read the pasture

Open **Animals** and select a supported pasture. Choose **Manage Pasture** to check ground condition, feed and stocking pressure. If natural grazing is running short, supplement the ration or move some animals.

### Give worn ground time

Move the animals off damaged ground. Recovery starts automatically when soil and weather allow. Check the pasture again before restocking. No paid repair booking is needed.

### Changes in 1.3.11.2

The release description explains the site preview and natural recovery. Legacy price messages now use the game currency formatter where available.

### Install

Download **`FS25_DM_PastureWelfare.zip`** from **Assets**. Keep it zipped in `Documents/My Games/FarmingSimulator2025/mods`. Select **Pasture Welfare** when you load your save.

The illustrated **`Pasture-Welfare-Player-Guide.pdf`** is a separate download. Only the mod ZIP goes in the mods folder.

### Use and sharing

You can play, make private edits and share gameplay videos. Multiplayer use is welcome where supported. Please share the official download link. Get written permission before redistributing files, publishing edits, bundling the mod with a map or reusing scripts or assets. Third-party rights remain in place.

Read the [Derwen Modding Licence v1.0](LICENSE.txt) or see the end of `modDesc.xml` in the ZIP.

## Packaging

From the repository root, run `git archive --format=zip -o ../FS25_DM_PastureWelfare.zip HEAD`. The archive contains the game files with `modDesc.xml` at the root. Upload the PDF separately.

The 1.3.11.2 package passed 14 of 15 GIANTS Test Runner 0.9.24 groups with zero package warnings. PublicLuaCheck flagged 104 protected calls. These remain in place to handle failures, including errors from optional integrations. The checks included GIANTS Editor 10.0.14. Gameplay testing remains separate.
