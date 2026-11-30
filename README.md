# Shelfie

A tiny Yoink-style drag & drop shelf for macOS, written in Swift (AppKit).

- Start dragging a file anywhere — a shelf pops up at the right edge of the screen.
- Drop files on it, switch apps or spaces at your own pace, then drag them out wherever they belong.
- Dropping several files at once makes a **stack**: one card with a count badge that drags out as one unit. Each new drop becomes its own stack.
- Drag the header ("3 items") to move everything at once. Right-click a stack to split it into separate files.
- Stays on top on every desktop, including full-screen apps.
- Items are references to the original files (nothing is copied) and survive restarts.
- Double-click opens a file (or shows a stack in Finder); right-click for Open / Show in Finder / Copy Path / Split / Remove.
- **⌥⌘Y** shows or hides the shelf. Menu bar icon: clear shelf, open at login, quit.

## Build & install

```bash
./build.sh
```

Builds a release binary, wraps it in `Shelfie.app`, installs it to `/Applications` and launches it.
Requires macOS 13+ and Xcode (or the Command Line Tools).
