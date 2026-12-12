# Parlance documentation

Use FVM, Node.js 22 or newer and npm. Run `fvm flutter pub get` at the repository root first. From this directory run `npm ci`, then
`npm start` (requires Python 3). Open http://127.0.0.1:4173/.
Alternatively run `npm run build` and open `dist/index.html` directly.
The Field Notes Flutter app needs HTTP. The site build compiles it from
[the workspace example](../examples/field_notes) for the `field-notes/` subdirectory.
The static output includes its fonts, licenses, syntax highlighting and search.
It can be served under a subpath without rewriting URLs.

Edit Markdown in `pages/`. The first line is the page title and the third is
its description. Use relative Markdown links between pages. Register new
pages in the ordered groups in `build.mjs`. Build again after editing.
The `[lamp]` and `[controls]` markers embed the UI from `assets/`. The build
compiles [the Dart playground](../packages/parlance/example/lamp/playground.dart)
with the workspace's Parlance and rpc_dart. Only the overview and playground
load that script. Changes to the vocabulary require regenerating the client
with `fvm dart run build_runner build` in `packages/parlance`.

Run `npm test` with Google Chrome installed. It builds the site and exercises
each page at desktop and mobile widths, including local links, headings,
navigation, search and the lamp. To capture overview and playground screenshots,
run `PREVIEW=/tmp/parlance- npm test`.

The editable logo sources are [the symbol](assets/mark.svg) and
[the lettering](assets/wordmark.svg). The build combines them into
`dist/parlance.svg` and uses the symbol alone for the favicon.
