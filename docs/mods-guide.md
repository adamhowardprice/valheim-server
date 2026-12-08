# Server mods for the Lunastan server

How to build your own mods, install them, and use mods other people have published, on the Hostinger VPS that hosts Lunastan.

The scripts in `scripts/` automate parts of this guide: `install-bepinex.sh` does step 1, and `install-valheimone.sh` installs one published mod. The manual commands are kept here so each step can be understood and repeated for other mods.

Status of this guide: the server layout and commands match what is running today (Valheim `l-1.0.32`, network version 42, vanilla, crossplay on). The BepInEx steps come from your own `smoke/run.sh` and the BepInExPack page, and have not been run on this VPS yet.

## The one rule: server-side only

You play on an Xbox, and consoles cannot install mods. So every mod on this server has to work with **unmodded clients**.

| Mod type | Works for you? |
|---|---|
| Server-side only (runs on the server, clients stay vanilla) | Yes |
| Client-side only (UI, map tweaks) | No effect on a server; PC friends can use them on their own |
| Server and client (new items, new pieces, gameplay rules) | No. Xbox cannot match it |
| Anything that enforces mod versions on connect | No. It rejects the vanilla client |

Guides online disagree about whether BepInEx works with `-crossplay` at all. Your own TowerWatch test settled it for this setup: a server-only plugin ran under crossplay with a real Xbox session. The condition is that `libpulse-mainloop-glib0` is installed, which it is.

## Where things are on the VPS

| What | Path |
|---|---|
| Server files | `/home/valheim/server` |
| World | `/home/valheim/data/worlds_local/Lunastan` |
| Service | `valheim.service` (`systemctl start|stop|restart valheim`) |
| Server password | `/etc/valheim.env` |
| Backup script | `/usr/local/bin/valheim-backup.sh` |
| Backups | `/var/backups/valheim` |
| Mods (after step 1) | `/home/valheim/server/BepInEx/plugins/<ModName>/` |
| Mod settings (after step 1) | `/home/valheim/server/BepInEx/config/` |
| Mod log (after step 1) | `/home/valheim/server/BepInEx/LogOutput.log` |

All commands below run as root on the VPS unless they say "on your Mac".

## Step 1. Install BepInEx on the server (once)

BepInEx is the loader that every mod needs. The server is vanilla today, so this comes first.

Take a backup, then stop the server:

```bash
/usr/local/bin/valheim-backup.sh
systemctl stop valheim
```

Download the pack and copy it into the server folder. `5.4.2360` is the latest version on Thunderstore and the one your smoke test uses:

```bash
cd /tmp
curl -fsSL -o bepinex.zip "https://thunderstore.io/package/download/denikson/BepInExPack_Valheim/5.4.2360/"
unzip -qo bepinex.zip "BepInExPack_Valheim/*" -d bepinex
cp -R bepinex/BepInExPack_Valheim/. /home/valheim/server/
mkdir -p /home/valheim/server/BepInEx/plugins
chown -R valheim:valheim /home/valheim/server
```

Tell the service to load it. These are the same variables as `start_server_bepinex.sh`, added as a systemd drop-in so the original unit stays untouched:

```bash
mkdir -p /etc/systemd/system/valheim.service.d
cat > /etc/systemd/system/valheim.service.d/bepinex.conf <<'EOF'
[Service]
Environment=DOORSTOP_ENABLED=1
Environment=DOORSTOP_TARGET_ASSEMBLY=./BepInEx/core/BepInEx.Preloader.dll
Environment=LD_LIBRARY_PATH=/home/valheim/server/doorstop_libs:/home/valheim/server/linux64
Environment=LD_PRELOAD=libdoorstop_x64.so
EOF
systemctl daemon-reload
systemctl start valheim
```

Check that BepInEx loaded and crossplay still registers:

```bash
tail -n 30 /home/valheim/server/BepInEx/LogOutput.log
journalctl -u valheim --no-pager | grep -i "join code" | tail -n 2
```

