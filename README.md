# 5eTools Native

A native SwiftUI reader for [5etools](https://github.com/5etools-mirror-3/5etools-src) data, for Mac, iPhone
and iPad, that works fully offline.

This is an unofficial personal project. It is not affiliated with 5etools or Wizards of the Coast. **This
repository contains only the app's code.** It includes no game content: the app reads the JSON data from a
5etools clone that you supply at build time, and can update that data, and optionally download images,
from a 5etools GitHub mirror.

## Features
- Spells, bestiary stat blocks, classes and subclasses, items (including generated magic item variants),
  species, feats, backgrounds, rules, vehicles, decks, tables, recipes and the other 5etools categories.
- A reader for every book and adventure, plus the Quick Reference.
- One search across everything, filters on every list (saved between launches), and favourites.
- Links between entries open in sheets, the way they do on the site.
- Optional image download (tokens, creature art, book art) with a full-screen, zoomable viewer.
- In-app content updates: downloads only the data files that changed since the build.
- A setting to switch to another GitHub mirror if the default one becomes unavailable.

See [Native/README.md](Native/README.md) for details, the code layout and testing launch arguments.

## Releases
[Releases](https://github.com/Sausagerolls/5etools-native/releases) contain code-only builds: a notarised Mac
app and an iOS `.ipa`. They include no game content. On first launch the app downloads the 5etools data
(about 120 MB) from the GitHub mirror set in Settings > Sources; after that it works offline.

The `.ipa` is signed for the author's own devices. To install it on yours, sideload it with
[AltStore](https://altstore.io) or [SideStore](https://sidestore.io), which re-sign it with your Apple ID.

## Building
Requirements: Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
git clone --depth 1 https://github.com/5etools-mirror-3/5etools-src.git 5etools-src
cd Native
xcodegen generate
open 5etoolsNative.xcodeproj
```

Before building, set `DEVELOPMENT_TEAM` and the bundle identifier in `Native/project.yml` to your own.
A build step copies `5etools-src/data` into the app. To build a code-only app like the releases, pass
`BUNDLE_DATA=NO` to `xcodebuild`.

`./update.sh` pulls new 5etools data, rebuilds the app, and installs it on every connected iPhone or iPad.

## Layout
- `Native/`: the app (SwiftUI, one multiplatform target).
- `Shared/`: content updater, GitHub client, image download and mirror settings.
- `Archive/WebApp/`: an earlier version that wrapped the 5etools website in a web view. It is no longer used.
