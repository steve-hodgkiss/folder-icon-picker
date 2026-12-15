# Folder Icon Picker

Right-click a folder in Finder → **Quick Actions → Set Folder Icon…** and pick an icon. You can choose from:

- **Your Library:** the icons in *iCloud Drive/Mac Icons*, matched by file name.
- **macOSicons:** a live search of macosicons.com. Any icon you pick is saved into *Mac Icons*, so your library grows.
- **Ideas:** Apple Intelligence (on-device) reads the folder name and suggests search terms. Click one to search for it.

Double-click an icon, or select it and press Return, to apply it. **Remove Icon** restores the standard folder look. **Choose File…** lets you use any image. You can select several folders at once.

![Folder Icon Picker: Apple Intelligence ideas, your icon library and macOSicons results](docs/screenshot.png)

## Requirements

- macOS 13 or later; developed and tested on macOS 27 (Apple Intelligence ideas need macOS 26+ with Apple Intelligence turned on; without it the picker still works)
- Xcode Command Line Tools: `xcode-select --install`
- Optional: a free [macOSicons](https://macosicons.com) account and API key, for online search
- An `iCloud Drive/Mac Icons` folder for your icon library (it's created when you first download an icon)

## Install

```bash
git clone https://github.com/steve-hodgkiss/folder-icon-picker.git
cd folder-icon-picker
./install.sh
```

This builds `~/Applications/Folder Icon Picker.app` and installs the **Set Folder Icon…** Quick Action into `~/Library/Services`. No admin password is needed. The app is built on your own Mac, so macOS doesn't block it as an unknown download.

If the Quick Action doesn't show up, relaunch Finder (Option-right-click Finder in the Dock → Relaunch). You can also tick it in Finder under right-click → **Quick Actions → Customise…**.

To update, run `git pull && ./install.sh`.

### macOSicons API key

The first time you search, click **API Key** and paste your key. You get one from your account settings at macosicons.com. It's stored in your login Keychain and only sent to `api.macosicons.com`.

**Keychain prompt after updates:** the app is signed locally, so each rebuild looks like a new app to the Keychain. macOS may then ask for your **login keychain password**, which is your Mac login password, to let it read the saved key. Click **Always Allow**. To avoid the prompt entirely, click **Deny**, then **API Key → Remove Saved Key**, and paste the key again.

## Command line

```bash
FolderIconPicker --apply <image> <folder>...   # set without the window
FolderIconPicker --remove <folder>...          # restore default icon
FolderIconPicker --suggest <folder>            # print Apple Intelligence ideas
```

(Binary: `~/Applications/Folder Icon Picker.app/Contents/MacOS/FolderIconPicker`)

## Security

- **Runs with your normal rights.** There's no admin helper, no root access and no permanent background process.
- **Your API key** is kept in the Keychain and sent only to `api.macosicons.com` over https. It can't follow a redirect to another site.
- **Web addresses from the API are checked.** Only public https addresses are fetched. Local-network names, IP addresses, odd ports and embedded credentials are refused. Redirects are checked the same way.
- **No cookies or cache are kept.** Network requests have timeouts.
- **Download sizes are capped:** search results 2 MB, thumbnails 3 MB, icons 25 MB.
- **Images are checked before use.** Each image is identified by its first bytes and must decode with sensible dimensions (at most 4096 px). Anything else is discarded, never saved.
- **Saved files stay in Mac Icons.** Names from the internet are cleaned up. Files are written only inside *Mac Icons*, never overwrite an existing file and never follow links.
- **Only real folders are accepted.** App bundles and other packages, system locations and relative paths are refused.
- **Apple Intelligence output** is filtered to short plain words and only ever used as search text.
- **The app is built with the hardened runtime**, which blocks code injection.

## Uninstall

```bash
rm -rf ~/Applications/"Folder Icon Picker.app" ~/Library/Services/"Set Folder Icon.workflow"
security delete-generic-password -s FolderIconPicker -a macosicons-api-key   # saved API key
```

## Licence

MIT – see [LICENSE](LICENSE). Not affiliated with macOSicons.com or Apple.