Then join from the Xbox before adding any mod. If the join works here, any later problem comes from a mod and not from the loader.

### Back to vanilla in one step

Removing the drop-in turns off every mod without deleting anything:

```bash
rm /etc/systemd/system/valheim.service.d/bepinex.conf
systemctl daemon-reload
systemctl restart valheim
```

## Step 2. Build your own mod

Your TowerWatch repo already has the whole toolchain, and Docker is the only requirement. Run these on your Mac, in `~/Code/towerwatch`.

1. **Get the server's assemblies.** Mods compile against the game's DLLs, so they must come from the same version the server runs.

   ```bash
   make fetch
   ```

2. **Check names after a game patch.** This decompiles `assembly_valheim.dll` into `.decompiled/` so you can confirm that the classes, fields and methods you patch still exist.

   ```bash
   make decompile
   ```

3. **Build.**

   ```bash
   make build
   ```

   The DLL lands at `src/TowerWatch/bin/Release/TowerWatch.dll`. A patched method that changed its signature shows up here as a compile error, or later as a Harmony error in the log.

4. **Test.** Run the `Smoke` workflow on GitHub. It boots the real server with the plugin on an x86-64 runner. The server cannot run on Apple Silicon, so this replaces a local run.

TowerWatch itself was built for 1.0.21. It needs steps 1 to 4 against 1.0.32 before it goes on this server.

### Starting a new mod

Copy the shape of `TowerWatch.csproj`: target `net462`, reference `BepInEx.Core`, and reference `assembly_valheim` with `Publicize="true"` so internal members are reachable. The smallest useful plugin is:

```csharp
using BepInEx;
using HarmonyLib;

[BepInPlugin("com.adamprice.mymod", "MyMod", "0.1.0")]
public class Plugin : BaseUnityPlugin
{
    private void Awake()
    {
        new Harmony("com.adamprice.mymod").PatchAll(typeof(Plugin).Assembly);
        Logger.LogInfo("MyMod loaded");
    }
}
```

### What a server-only mod can and cannot do

These come from how TowerWatch had to be written, and they apply to any mod for vanilla clients:

- **Use only what a vanilla client already knows.** Vanilla prefabs, vanilla items, vanilla RPCs and ordinary ZDO data all work. A new prefab, item or RPC does not, because the client has no code for it.
- **The server simulates nothing by default.** Each area is owned and simulated by a player's client. Server code that should act in the world has to take ownership of the specific objects it controls, as TowerWatch does for its archers.
- **Changes to prefab data affect only the server's copy.** Tuning a weapon's values on the server changes behavior only for creatures the server owns.
- **The server has no camera.** Anything driven by animation events needs the animator set to always animate, or the event never fires.
- **Guard for the dedicated server.** Check `ZNet.instance.IsDedicated()` so the plugin does nothing if it is ever loaded in a client.
- **Test with a real console session.** CI proves the server side. Only an Xbox join proves the client sees what you intend.

## Step 3. Install a mod on the server

The steps are the same for your own DLL and for a downloaded one.

1. Take a backup:

   ```bash
   /usr/local/bin/valheim-backup.sh
   ```

2. Copy the DLL up from your Mac, into a folder named for the mod:

   ```bash
   ssh root@YOUR_VPS_IP "mkdir -p /home/valheim/server/BepInEx/plugins/TowerWatch"
   scp src/TowerWatch/bin/Release/TowerWatch.dll root@YOUR_VPS_IP:/home/valheim/server/BepInEx/plugins/TowerWatch/
   ```

3. Fix ownership and restart:

   ```bash
   chown -R valheim:valheim /home/valheim/server/BepInEx
   systemctl restart valheim
   ```

4. Confirm that it loaded with no errors:

   ```bash
   grep -iE "towerwatch|error|exception" /home/valheim/server/BepInEx/LogOutput.log | tail -n 30
   ```

5. Join from the Xbox and try the mod.

