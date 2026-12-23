# The website

A page that introduces the new LocalGallery, and its privacy page. It's plain HTML and CSS, without a build step, scripts or anything loaded from other websites. A push to `main` that changes it publishes it at <https://j23n.github.io/localgallery/>, through `.github/workflows/pages.yml`.

To look at it, run this in the repository's folder and open <http://localhost:8000>:

```sh
python3 -m http.server --directory site
```

## Keep it true

- The page says what the app does today. When something under "Not in it yet" ships, change that list, "Before you add photos" and the privacy page.
- The page is about encrypted sync through a service people choose, and about getting files back out. Where the app can't do that yet, the page says so: under the headline, in "Sync" and "Export", and under "Not in it yet". Change all of them together.
- The pictures of the app are drawings of the design. When screenshots replace them, keep the file names and sizes, and drop the note under the first ones.
- The photos and people are drawn too. Don't use real ones.

`fonts/` holds Schibsted Grotesk, under the SIL Open Font License in `fonts/OFL.txt`.
