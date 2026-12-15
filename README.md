# Folder Icon Picker

Right-click a folder in Finder → **Quick Actions → Set Folder Icon…** and pick an icon. One search box covers three tabs, each showing how many matches it has:

- **Your Library:** the icons in *iCloud Drive/Mac Icons* (or another folder you choose in settings), matched by file name.
- **Symbols & Emoji:** an SF Symbol or emoji on a standard folder, in any Finder colour: the same look as Finder's Customise Folder. Suggestions come from the macOS SF Symbols index and Apple Intelligence, for the folder name or whatever you type. Pick a tag with the **Tag** dots at the top of the window (hover to see the tag name); the previews show the result. The picker starts on the folder's current colour tag. Tags only change if you click a dot (**None** removes the colour tag). The tag is applied whatever icon you choose, but only symbol and emoji folders take its colour.
- **macOSicons:** a live search of macosicons.com, made only while this tab is open, to save your monthly allowance. Any icon you pick is saved into your library folder, so your library grows.
- **Ideas:** Apple Intelligence (on-device) reads the folder name and suggests search terms. Click one to search for it.

### Searching macOSicons

- **Smart / Exact:** Smart (the default) finds related icons, not just name matches. In your library, Apple Intelligence picks icons whose names fit the search, on your Mac (e.g. "car" finds "BMW"). On macOSicons it uses semantic search, which matches what an icon *looks like*. Exact matches names only.
- **Ideas** come from the folder name at first, then follow whatever you type.
- **Filters** (the Filters button on the macOSicons tab): **macOS only** (on by default; hides iOS icons), **Liquid Glass**, **Dark** and **Official** (apps' own, unaltered icons). Your choices are remembered.
- **Credit:** each result shows its designer (or "Official") and download count. Hover for details. Right-click for the designer's page, a search for that name, or Show in Finder for library icons.
- **Saving your allowance:** online search starts after you pause typing, and only for 3 or more letters. Repeat searches in the same window are free, because results are kept. Once the monthly allowance is used up, the app says so and keeps searching your library only.

### Symbols, emoji and colour

macOS 26 stores these settings in an extended attribute on the folder (`com.apple.icon.folder#S`, e.g. `{"sym":"car.fill"}` or `{"emoji":"🍕"}`), plus the folder's "custom icon" flag. The colour comes from Finder's colour tags, so choosing red adds the Red tag and removes any other colour tag. If one of your Finder favourite tags has a colour's name (for example "Grey" rather than "Gray"), that exact tag is used. Your other tags are kept. Apple doesn't document this format, so a future macOS could change it. Older Macs, and copies made without extended attributes, show a plain folder.

Applying a symbol or emoji replaces any image icon, and applying an image replaces the symbol or emoji. **Remove Icon** removes either kind but leaves tags alone, so a colour tag keeps colouring the folder until you remove that tag in Finder.

Selecting an icon previews it on the folder at the top of the window. Double-click an icon, or select it and press Return, to apply it.

The **settings** menu (the cog, bottom left) also lets you choose a different icon library folder, show the library in Finder, or open the About panel. The window reopens on the tab you used last. **Remove Icon** restores the standard folder look. **Choose File…** lets you use any image. You can select several folders at once.

![Folder Icon Picker: Apple Intelligence ideas, your icon library and macOSicons results](docs/screenshot.png)

## Requirements

- macOS 13 or later; developed and tested on macOS 27 (Apple Intelligence ideas need macOS 26+ with Apple Intelligence turned on; without it the picker still works)
- Xcode Command Line Tools: `xcode-select --install`
- Optional: a free [macOSicons](https://macosicons.com) account and API key, for online search
- An `iCloud Drive/Mac Icons` folder for your icon library (it's created when you first download an icon)

## Install

### With Homebrew

```bash
brew install steve-hodgkiss/tap/folder-icon-picker
folder-icon-picker setup
```

`setup` links the app into `~/Applications` and adds the Quick Action to Finder. Run it once; `brew upgrade` keeps the app up to date. To remove everything, run `folder-icon-picker unsetup`, then `brew uninstall folder-icon-picker`.

### From source

```bash
git clone https://github.com/steve-hodgkiss/folder-icon-picker.git
cd folder-icon-picker
./install.sh
```

Either way, this builds `~/Applications/Folder Icon Picker.app` and installs the **Set Folder Icon…** Quick Action into `~/Library/Services`. No admin password is needed. The app is built on your own Mac, so macOS doesn't block it as an unknown download.

If the Quick Action doesn't show up, relaunch Finder (Option-right-click Finder in the Dock → Relaunch). You can also tick it in Finder under right-click → **Quick Actions → Customise…**.

To update a source install, run `git pull && ./install.sh`.

### macOSicons API key

The first time you search, click the **settings** button (the cog, bottom left), choose **macOSicons API Key…** and paste your key. You get one from your account settings at macosicons.com. It's stored in your login Keychain and only sent to `api.macosicons.com`.

**Keychain prompt after updates:** the app is signed locally, so each rebuild looks like a new app to the Keychain. macOS may then ask for your **login keychain password**, which is your Mac login password, to let it read the saved key. Click **Always Allow**. To avoid the prompt entirely, click **Deny**, then **settings → macOSicons API Key… → Remove Saved Key**, and paste the key again.

## Command line

```bash
folder-icon-picker <folder>...                   # open the picker
folder-icon-picker --apply <image> <folder>...   # set without the window
folder-icon-picker --symbol car.fill [--colour red] <folder>...   # SF Symbol on the folder
folder-icon-picker --emoji 🍕 [--colour green] <folder>...        # emoji on the folder
folder-icon-picker --remove <folder>...          # restore default icon
folder-icon-picker --suggest <folder> [search]   # print Apple Intelligence ideas, symbols and emoji
```

From a source checkout, run it as `./folder-icon-picker`.

## Security

- **Runs with your normal rights.** There's no admin helper, no root access and no permanent background process.
- **Your API key** is kept in the Keychain and sent only to `api.macosicons.com` over https. It can't follow a redirect to another site.
- **Web addresses from the API are checked.** Only public https addresses are fetched. Local-network names, IP addresses, odd ports and embedded credentials are refused. Redirects are checked the same way.
- **No cookies or cache are kept.** Network requests have timeouts.
- **Download sizes are capped:** search results 2 MB, thumbnails 3 MB, icons 25 MB.
- **Images are checked before use.** Each image is identified by its first bytes and must decode with sensible dimensions (at most 4096 px). Anything else is discarded, never saved.
- **Saved files stay in your library folder.** Names from the internet are cleaned up. Files are written only inside that folder (a chosen folder is checked like any target folder: no system locations or app bundles), never overwrite an existing file and never follow links.
- **Only real folders are accepted.** App bundles and other packages, system locations and relative paths are refused.
- **Apple Intelligence output** is filtered to short plain words and only ever used as search text. Symbol names it suggests are checked against the system, emoji must be a single real emoji, and library picks must match real file names.
- **Symbol, emoji and colour settings** are written as fixed JSON and tag data, never with text taken straight from the model or the web. Previews are drawn from scratch folders in the app's own temporary folder, which is removed when the app quits.
- **The app is built with the hardened runtime**, which blocks code injection.

## Uninstall

```bash
folder-icon-picker unsetup          # or ./folder-icon-picker unsetup from the source folder
brew uninstall folder-icon-picker   # Homebrew installs only
security delete-generic-password -s FolderIconPicker -a macosicons-api-key   # saved API key
```

## Licence

MIT – see [LICENSE](LICENSE). Not affiliated with macOSicons.com or Apple.