To remove a mod, delete its folder under `BepInEx/plugins` and restart. Add one mod at a time, so a problem has only one possible cause.

## Using existing mods

Yes, you can, within the same rule: the mod has to be server-side only and built for vanilla clients.

### How to find them

Thunderstore (`thunderstore.io/c/valheim`) is the main catalog. It has a **Server-side** category, but that tag is not enough, because many mods carry both the Server-side and Client-side tags and need both. Read the mod's README and look for a plain statement such as "server-side only" or "works with vanilla clients". Then check which game version it was last updated for.

### Examples that state they are built for vanilla clients

I have not run any of these on 1.0.32. Each is described by its own page or by a hosting guide.

| Mod | What it does | Note |
|---|---|---|
| ServersideQoL (ArgusMagnus) | Auto-sort chests, refuel smelters from containers, auto-close doors and similar | Its README says it is designed and tested for dedicated servers with vanilla clients such as Xbox |
| Dedicated Simulation (Sarkastic_gg) | Makes the server simulate the world, where vanilla hands each area to a player | Its page says players keep vanilla clients. See the warning below |
| ValheimOne (Nexus Mods) | Live web map, item codex and admin console in a browser | Its page says it runs entirely server side |
| Cron Job, ValheimRcon | Scheduled commands, remote console | Listed as server-side only in a hosting guide |

**Do not run Dedicated Simulation together with TowerWatch without testing.** Both change who owns and simulates objects, and TowerWatch patches `ZDOMan.ReleaseNearbyZDOS` and `ZNet.SetReferencePosition` to keep only its archers on the server. Two mods rewriting the same ownership logic can conflict.

### How to install one

1. On the mod's Thunderstore page, use **Manual Download** and unzip it on your Mac.
2. Check the page's dependency list. Each dependency other than BepInExPack is another mod to install the same way, and it has to be server-side safe too.
3. Copy the DLLs to `/home/valheim/server/BepInEx/plugins/<ModName>/` as in step 3.
4. Restart once so the mod writes its settings file to `BepInEx/config/`, edit that file, and restart again.

### What to avoid

- Anything listed as "server and client" or "install on all clients".
- Content mods (new items, pieces, creatures, biomes), including most mods that depend on Jotunn.
- Large overhauls such as Valheim Plus and Epic Loot.
- Mods that check client mod lists or versions on connect.

## After a Valheim patch

Your Xbox updates itself and the server does not. When the Xbox can no longer connect:

1. Back up: `/usr/local/bin/valheim-backup.sh`
2. Update the server:

   ```bash
   systemctl stop valheim
   sudo -u valheim /home/valheim/steamcmd/steamcmd.sh \
     +force_install_dir /home/valheim/server +login anonymous +app_update 896660 +quit
   systemctl start valheim
   ```

3. Check the version: `journalctl -u valheim --no-pager | grep -i "valheim version" | tail -n 1`. The network version must match the one on the client's main menu.
4. Check `BepInEx/LogOutput.log` for errors. A game patch can break any mod.
5. If a mod breaks, remove its folder or go back to vanilla with the drop-in, then rebuild your own mods (step 2) or wait for the author's update.

## Troubleshooting

| Symptom | Likely cause | What to do |
|---|---|---|
| No `LogOutput.log` appears | BepInEx did not load | Check the drop-in file and that `doorstop_libs/libdoorstop_x64.so` exists |
| No join code after adding a mod | The mod broke startup or crossplay | Read `journalctl -u valheim`, remove the mod, restart |
| Xbox is rejected on connect | A mod requires client files or checks versions | Remove that mod |
| Harmony or "method not found" errors | The mod was built for a different game version | Rebuild it, or get the author's update |
| Mod loads but nothing happens in the world | The server does not own the objects involved | See "What a server-only mod can and cannot do" |
| Server will not start at all | A bad plugin or a broken update | Go back to vanilla with the drop-in, then add mods back one at a time |
