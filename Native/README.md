# 5eTools (native SwiftUI app)

A native SwiftUI version of 5etools for Mac, iPhone and iPad. It reads the JSON in `../5etools-src/data`,
which is copied into the app at build time. It needs no web view and no network.

Open `5etoolsNative.xcodeproj`, or regenerate it with `xcodegen generate` after adding files or editing `project.yml`.

## Done
- Three-column layout: category sidebar, list with search, detail page. It collapses to a stack on iPhone.
- **Search**: one search across spells, creatures, classes and every other category.
- **Filters** on every list (funnel button): source on all of them, plus per-list ones such as spell level,
  school, class and components; creature CR, type, size, alignment and environment; item rarity, type,
  attunement and property. Values within a filter are OR'd; different filters are AND'd. Choices are saved
  between launches (`Sources/Core/Filters.swift`).
- **Pictures**: tap any picture (token, creature art, item or species art) to open it full screen. Pinch or
  double-tap to zoom, drag to pan, swipe down or tap the close button to dismiss.
- **Favourites**: the star on any detail page adds it to the Favourites section (`Sources/Core/Favorites.swift`).
- **Books and adventures**: a chapter-by-chapter reader for every book and adventure, plus the Quick
  Reference. It remembers the last chapter read in each book. Book, adventure and quick-reference links in
  any text open the right chapter and scroll to the heading (`Sources/Books/Books.swift`).
- **Magic item variants**: the generic variants in magicvariants.json ("+1 Weapon") and every specific item
  made from them ("+1 Longsword"), built the same way as the site (`Sources/Browse/MagicVariants.swift`).
- **Spells**: full spell text, class lists.
- **Bestiary**: every creature with full stat blocks. This includes spellcasting, legendary actions, and lair
  actions and regional effects from legendary groups. Filters for CR and type.
- **Classes**: proficiencies, the level 1–20 progression table, features by level, and a subclass picker that
  inserts subclass features at the right levels.
- **Simple categories**, each shown as a name plus its text: Items, Species, Feats, Backgrounds, Options &
  Features, Conditions & Diseases, Actions, Rules Glossary, Languages, Deities, Objects, Vehicles, Traps &
  Hazards, Supernatural Gifts, Skills & Senses, Weapon Properties & Masteries, Bastions, Character Options,
  Cults & Boons, Psionics, Decks & Cards, Tables and Recipes. Kinds whose text is not in `entries` (tables,
  cards, recipes, psionic modes, cults, bastion facilities) are handled in `Sources/Browse/ExtraDetail.swift`.
- **Item and species details**: type, cost, weight, damage, properties and mastery for items (base weapons
  also show their property rules); creature type, size, speed and ability scores for species.
- **Content updates** (Settings, or the gear on iPhone/iPad): see below.
- **Links**: tapping a spell, creature, class, item, condition, rule (and so on) opens it in a sheet. Links inside
  that sheet open further sheets.

Records without text of their own now show: resolved `_copy` records (species, backgrounds, items),
subspecies merged into their species ("Elf (High)"), fluff text and pictures from `fluff-*.json`, header
fields for languages, deities and objects, object attacks (Ballista, Cannon), a Vehicles section with
weapons, stations and their actions (`Sources/Browse/VehicleView.swift`), embedded stat blocks shown as links, creature lore and artwork under the stat block ("About"), and the item type's description for treasure items.

## How the code is organised
- `Sources/Core/JSON.swift`: loose JSON value type and the bundled data loader.
- `Sources/Core/TagText.swift`: inline tags like `{@spell ...}`, `{@damage ...}` and `{@atkr m}`.
- `Sources/Core/EntryView.swift`: block entries (paragraphs, lists, tables, insets, quotes).
- `Sources/Core/CopyResolver.swift`: a port of the site's `_copy` / `_mod` inheritance. About 25% of creatures
  and many subclasses copy another entry and then edit it. Spell-list edits and creature templates are not
  supported yet.
- `Sources/Core/LinkRouter.swift`: turns tapped links into sheets.
- `Sources/Spells`, `Sources/Bestiary`, `Sources/Classes`, `Sources/Browse`, `Sources/Search`: one folder per feature.

## Not done yet
- The DM screen, encounter builder, loot generator and other site tools.
- Species `_versions` (for example dragonborn colours).
- Homebrew.

## Content updates
The updater lives in `../Shared/ContentUpdater.swift` (the archived web-view app used it too).
- At build time, `../Shared/make-manifest.py` writes `content-manifest.json`: the 5etools commit plus the
  git hash of every file.
- When online, the app asks GitHub for the latest commit's file list (one API call). It then downloads only
  the files whose hash changed and checks each download against its hash.
- Downloads go to Application Support/5etools-content and are used in place of the built-in files.
  "Reset to built-in content" deletes them.
- Automatic checks run when the app opens, at most once a day. When offline they fail quietly.

## Images
Settings > Images lists the image repo's folders in groups (creature tokens, creature art, items, books,
adventures and so on), with rough sizes. "Choose essentials" picks about 1 GB; everything is about 7 GB.
- Files go to Application Support/5etools-img, keeping the repo's layout. Each file is checked against its git hash.
- A record of finished files is saved every 100 files, so a paused or interrupted download carries on where it stopped.
- Running the download again fetches only new or changed images.
- The web-view app serves `img/...` requests from that folder. The native app shows creature tokens in stat
  blocks and pictures inside entries.

## Sources (other mirrors)
Settings > Sources holds the content repo and the image repo, each written as owner/name.
- "Test & use" checks that a repo exists and saves it, together with its default branch.
- "Find" searches GitHub for other copies, most starred first.
- An optional GitHub token, stored in the Keychain, raises GitHub's limit from 60 to 5,000 requests an hour.
- `../Shared/GitHub.swift` holds the GitHub client used by both the updater and the image download.

## Testing launch arguments
- `-imageGroups spells,rules -downloadImages YES` chooses image groups and starts their download.
- `-showSettings YES` opens Settings at launch.
- `-category bestiary -select "Adult Red Dragon"` opens a category and an entry.
- `-category classes -select Wizard -subclass Evoker` also chooses a subclass.
- `-category search -search dragon` runs a search.
- `-selfTest YES` loads every section and book, writes counts to Application Support/selftest.txt, and quits
  (Mac).
- `-fullScreenImage YES` opens the first image shown in the full-screen viewer.
- `-showFilters YES` opens the filter panel of the list shown.
- `-openLink "fivetools:condition/Prone|XPHB"` opens a link sheet.
