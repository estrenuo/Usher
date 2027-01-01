# Usher

A native Mac app that watches the folders you choose and puts every file where
it belongs, by your own rules. In the spirit of Hazel and of the "Sift" sample
artifact by Felix Rieseberg.

**Status:** in development. [docs/STORIES.md](docs/STORIES.md) shows what works
and what does not yet.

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

## How Claude is used

Claude is optional. Rules that do not ask for it work without it.

- **Only when a rule asks.** "Claude says yes to: an invoice", or a name with
  `{sender}`, `{document date}` or `{subject}`. It can also turn a sentence into
  a rule, which stays off until you have seen the preview.
- **Your own Claude Code.** Usher runs the `claude` command that you installed
  and signed in to, and never sees or stores a login. What it asks counts toward
  the limits of your plan. Usher is meant for your own use on your own Mac;
  [Anthropic's terms](https://code.claude.com/docs/en/legal-and-compliance)
  apply to how you use your plan.
- **You choose what it sees, per folder.** Nothing, the name and details (the
  default), or the text as well. Text in scans and screenshots is recognized on
  your Mac.
- **It only fills in a form.** Claude gets no tools. Text in a file cannot make
  it do anything else. When it is not sure, the file stays put and you decide.
- **A daily maximum** keeps your plan free for other work. Files over it wait.

## License

[MIT](LICENSE). Made with [BAMA](https://github.com/estrenuo/bama). Not
affiliated with Anthropic or Noodlesoft.
