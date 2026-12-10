# Phone web test page

`index.html` is one self-contained page. It uses the phone's GPS through the browser and calls the Routes API directly with a key you paste into the page. The key is stored only in that browser's local storage.

## Host it on GitHub Pages from a phone
1. Create a **public** repo, for example `easy-lane-test`. GitHub Pages on a free account needs a public repo. The page holds no key, so it's safe to publish.
2. Choose **Add file › Upload files**, pick `index.html` and commit.
3. In **Settings › Pages**, set the source to "Deploy from a branch", `main`, `/ (root)`.
4. Open `https://<username>.github.io/easy-lane-test/`. GitHub Pages addresses use the lowercase username.

## Google Cloud setup
1. Make a project and attach a billing account. The free monthly allowance still applies.
2. Enable the **Routes API** and the **Maps JavaScript API** (for the map).
3. Create an API key, then restrict it:
   - **Application:** Websites, `https://<username>.github.io/*`
   - **API:** Routes API and Maps JavaScript API only
4. Set a daily quota of about 160 Routes requests, and billing budget alerts.

## Use
1. Open **Settings**, paste the key and tap **Save key**.
2. Type the destination with its city and state, set the speed limit, and tap **Start**.
3. The map at the top shows Google's live traffic, your position, your route, the jam ahead (with when it should clear) and the suggested speed. It loads at the first Start (one map load; 10,000 a month are free). If the key isn't allowed to use the Maps JavaScript API, the map says so and the traffic advice still works. The big line below the map says what's happening and what to do. Calls used, test buttons and the log are under **Settings**.
4. If location doesn't come through within about 10 seconds, the page shows how to allow it on iPhone. A start address in Settings lets it check traffic without location (no speed advice then).
5. To test right away, under **Settings › Testing**:
   - **Check traffic now** uses one Pro call.
   - **Find the jam now** uses one Enterprise call, plus up to 6 Pro calls if it finds a jam.

Keep the screen on. The page asks to keep it awake, but Safari stops location updates when the page isn't showing.

## Editing
Edit `core.js` (logic) and `index.src.html` (page), then run `python3 build.py` to rebuild `index.html` (it writes `web/index.html` and the root `index.html` that Pages serves). Run the tests with `node --test core.test.js`.
