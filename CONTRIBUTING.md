# How to help

Thank you. This is a small, early project, and one honest scan report helps as
much as code.

## Try a scan and tell us

[Install the app](App/README.md#put-it-on-your-own-iphone), scan something, and
[open an issue](https://github.com/macrokinetic-ai/lidar-scan-to-print/issues/new)
with:

- the phone or iPad, and its iOS version
- the object: size, material, shiny or matt, plain or with a pattern
- the light, and whether you used the A4 sheet
- what the app or the Mac said (copy the report text)
- what was unclear while you were scanning
- if you printed it: one measured side, next to the size you typed

**Your pictures may show your home.** Issues are public. Do not attach the
scan pictures or a whole project folder. A photo of the object or the print
in front of a plain wall is enough. Read a log or report before you attach it,
and take out names and folder paths.

## Report a problem

Say what you did, what you expected and what happened. One problem per issue.

## Translate

All texts of the app are in two files in
[`App/ScanToPrint/Resources/`](App/ScanToPrint/Resources/). Open them in Xcode,
add your language, and add it to the project's Localizations too. Use short,
plain words: people read them while walking around an object.
`swift run selftest` fails while a text is missing. The English texts may still
change, so please open an issue before you start.

## Write code

1. For anything bigger than a small fix, open an issue first.
2. Work on a branch and keep each change small.
3. Run the checks:

   ```sh
   swift run -c release selftest   # the Swift side
   make test                       # the Blender script, needs Blender
   ```

   For the app, also build it for the Simulator, see
   [App/README.md](App/README.md).
4. Open a pull request that says what changed and how you tested it.

Rules we keep:

- **Say "not good enough" when it is not.** Never loosen a check just to make
  a scan pass. Show the measurements.
- Never invent a surface without saying so in the report.
- Nothing goes to a printer by itself, and no picture leaves the user's own
  phone and Mac.
- No scan pictures of homes or people, passwords, or Apple team ids in the
  repository.
- Say whether a number comes from made pictures or from a real scan.

## Licence of your work

By contributing you agree that your work is shared under the licence of the
part you change:

- the app, the Mac tool, translations and documents: [MIT](LICENSE)
- the Blender script and its tests, samples and demo, and `Tools/blender/`:
  [GPL-3.0-or-later](LICENSES/GPL-3.0-or-later.txt)

Only send work that you made yourself. Do not copy code from the Blender parts
or other GPL projects into the MIT parts. If something comes from elsewhere,
say from where and under which licence.
