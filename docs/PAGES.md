# Arche presentation website

The site follows the same static architecture as Inkora: reviewed HTML pages,
local assets and no runtime translation, analytics, remote font or image request.
It uses Arche's blue and neon cyan identity and the bundled Inter font. All product images
show actual Flutter screens rendered with a fictional account and sample files.

## Languages and editing

The site supports the same seven languages as the app: English, French, German,
Spanish, Italian, Dutch and Portuguese (Portugal). English is at the root; the
other languages have real `fr/index.html`, `de/index.html`, etc. files. Language
selection follows ordinary links, without redirects, runtime requests or server
rewrites. Metadata, accessible labels, canonical URLs and hreflang links are
localized too.

Edit `docs/site-template.html`, the matching 36-key dictionaries in
`docs/locales/`, `docs/styles.css` and `docs/site.js`. After changing the template
or copy, regenerate and check every committed page:

```bash
python3 scripts/build_site.py --generate
python3 scripts/build_site.py --check
```

Do not edit generated `docs/index.html` or `docs/{locale}/index.html` directly.
The canonical prefix is `https://simon-verbois.github.io/arche/`; ordinary
navigation and assets remain relative so project hosting keeps that prefix.

## Preview locally

From the repository root, with Python 3.12 or later:

```bash
python3 scripts/build_site.py
python3 -m http.server 4173 --bind 127.0.0.1 --directory build/site
```

Open http://127.0.0.1:4173/ for English or `/fr/` for French. The builder checks
all seven routes, local assets, fragments and containment. It rejects
root-relative paths and produces a standalone `build/site` directory with
`.nojekyll`. Use `--output` with a fresh directory for another build.

## GitHub Pages setup

For **Deploy from a branch**, select the default branch and **/docs** in
**Settings → Pages → Build and deployment**. Every localized page and its assets
are already inside `docs/`, including `docs/fr/index.html` and `.nojekyll`.
Commit regenerated pages together with their sources.

Alternatively, select **GitHub Actions** and manually run **Arche presentation
site** on the default branch. The workflow checks generation before building and
deploying the same seven-language artifact. Choose one publishing source; the
builder never changes remote settings.

## Product claims and privacy

Release links remain generic. Android is available; native iOS validation remains
pending. Arche connects directly to each user's OpenCloud instance and provides
neither files nor a hosted OpenCloud server. Never add credentials, personal
server addresses or personal documents. Keep fictional illustration data and the
note that screenshots are English while the app and site support seven languages.
The bundled Inter font and its OFL license remain local.

Run `flutter test scripts/product_screenshots_test.dart --update-goldens` to
regenerate the five PNGs in `docs/illustrations/`. The screenshot suite uses a
390 × 844 dp viewport, bundled fonts, a temporary account directory and a
local OpenCloud fixture. The README and all site languages use the same PNGs.
