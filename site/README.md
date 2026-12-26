# The website

A page that introduces LocalGallery, and its privacy page. It's plain HTML and CSS, without a build step, scripts or anything loaded from other websites. A push to `main` that changes it publishes it at <https://j23n.github.io/localgallery/>, through `.github/workflows/pages.yml`.

To look at it, run this in the repository's folder and open <http://localhost:8000>:

```sh
python3 -m http.server --directory site
```

## Keep it true

- The page says what the app does today. When something under "Not finished yet" ships, change that list, "Before you add photos" and the privacy page.
- The page is about encrypted sync through iCloud, and about getting files back out. Sync through iCloud isn't tested on real devices yet, and the page says so under the headline, in "Sync" and under "Not finished yet". Change all of them together. A folder and Nextcloud are named as other places in the last two of these and on the privacy page.
- The pictures of the app are screenshots of its sample library. When a screen changes, take new ones with the same names and sizes.
- The photos and people are drawn too. Don't use real ones.

`fonts/` holds Schibsted Grotesk, under the SIL Open Font License in `fonts/OFL.txt`.
