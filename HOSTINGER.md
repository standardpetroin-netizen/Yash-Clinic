# Deploying Yash Clinic on Hostinger

Two things must be true for the site to answer. If either is wrong, Hostinger's
edge shows **503 Service Unavailable** for every path.

## 1. Node.js app settings (hPanel)

**Websites → justdeal24x7.com → Advanced → Node.js**

| Field | Value |
| --- | --- |
| Node version | 20 or 22 |
| Application root | the repository folder (e.g. `domains/justdeal24x7.com/public_html`) |
| Application startup file | `index.js` |
| Application URL | `https://justdeal24x7.com` |

Then run **NPM install** and **Restart** in the same panel.

Both the repository root and `server/` are valid application roots:

- root: `index.js` → `server/index.js`, `npm start` → `node server/index.js`
- `server/`: `index.js`, `npm start` → `node index.js`

The server always calls `listen()` (it does not depend on `require.main`), binds
`0.0.0.0` and uses `process.env.PORT`, which is what LiteSpeed/Passenger expects.

## 2. Check the logs

**Node.js → Logs** (or `stderr.log` in the application root). A healthy start logs:

```
[yash-clinic] listening on http://0.0.0.0:PORT (pid ...)
```

If `npm install` fails on `better-sqlite3`, switch the app to Node 20 (prebuilt
binaries are published for 18/20/22 on linux-x64) and reinstall.

## Health check

```bash
curl -i https://justdeal24x7.com/api/health
```

Expect `200` and `{"ok":true,...}`. The marketing site is `/`, the web portal is
`/app/` and the waiting-room TV board is `/board`.

## Static-only hosting

If the plan cannot run Node, the marketing page still works: set the website root
to `server/public/site`. The API, web portal and TV board need Node.

## Why a Git pull alone can leave 503

A pull only rewrites files. Two things still have to happen:

1. **Dependencies** — `server/bootstrap.js` checks for `express`/`cors`/`jsonwebtoken`/`bcryptjs`
   and runs `npm install --omit=dev` itself once, so an empty `node_modules` no longer
   crashes the app. The log shows `[yash-clinic] dependencies ready`.
2. **Restart** — the app process must be restarted to pick up new code. Every push
   updates `tmp/restart.txt` (Passenger restarts on the next request when that file
   changes) and `server/tmp/restart.txt` for setups whose app root is `server/`.

If the domain still answers 503 after a pull, open hPanel → Node.js → **Restart** once;
after that, pushes keep it healthy on their own.

`/api/health` reports the database too: `{"ok":true,"database":"ok"}`. When the database
cannot start, the site still loads and the API answers 503 with the real reason.

## Patient data must live outside the checkout

The application root is a Git checkout, so a deploy can replace anything inside it.
`server/db.js` therefore puts the database at `DB_PATH` when set, otherwise in
`~/yashclinic-data/yashclinic.db` (outside the repository), and only falls back to
the old in-checkout file when the home directory is not writable. On first boot it
copies an existing in-checkout database across, so nothing is lost by the move.

`/api/health` reports `storage: "external"` when this is working. If it says
`"checkout"`, set `DB_PATH` in the Node.js panel to a folder outside the website.

This matters: before the fix every deploy reseeded the demo clinic and wiped the
patients, bills and stock added since the previous deploy.
