# Theme brief: DiskLens (macOS)

You are a senior macOS product designer and SwiftUI engineer. Design a new modern, minimal
theme for the app described below, in a light and a dark version. This is a **reskin**: keep
every screen, feature, label and flow. Do not invent features.

## 1. The app

DiskLens is a native macOS 14+ app (Swift 6, SwiftUI). It shows the whole disk as a zoomable
treemap, where each folder is a box sized by the space it uses. It then helps developers
remove junk such as Xcode DerivedData, `node_modules`, Gradle caches, simulators and Docker
data. It also uninstalls apps with their leftover files.

- **Users:** developers, especially mobile developers, with full disks.
- **Feeling wanted:** calm, precise, trustworthy, a little playful. Cleaning is permanent, so
  destructive actions must always look serious and unmistakable.
- **Today:** default macOS styling, fixed saturated box colours with white text, follows the
  system light/dark setting. It works but has no identity.

## 2. Theme direction

### Light: "Porcelain Doll"

Inspired by Chinese porcelain dolls: glazed white, blush cheeks, peony pink, a touch of
lacquer red. Soft and airy, with pastel boxes and **dark plum text on them**. Elegant, not
childish. No literal dolls, faces, lanterns, dragons or patterns.

### Dark: "Midnight Violet"

Near-black blue background, vibrant purple as the main accent, electric blue as the second.
Deep, saturated boxes with white text. Glow only on hover and selection. Not a neon
cyberpunk look.

### Seed palette

A starting point you may refine. Text pairs here already meet 4.5:1 contrast.

| Token | Light | Dark |
| --- | --- | --- |
| background | `#FFF7F8` | `#0A0A14` |
| surface (cards, sheets) | `#FFFFFF` | `#12122A` |
| surfaceRaised (sidebar, tiles) | `#FCE8ED` | `#1B1B3A` |
| textPrimary | `#3B1F2B` | `#F2EFFF` |
| textSecondary | `#7A5463` | `#A9A3CC` |
| accent fill (white text on it) | `#C2255C` | `#7C3AED` |
| accent text and icons | `#C2255C` | `#A78BFA` |
| danger text | `#B3261E` | `#FF6B8A` |

Treemap category fills. Label colour is `#3B1F2B` in light and `#FFFFFF` in dark.

| Category | Meaning | Light | Dark |
| --- | --- | --- | --- |
| node | Node / JS | `#A8D5BA` | `#0F7A55` |
| apple | Xcode / iOS | `#A9C8EE` | `#2563EB` |
| android | Android / Gradle | `#9FD8D2` | `#0E7490` |
| rust | Rust / Dart / Go | `#F6B99A` | `#B4481E` |
| otherDev | Other dev | `#CDB7EC` | `#7C3AED` |
| media | Media | `#F59BB8` | `#BE2D83` |
| apps | Apps | `#B9B8F2` | `#4F46E5` |
| system | System & other | `#D3C5CB` | `#3F4260` |
| folder | Folder (most common) | `#F3CBD6` | `#343A78` |
| file | Files | `#E6DADF` | `#4A4F73` |

Known weak spots to improve: `otherDev` and `apps` are close to each other, dark `otherDev`
equals the accent fill, and light `accent` is close to `danger`.

## 3. Window structure

One main window, 1280 x 800 by default, 900 x 560 minimum, plus a menu bar item and Settings.

- **Sidebar** (220 to 280 pt): seven tabs with SF Symbols: Apps, Files, Developer, Projects,
  Mobile, Quarantine, Growth. The selected row has an accent tint. On the Files tab only, a
  "Folders" list follows, with a colour swatch, name and right-aligned size per row.
- **Toolbar:** Back button on the left, Refresh on the right.
- **Message bar** (bottom, appears after actions): result text, optional "Grant Permission…",
  "Undo…" and a close button.

## 4. Screens

### Apps (opens first)
Two resizable panes.
- **Left:** title with app count and total size, Size/Name segmented control, search field,
  then a grid of app tiles grouped under "User" and "Applications" with count pills. A tile is
  a 48 pt app icon, name, size and a thin gradient bar for relative size. States: normal,
  hover, selected.
- **Right, nothing selected:** disk card with drive icon, name, percent full, available and
  purgeable space, and a usage bar.
- **Right, app selected:** 64 pt icon, name, version, path and size; a checklist of related
  files with sizes; "X GB will be freed"; and a red "Uninstall Completely…" button.
- Loading and empty states.

### Files (the signature screen)
- Optional warning banner: "458 folders need Full Disk Access to be sized", with two buttons.
- Breadcrumb bar (`Macintosh HD › Users › …`) with the current size on the right.
- The **treemap** fills the rest. Under it, a legend of nine categories and a status text.

