# linksy

A CLI clone of [linksy.sh](https://linksy.sh) — the URL pattern designer — written in Zig.

Design URL route patterns with live syntax highlighting right in your terminal. Save routes, reorder them, copy them as a prompt to your clipboard, or pipe them into your AI workflow.

## Install

### One-liner (downloads a prebuilt binary)

```sh
curl -fsSL https://raw.githubusercontent.com/flaxodotdev/linksy/main/install.sh | sh
```

### Build from source (requires [Zig](https://ziglang.org) 0.16+)

```sh
git clone https://github.com/flaxodotdev/linksy.git
cd linksy
zig build -Doptimize=ReleaseSafe
cp zig-out/bin/linksy ~/.local/bin/   # or anywhere on your PATH
```

## Usage

```
linksy                  interactive TUI (default)
linksy add <pattern>    save a URL pattern
linksy list             list saved patterns (colorized)
linksy copy             copy all routes as a prompt to clipboard
linksy clear            remove all saved routes
linksy help             show this help
```

### TUI keys

| Key | Action |
|-----|--------|
| Type + Enter | Save a new route |
| ↑ / ↓ | Browse saved routes (loads into input) |
| Shift+↑ / Shift+↓ | Reorder the highlighted route |
| x / Delete | Delete the highlighted route |
| c | Copy all routes as a prompt to clipboard |
| Escape | Cancel browsing, restore input |
| q / Ctrl-C | Quit |

## Pattern syntax (live syntax highlighting in the TUI)

```
/api/users              static segments       (normal)
/u/:id                  named param           (magenta)
/u/[id]                 bracket param         (magenta)
/u/[...slug]            catch-all             (blue)
/u/*rest                wildcard catch-all    (blue)
/s?q=hi&lang=en         query params          (amber)
/x#section              fragment              (dim)
```

Routes are stored in `~/.config/linksy/routes.json`.

## Build for all platforms

```sh
./build-all.sh
```

Produces static binaries for `aarch64-macos`, `x86_64-macos`, `aarch64-linux`, and `x86_64-linux` in `dist/`.

## License

MIT
