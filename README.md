# Folder Icon Picker

A quick way to change folder icons on a Mac. Right-click a folder in Finder, choose **Quick Actions → Set Folder Icon…**, and pick one.

![Folder Icon Picker](docs/screenshot.png)

## What it does

There's one search box and three tabs:

- **Library** – your own icons, kept in *iCloud Drive/Mac Icons* (you can change the folder in settings).
- **Symbols & Emoji** – an SF Symbol or emoji on a plain folder, like Finder's Customise Folder.
- **macOSicons** – searches [macosicons.com](https://macosicons.com). Anything you use is saved to your library.

**Ideas** suggests other things to search for, based on the folder name or what you've typed. It uses Apple Intelligence on your Mac.

**Smart** search finds related icons as well as exact name matches – "car" finds "BMW", for example. Switch to **Exact** if you only want name matches.

**Tag** sets a Finder colour tag. It starts on whatever tag the folder already has and only changes if you click a dot. Symbol and emoji folders take on the tag's colour.

Click an icon to preview it, then double-click or press Return to apply it. **Choose File…** lets you use any image, and **Remove Icon** puts the standard folder back. You can do several folders at once.

The cog menu has your API key, the library folder setting and About.

## Requirements

- macOS 13 or later. Ideas and Smart library search need macOS 26 with Apple Intelligence; everything else works without it.
- Xcode Command Line Tools (`xcode-select --install`)
- For online search, a free [macOSicons](https://macosicons.com) account and API key

## Install

With Homebrew:

```bash
brew install steve-hodgkiss/tap/folder-icon-picker
folder-icon-picker setup
```

`setup` adds the app to `~/Applications` and the Quick Action to Finder. You only need to run it once; `brew upgrade` handles updates.

Or from source:

```bash
git clone https://github.com/steve-hodgkiss/folder-icon-picker.git
cd folder-icon-picker
./install.sh
```

The app is built on your Mac, so there's no Gatekeeper warning, and you don't need an admin password. If the Quick Action doesn't appear, relaunch Finder (Option-right-click it in the Dock).

### API key

Open the cog menu, choose **macOSicons API Key…** and paste in the key from your macosicons.com account. It's kept in your login Keychain.

After an update, macOS may ask for your Mac login password so the app can read the key. Click **Always Allow**. This happens because the app is signed on your own Mac, so each build looks new to the Keychain.

The free plan has a monthly limit, so the app only searches online while the macOSicons tab is open, waits until you stop typing, and doesn't repeat searches.

## Command line

```bash
folder-icon-picker <folder>...                            # open the picker
folder-icon-picker --apply <image> <folder>...            # set an image
folder-icon-picker --symbol car.fill [--colour red] <folder>...
folder-icon-picker --emoji 🍕 [--colour green] <folder>...
folder-icon-picker --remove <folder>...                   # back to the standard icon
folder-icon-picker --suggest <folder> [search]            # show ideas, symbols and emoji
```

## How symbols and emoji are stored

macOS 26 keeps them in an extended attribute on the folder (`com.apple.icon.folder#S`, e.g. `{"sym":"car.fill"}`), and the colour comes from the folder's colour tag. Apple hasn't documented this, so a future macOS update could break it. Older Macs just show a plain folder.

If your tags look grey when they shouldn't, check the colours in **Finder → Settings → Tags** – iCloud resets tag colours to match them.

## Security

- No admin rights, no background process, hardened runtime.
- The API key stays in the Keychain and is only sent to `api.macosicons.com`.
- Downloads are https only, size-limited, and checked to be real images before they're saved.
- Files are only written inside your library folder, and system folders and app bundles are refused.
- Apple Intelligence suggestions are only ever used as search text, and checked against real symbol names, emoji and file names.

## Uninstall

```bash
folder-icon-picker unsetup
brew uninstall folder-icon-picker    # Homebrew only
security delete-generic-password -s FolderIconPicker -a macosicons-api-key
```

## Licence

MIT – see [LICENSE](LICENSE). Not affiliated with Apple or macOSicons.
