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