Treemap box anatomy and states:
- Name (12 pt semibold) and size (11 pt) at top left. Small boxes use one line; tiny ones have
  no text.
- 2 pt gaps, 6 pt corners, subtle fill gradient.
- Faint outlines inside each folder preview its biggest children.
- **Cleanable:** 2 pt outline (now yellow) plus a badge pill at top right.
- **Hovered:** 2 pt outline (now white). It must also be visible on light pastel boxes.
- **Scanning:** a soft moving shimmer, and sizes shown as "≥ 1.8 GB".
- **Restricted:** muted fill, dashed outline, "unknown size".
- **"N smaller items":** neutral grey box.
- **Tooltip** (300 pt card): name, path, size, item count, modified date, last commit, and
  whether it is cleanable.
- Clicking a folder zooms into it over 0.25 s.

### Developer
Heading with subtitle, List/Boxes switch, and a large "reclaimable" total. Boxes mode is a
treemap of projects (orange today) and tool caches. List mode has expandable rows with an icon,
name, safety badge, note, size, "Clean All" and a trash button per item.

### Projects
List/Boxes switch and an "Untouched for 30+ days" checkbox. A treemap, or a table with Project,
Reclaimable and Last worked on. Footer total and "Clean Selected…".

### Mobile
Android emulators, system images, NDKs and iOS simulator runtimes as boxes or grouped rows.
Rows show a safety badge, "In use by …" in a warning colour, size and "Remove…". A small "PRO"
pill appears when the trial has ended.

### Quarantine
Boxes, or rows with name, original path, date, size, an optional reinstall button and "Restore".
"Empty Now" is destructive. Empty state: "Nothing in quarantine."

### Growth
Line chart (Swift Charts) of Used and Free GB over time. Empty state when there is little data.

### Sheets, dialogs and small surfaces
- **Clean sheet** (560 x 440): title, orange "Xcode is running" warnings with a Quit button, a
  list of items with badge, size, path and "Deleted permanently. Cannot be restored.", then the
  total, Cancel and "Clean 12 GB".
- **Smaller items sheet** (460 x 420): plain list of names and sizes.
- **Loader:** a rounded square like the app icon, with a white ring and rotating wedge on a
  blue gradient.
- **Settings:** License and Background tabs, plain forms.
- **Menu bar menu, alerts and confirmation dialogs** are drawn by macOS. Do not restyle them.

## 5. Meanings colour must carry

- **Safety badges:** SAFE (green today), REBUILDABLE (blue), CAUTION (orange). White bold 9 pt
  capitals on a pill.
- **Cleanable outline**, **hover outline** and **selected state** must differ from each other.
- **Warning** and **destructive** must differ from the accent, above all in the pink theme.
- Never rely on colour alone; keep the text or icon next to it.

## 6. Hard constraints

- macOS 14 SwiftUI only. System font (SF Pro) and SF Symbols. No packages, custom fonts, image
  assets or macOS 15+ APIs.
- Follow the system light/dark setting. No theme switcher.
- The treemap is **one SwiftUI `Canvas`** drawing up to 5,000 boxes at 60 fps. Use flat fills or
  a simple two-stop gradient per box. No per-box blur, shadow or material.
- Keep native controls, keyboard use, VoiceOver and the standard window buttons.
- Text contrast at least 4.5:1; outlines and icons at least 3:1 against what is next to them.
- Neighbouring categories must stay distinguishable for colour-blind users.
- Respect Reduce Motion and Increase Contrast.
- Swift 6 strict concurrency: shared values must be `Sendable` or main-actor isolated.

## 7. What to deliver

In this order:

1. **Concept:** at most five sentences per theme.
2. **Token table:** name, light hex, dark hex, where it is used. Cover backgrounds, text,
   borders, accent, all ten categories, box label, preview outline, shimmer, the hover,
   cleanable and restricted outlines, merged box, three safety badges, warning, danger, success,
   app-tile bar gradient, loader gradient and both chart lines. Add spacing, corner radius and
   type scales.
3. **Contrast table:** the ratio for every text and background pair, in both themes.
4. **HTML preview:** one self-contained file with no external resources, showing Files, Apps,
   Developer (list mode) and the Clean sheet in both themes, using realistic data and every
   treemap box state.
5. **`Theme.swift`:** one complete file that compiles, holding all tokens as dynamic colours that
   adapt to light and dark, for example through `NSColor(name:dynamicProvider:)`. No view code.
6. **Mapping table:** current style, replacement token, screen.

Do not rewrite app logic or guess at existing source code. The developer will connect
`Theme.swift` to the views.
