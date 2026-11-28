# WinMigrate

An all-in-one tool for moving to a clean Windows install. It has two parts:

1. **Backup**, run on your old Windows. It finds the apps you actually use, saves the list, and copies their settings. You can add or remove anything on the list. It also saves the Windows settings you pick, browser profiles, game saves and any extra folders. Everything goes into **one zip file**.
2. **Restore**, run on the fresh Windows. It installs the apps with **winget**, falling back to **Chocolatey**, then copies every saved setting back where it belongs. It finishes with a report listing anything you still need to do by hand.

It is plain PowerShell 5.1 with a Windows Forms GUI, so it runs on any Windows 10/11 with nothing to install first.

## Quick start

**On the old PC**

1. Copy this folder anywhere, e.g. `Desktop\WinMigrate`.
2. Double-click **`Start-WinMigrate.cmd`** and accept the admin prompt.
3. Choose **Backup**. The scan takes a minute or two.
4. Review the tabs:
   - **Apps**: apps used in the last 30 days (you can change the number) or pinned to the taskbar are ticked. Untick what you don't want. Use *Add app...* for anything missing; you can search winget, pick from the built-in catalog, and point at settings folders or files. Double-click a row to edit it.
   - **Windows settings**: toggles for theme, wallpaper, mouse, keyboard, region, Explorer, taskbar, Wi-Fi, power plan and more (see below).
   - **Browsers**: detected browser profiles.
   - **Game saves**: detected save folders. *Add save folder...* adds more.
   - **Extra folders**: any folders you want to bring along.
5. Pick where to save the zip and press **Create backup**. Copy the zip to a USB drive, external disk or cloud storage.

**On the new PC**

1. Connect to the internet.
2. Open the zip, copy the **`_WinMigrate`** folder out of it, and run **`Start-WinMigrate.cmd`** inside it. A copy of the tool is stored in every backup.
3. Choose **Restore** and pick the zip. If it sits next to the `_WinMigrate` folder, it is found automatically.
4. Untick anything you don't want and press **Start restore**.
5. When it finishes, open **`WinMigrate restore report.html`** on your Desktop. It lists apps that need a manual install, with links. Then restart the PC.

## How it decides what you "use regularly"

The backup combines several usage sources:

| Source | What it tells us |
|---|---|
| Apps & Features (registry Uninstall keys) | What is installed, install folder, publisher, version |
| **UserAssist** registry | Programs you started from Explorer / Start, with run count and last run time |
| **Prefetch** (`C:\Windows\Prefetch`) | Last run time of every executable (needs admin) |
| **BAM** (Background Activity Moderator) | Full path and last run time per executable (needs admin) |
| Taskbar pins | Pinned apps always count as regular |
| Running processes | Counts as used right now |
| Start-menu shortcuts | Fill in the install folder when the registry entry has none |

Each executable is matched to the app whose install folder contains it. An app is *regular* if it was used within N days, or is pinned.

App runtimes and drivers (VC++ redistributables, .NET, NVIDIA/Realtek drivers), Windows built-ins (Edge, Photos, Calculator...) and launcher games (Steam/Epic/GOG titles) are hidden by default. Tick *Show runtimes, built-ins, launcher games* to see them.

## How apps are reinstalled

- `winget export`, or the `Microsoft.WinGet.Client` PowerShell module if installed, tells us which installed apps winget recognises. Those IDs are matched to the installed programs.
- A built-in **catalog** (`data/apps.json`, about 90 popular apps) supplies winget and Chocolatey IDs, settings locations, registry keys and processes to close.
- On restore, for each app: **winget by ID**, then **Chocolatey by ID** (installed automatically if needed), then **winget by exact name**. Anything still missing goes in the report.
- If winget is missing or broken on the fresh install, the tool registers App Installer. If that fails, it runs Microsoft's `Repair-WinGetPackageManager`, and as a last resort installs App Installer from `aka.ms/getwinget`.

## What settings are copied

**App settings** come from the catalog, or from whatever you enter in *Add/Edit app*:
- **Folders and files**, e.g. `%APPDATA%\Notepad++`, OBS scenes, VS Code `settings.json`, keybindings and snippets, qBittorrent, Thunderbird profiles, KeePass config.
- **Registry keys**, e.g. 7-Zip, PuTTY sessions, WinSCP, MPC-HC.
- **Export commands**, e.g. the VS Code and Cursor extension lists, which are reinstalled with `code --install-extension`.

Running apps are closed (after asking) before backup, and closed again before their settings are restored. Freshly installed apps often start by themselves.

**Windows settings** are toggles on the *Windows settings* tab:

