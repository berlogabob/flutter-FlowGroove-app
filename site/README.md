# FlowGroove Hugo Site

**Last Updated:** April 24, 2026

This directory contains the Hugo landing-page source for FlowGroove.

## Purpose

- marketing landing page
- FAQ, privacy, and terms pages
- blog content
- GitHub Pages preview root
- production root site for FTP deployment

## Structure

```text
site/
├── content/      # pages, blog posts, FAQ, legal pages
├── layouts/      # templates, partials, shortcodes
├── static/       # static assets
├── assets/       # site CSS assets
├── data/         # structured site data
├── themes/       # PaperMod theme
└── hugo.toml     # Hugo configuration
```

## Local Development

Recommended:

```bash
make -f Makefile.hugo serve
```

Direct Hugo usage also works:

```bash
cd site
hugo server -D
```

## GitHub Pages Preview

GitHub Pages shows the Flutter app only (`make deploy-pages`). Look at this site locally.
`make -f Makefile.hugo deploy-all` is not a working preview: it copies the app to `docs/app/`, which git ignores, so the pushed preview has no new app.

## Production Deploy

Production deploy is driven from the repo root:

```bash
make deploy-stable
```

Result:

- `site/public/` -> `flowgroove.app/`
- `build/web/` -> `app.flowgroove.app` (Firebase Hosting)

## Important Note

Do not treat `make deploy-test` as the normal site deploy path. That command performs a Flutter-only publish and overwrites `docs/` root output.

## Related Docs

- [README.md](~/Documents/GitHub/flutter_repsync_app/README.md)
- [ARCHITECTURE.md](~/Documents/GitHub/flutter_repsync_app/ARCHITECTURE.md)
- [DEPLOYMENT_GUIDE.md](~/Documents/GitHub/flutter_repsync_app/DEPLOYMENT_GUIDE.md)
- [docs/project-audit-2026-04-24.md](~/Documents/GitHub/flutter_repsync_app/docs/project-audit-2026-04-24.md)
