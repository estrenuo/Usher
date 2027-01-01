# Usher

A native Mac app that watches the folders you choose and puts every file where
it belongs, by your own rules. In the spirit of Hazel and of the "Sift" sample
artifact by Felix Rieseberg.

**Status:** in development. [docs/STORIES.md](docs/STORIES.md) shows what works
and what does not yet. Claude support is milestone 2 and is not built yet.

- **See it first.** A rule shows what it would do before you turn it on.
- **Undo everything.** Every move, name and tag is logged and can be undone.
- **Never overwrites, never deletes.** A name that is taken gets a number, and
  the Trash is the furthest a file can go.

## Build it yourself

Needs macOS 26 and Xcode 26 or later. There is no ready-made download.

```bash
git clone https://github.com/estrenuo/Usher.git
cd Usher
./build.sh --open
```

This installs `~/Applications/Usher.app`. It is not sandboxed, because it has to
reach the folders you point it at. macOS asks for access to Downloads, Desktop
and Documents the first time.

## How Claude will be used

Usher will run your own installed and signed-in `claude` command, and will never
see or store a login. What a file may share is set per folder, and the default
is its name and metadata only.

## License

[MIT](LICENSE). Made with [BAMA](https://github.com/estrenuo/bama). Not
affiliated with Anthropic or Noodlesoft.