| Toggle | Default |
|---|---|
| Theme (dark/light, accent, transparency) | on |
| Desktop wallpaper | on |
| Mouse, pointer and touchpad | on |
| Keyboard layouts / input languages | on |
| Region, formats, time zone | on |
| File Explorer options (extensions, hidden files, ...) | on |
| Taskbar and Start preferences | on |
| Quick Access pinned folders | on |
| Wi-Fi networks **and passwords** | on (sensitive) |
| Power plan | on |
| User environment variables (PATH is merged) | on |
| Hosts file (only if customised) | on |
| Mapped network drives | on |
| Fonts you installed | on |
| SSH keys (`~/.ssh`) | **off** (sensitive) |
| Start menu pins (Windows 11) | on, best effort |
| Taskbar pins | on, best effort |

**Browsers**: whole profiles (bookmarks, extensions, history, settings, sessions) for Chrome, Edge, Brave, Vivaldi, Opera / Opera GX, Chromium, Firefox, LibreWolf, Waterfox, Zen and Floorp. Caches are skipped. A browser profile that already exists on the new PC is renamed `...before-winmigrate-<date>` rather than deleted.

**Game saves**: `Saved Games`, `Documents\My Games`, `AppData\LocalLow` (Unity games), Unreal Engine `Saved` folders, common publisher folders in Documents, Minecraft (`.minecraft` without the re-downloadable parts), Steam `userdata` and Ubisoft savegames. Anything else can be added by hand.

### Paths work for a different user name

Paths are saved as tokens such as `{APPDATA}`, `{LOCALAPPDATA}`, `{DOCUMENTS}`, `{USERPROFILE}`, `{SAVEDGAMES}` and `{PROGRAMFILES}`. They are resolved on the new PC, so a different user name, or Documents redirected to OneDrive (or no longer redirected), still lands in the right place. Imported `.reg` files and environment variables have the old profile path rewritten to the new one.

## Known limits

- **Chromium passwords and cookies** (Chrome, Edge, Brave, Opera, Vivaldi) are encrypted with a key tied to the old Windows install. Bookmarks, extensions and settings come across; logins do not. Turn on browser sync, or export passwords to CSV before you wipe. Firefox-based browsers keep their passwords.
- **Default apps** (browser, PDF reader, ...) cannot be set by tools on Windows 10/11. The report reminds you.
- **Game installs** are not copied; reinstall them through Steam, Epic and so on. Steam can re-detect an existing library folder on another drive.
- Microsoft Store apps are reinstalled when winget can identify them. Some apps refuse elevated installers (notably Spotify); those land in the report with a link.
- Start-menu and taskbar pins are best effort, because Windows changes these formats between versions.
- Files in OneDrive that are online-only are skipped; they come back through OneDrive anyway.
- Run WinMigrate from **your own account** with admin rights. If you elevate with a *different* admin account, its profile would be backed up instead; the tool detects this and warns you.

## Security

The zip is **not encrypted**. Depending on what you tick, it can hold Wi-Fi passwords, SSH keys, browser profiles and chat sessions (e.g. Telegram). Keep it somewhere safe and delete it once the new PC is set up. If you want encryption, wrap it in a password-protected 7-Zip archive.

## Adding apps to the catalog

Edit `data/apps.json`:

```json
{
  "name": "My App",
  "match": "^My App",
  "winget": "Vendor.MyApp",
  "choco": "myapp",
  "processes": ["myapp"],
  "settings": [
    "{APPDATA}\\MyApp\\config.ini",
    { "path": "{LOCALAPPDATA}\\MyApp", "exclude": ["Cache", "*.log"] }
  ],
  "registry": ["HKCU\\Software\\Vendor\\MyApp"],
  "notes": "Shown in the restore list."
}
```

- `match` is a regular expression tested against the name shown in Apps & Features.
- An exclude pattern without a backslash matches a file or folder **name** at any depth. A pattern with a backslash matches the path relative to the setting folder.

## Files

| Path | Purpose |
|---|---|
| `Start-WinMigrate.cmd` | Launcher (asks for admin, bypasses execution policy) |
| `WinMigrate.ps1` | Entry point |
| `src/Common.ps1` | Logging, path tokens, process runner, zip and registry helpers |
| `src/Discovery.ps1` | App scan, usage history, winget matching, browser and game detection |
| `src/WindowsSettings.ps1` | The Windows settings toggles (backup and restore for each) |
| `src/Backup.ps1` | Writes the backup zip |
| `src/Restore.ps1` | winget/Chocolatey setup, installs, settings restore, report |
| `src/Gui.ps1` | Windows Forms windows |
| `data/apps.json` | App catalog |

Logs are written to `%TEMP%\WinMigrate-<date>.log`.

### Backup zip layout

```
manifest.json            what was saved and where it goes back
apps.csv                 readable app list
README.txt               restore instructions
apps/<nnn>/f<k>/...      app settings files/folders
apps/<nnn>/r<k>/*.reg    app registry keys
apps/<nnn>/x1/list.txt   export command output (e.g. VS Code extensions)
windows/<id>/data/...    Windows settings
browsers/<id>/data/...   browser profiles
games/<nnn>/data/...     game saves
folders/<nnn>/data/...   extra folders
_WinMigrate/...          copy of this tool
```
