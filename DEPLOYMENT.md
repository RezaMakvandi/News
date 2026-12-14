# Production deployment guide (advanced IIS setup)

> For the simple one-click Windows installer, see [INSTALL.md](INSTALL.md).
> This document is the advanced IIS/reverse-proxy path.

This project is an Angular 20 single-page app, an Express/TypeScript API, and a
MongoDB database. The deployment described here is for a **Windows Server with
IIS**, which matches the IIS configuration already in the repository.

```
Internet
   │  HTTPS
   ▼
IIS site  ── static Angular files
   │
   ├── /api/*      ── reverse proxy ──► Node.js API (127.0.0.1:4000)
   └── /uploads/*  ── reverse proxy ──► Node.js API
                                             │
                                             ▼
                                     MongoDB (127.0.0.1:27017)
```

Only ports 80/443 are public. Node and MongoDB listen on localhost and are not
reachable from the internet.

---

## 1. What you need on the customer server

| Component | Recommended version | Purpose |
|---|---|---|
| Windows Server | 2019 / 2022 / 2025 | Host |
| Node.js | 22 LTS or 24 LTS | Runs the API |
| MongoDB Community Server | 8.x | Database |
| MongoDB Database Tools | current | `mongodump` / `mongorestore` |
| IIS + URL Rewrite + ARR | current | Static site + reverse proxy |
| NSSM | current | Runs Node as a Windows service |
| Git | any | Version control (build machine is enough) |

> Node 20 is end-of-life. Use Node 22 LTS or newer. Angular 20 requires at
> least Node 20.19, but a supported LTS is the right choice for a customer.

---

## 2. Build a release on your development machine

From the repository root:

```powershell
powershell -ExecutionPolicy Bypass -File .\deploy\windows\build-release.ps1
```

The script:

1. runs `npm ci`, typecheck and build in `server/`;
2. runs `npm ci` and build in `client/`;
3. assembles `release/`;
4. creates `release.zip` and `VERSION.txt` (build time + git commit).

Result:

```
release/
  api/
    dist/                              compiled API
    package.json, package-lock.json
    .env.example                       production environment template
    uploads/                           runtime uploads (empty initially)
  client/
    dist/news-portal/browser/          IIS site root (includes web.config)
  deploy/
    backup.ps1, restore.ps1
  DEPLOYMENT.md
  VERSION.txt
```

If the server has no internet access, run this on the build machine and copy
`release.zip` plus `node_modules` for the API. Otherwise, run
`npm ci --omit=dev` on the server as described below.

> The build script is optional. The equivalent manual commands are:
> `cd server; npm ci; npm run build` and `cd client; npm ci; npm run build`.

---

## 3. Copy the release to the server

Recommended layout:

```
C:\inetpub\news\
  api\                                 API application
    dist\
    node_modules\
    uploads\
    .env
  client\
    dist\news-portal\browser\          IIS physical path
```

Extract `release.zip` into `C:\inetpub\news`. Do **not** overwrite the server's
`api\.env` or `api\uploads` when deploying an update.

---

## 4. Install and secure MongoDB

MongoDB does **not** have a `CREATE DATABASE` command. A database is created
automatically on the first write. `npm run db:setup:prod` is the first write:
it creates the collections, indexes, default settings and the administrator.

### 4.1 Install

Install MongoDB Community Server as a Windows service. Example
`C:\Program Files\MongoDB\Server\8.0\bin\mongod.cfg`:

```yaml
storage:
  dbPath: D:\MongoDB\data
systemLog:
  destination: file
  path: D:\MongoDB\log\mongod.log
  logAppend: true
net:
  port: 27017
  bindIp: 127.0.0.1
security:
  authorization: enabled
```

Create the data/log folders and give the MongoDB service account access. Then:

```powershell
Restart-Service MongoDB
```

### 4.2 Create users

Temporarily install/start MongoDB **without** `security.authorization`, create
the admin user, then enable authorization and restart.

```javascript
// mongosh "mongodb://127.0.0.1:27017/admin"
use admin
db.createUser({
  user: "siteAdmin",
  pwd: passwordPrompt(),
  roles: [
    { role: "userAdminAnyDatabase", db: "admin" },
    { role: "dbAdminAnyDatabase", db: "admin" },
    { role: "readWriteAnyDatabase", db: "admin" }
  ]
})
```

Enable `security.authorization: enabled` and restart MongoDB. Then create the
application user (this also creates the `zoomit` database):

```javascript
// mongosh "mongodb://siteAdmin:<password>@127.0.0.1:27017/admin"
use zoomit
db.createUser({
  user: "news_app",
  pwd: passwordPrompt(),
  roles: [{ role: "readWrite", db: "zoomit" }]
})
```

Connection string for `.env`:

```ini
MONGODB_URI=mongodb://news_app:<password>@127.0.0.1:27017/zoomit
```

The user was created inside `zoomit`, so authentication defaults to that
database. If the password contains `@ : / ? # %`, URL-encode it in the URI.

### 4.3 Firewall

Allow inbound 80/443 only. Do **not** open 27017 or 4000 to the internet.

---

## 5. Configure the API

```powershell
cd C:\inetpub\news\api
Copy-Item .env.example .env
notepad .env
```

Fill in `server/.env.production.example`. Important values:

- `MONGODB_URI` — from section 4.2.
- `JWT_SECRET` — at least 32 random characters. Generate one:

  ```powershell
  node -e "console.log(require('crypto').randomBytes(48).toString('base64url'))"
  ```

- `CORS_ORIGIN` — the real public origin(s), including `www` if used.
- `PUBLIC_URL` — public HTTPS URL, no trailing slash (used by Zarinpal).
- `TRUST_PROXY=1` — required behind IIS/ARR for correct client IPs.
- `BOOTSTRAP_ADMIN_EMAIL` / `BOOTSTRAP_ADMIN_PASSWORD` — first admin account.

Install production dependencies:

```powershell
npm ci --omit=dev
```

> `mongodb-memory-server` is a development dependency and is not used in
> production. If `MONGODB_URI` is empty in production, the API refuses to start.

---

## 6. Create the fresh database (scripted)

```powershell
cd C:\inetpub\news\api
npm run db:setup:prod
```

This runs:

1. `dist/migrations/001-baseline-indexes.js` — creates all schema indexes and
   records it in the `_migrations` collection;
2. inserts the default site settings only if they do not already exist;
3. creates the administrator from the `BOOTSTRAP_ADMIN_*` variables.

It is safe to re-run: it will not overwrite settings changed in the admin panel
and will not reset an existing administrator's password.

To reset the admin password later:

```powershell
npm run db:setup:prod -- --reset-admin-password
```

After the first successful setup, remove `BOOTSTRAP_ADMIN_PASSWORD` from `.env`.

> `npm run seed` and `npm run seed:reset` create demo articles, products and
> users. They are for development only. The seed script refuses to run with
> `NODE_ENV=production` unless you explicitly pass `--force`.

---

## 7. Run the API as a Windows service

Using [NSSM](https://nssm.cc/):

```powershell
New-Item -ItemType Directory -Force C:\inetpub\news\api\logs

nssm install NewsApi "C:\Program Files\nodejs\node.exe" "C:\inetpub\news\api\dist\index.js"
nssm set NewsApi AppDirectory "C:\inetpub\news\api"
nssm set NewsApi AppStdout "C:\inetpub\news\api\logs\api.log"
nssm set NewsApi AppStderr "C:\inetpub\news\api\logs\api-error.log"
nssm set NewsApi AppRotateFiles 1
nssm set NewsApi AppRotateOnline 1
nssm set NewsApi AppRotateBytes 10485760
nssm start NewsApi
```

Check it:

```powershell
Invoke-RestMethod http://127.0.0.1:4000/api/health
```

Expected: `success: true`, `status: ok`.

The service reads `C:\inetpub\news\api\.env`. The API must be reachable on
`127.0.0.1:4000` before IIS is configured.

---

## 8. Configure IIS

1. Install **URL Rewrite** and **Application Request Routing (ARR)**.
2. In IIS Manager → server node → **Application Request Routing Cache** →
   **Server Proxy Settings** → enable **Enable proxy**. Without this, rewrite
   rules return 404.4/404.500.
3. Create a site:
   - Physical path: `C:\inetpub\news\client\dist\news-portal\browser`
   - Binding: HTTPS on 443 (install the certificate) and optionally HTTP 80.
   - Application pool: **No Managed Code**.
4. The release already contains `web.config` (from `deploy/iis/site.web.config`):
   - `/api/*` and `/uploads/*` are reverse-proxied to `127.0.0.1:4000`;
   - all other paths fall back to `index.html` for Angular routing.
5. Grant `IIS_IUSRS` read access to the client folder. The Node service needs
   read/write access to `api\uploads` and `api\logs`.
6. Optional: add an HTTP → HTTPS redirect rule in `web.config`:

   ```xml
   <rule name="Force HTTPS" stopProcessing="true">
     <match url="(.*)" />
     <conditions>
       <add input="{HTTPS}" pattern="off" ignoreCase="true" />
     </conditions>
     <action type="Redirect" url="https://{HTTP_HOST}/{R:1}" redirectType="Permanent" />
   </rule>
   ```

   Place it before the API and Angular rules.

> The existing `client/public/web.config` and `server/iis/web.config` describe
> the older two-site setup (client site on 8085, API site on 8086). The single
> site above is simpler and is what the release uses.

---

## 9. Verify the deployment

From the server:

```powershell
Invoke-RestMethod https://example.com/api/health
```

Then, in a browser:

1. open the site over HTTPS;
2. log in with the bootstrap admin email/password;
3. publish a test article;
4. upload an image and confirm it appears (tests `uploads` permissions);
5. send a contact-message reply (tests SMTP);
6. test Zarinpal in sandbox, then set `ZARINPAL_SANDBOX=false` and
   `ZARINPAL_MERCHANT_ID` for real payments;
7. check `api\logs\api-error.log` and Windows Event Viewer.

---

## 10. Backups

The API stores some media in MongoDB and some files in `api\uploads`, so back
up **both** plus `.env` (secrets are not in the database).

Manual backup:

```powershell
powershell -ExecutionPolicy Bypass -File C:\inetpub\news\deploy\backup.ps1 `
  -AppDir C:\inetpub\news\api `
  -BackupDir D:\Backups\News `
  -KeepDays 14
```

It creates:

```
D:\Backups\News\news-db-YYYYMMDD-HHMMSS.gzip
D:\Backups\News\news-uploads-YYYYMMDD-HHMMSS.zip
D:\Backups\News\backup.log
```

Schedule it daily with Task Scheduler (run as an account that can read `.env`
and run `mongodump`):

```
powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\inetpub\news\deploy\backup.ps1
```

Copy backups to another disk/server. A backup that only exists on the same
server is not a backup.

Restore (destructive — stop the site first):

```powershell
powershell -ExecutionPolicy Bypass -File C:\inetpub\news\deploy\restore.ps1 `
  -DbArchive D:\Backups\News\news-db-20261214-020000.gzip `
  -UploadsArchive D:\Backups\News\news-uploads-20261214-020000.zip `
  -AppDir C:\inetpub\news\api `
  -ServiceName NewsApi `
  -Force
```

The dump includes the `_migrations` collection. After restoring an older
backup, run `npm run db:migrate:prod` for the code version you start, so the
database is upgraded to match that code.

Test a restore on a non-production machine before you need it.

---

## 11. Updating the site later

Use Git tags/releases for code, and migrations for the database.

### 11.1 Change the Mongoose schema

Adding a field to a Mongoose schema does **not** change existing documents.
Mongoose only validates documents when they are written. MongoDB itself is
schemaless, so old documents keep their old shape.

Examples:

- new optional field → old documents simply do not have it; make the code
  tolerate `undefined`;
- new required field → add a migration that fills old documents **before**
  deploying code that requires the field;
- rename field → migration copies old → new, deploy code that reads/writes the
  new field, remove the old field in a later migration;
- change type → migration converts existing values;
- remove field → deploy code that stops using it, then clean it up later.

### 11.2 Add a migration

Create a file in `server/src/migrations/`, e.g.
`002-add-user-phone.ts`:

```ts
import mongoose from 'mongoose';

export const description = 'Backfill user phone numbers';

export const up = async (): Promise<void> => {
  const users = mongoose.connection.collection('users');
  await users.updateMany(
    { phone: { $exists: false } },
    { $set: { phone: '' } },
  );
};
```

Rules:

- Files must match `NNN-description.ts`; they run in filename order.
- Production has `autoIndex` disabled, so new or changed indexes **must** be
  added through a migration; they will not be created automatically at boot.
- Run migrations from one process at a time (stop the API or use a maintenance
  window); the runner does not use a distributed lock.
- Never edit a migration that has already been applied. Add a new one.
- Make migrations idempotent where possible.
- Run them on a restored copy of the production database first.
- The applied list lives in the `_migrations` collection; it travels with the
  database backup.

### 11.3 Deploy an update

> For the simple Node installer, run `update.bat` from the new release. It
> automates the backup, file replacement, migration and service restart. The
> manual steps below apply to the advanced IIS/manual deployment.

1. **Back up** the production database and uploads.
2. Put the site in maintenance mode, or stop the `NewsApi` service.
3. Copy the new `api` files (keep `.env` and `uploads`) and the new `client`
   files into place.
4. On the server, install dependencies if `package.json` changed:
   `npm ci --omit=dev`.
5. Run the new migrations:

   ```powershell
   npm run db:migrate:prod
   ```

6. Start the service:

   ```powershell
   nssm start NewsApi
   ```

7. Check `/api/health`, the admin panel, and the changed feature.

For a busy site, use the expand/contract pattern instead of downtime: deploy
backward-compatible code first, backfill data, then remove the old field in a
second release.

### 11.4 Version control

**Yes, use version control.** The repository is already a Git repository.

- Commit code **and** migrations together, in the same change.
- Tag every release: `git tag -a v1.1.0 -m "Add user phone migration"` and push
  the tag. Build the customer release from that tag.
- Keep `.env`, `node_modules`, `release/`, `uploads` and database files out of
  Git (already in `.gitignore`).
- The database itself is not version-controlled; `_migrations` records which
  migrations were applied, and backups are the safety net.
- Keep at least the previous release's files on the server so a code rollback is
  possible.

### 11.5 Rollback

- Code problem: stop the service, restore the previous release files, start the
  service.
- Bad migration: restore the database backup taken before the migration (and
  the matching previous code). Migrations are forward-only by default; do not
  assume a `down` exists.

---

## 12. Security checklist

- [ ] `NODE_ENV=production`
- [ ] Strong random `JWT_SECRET` (32+ chars); default dev secret is rejected
- [ ] MongoDB authorization enabled; `bindIp: 127.0.0.1`
- [ ] Windows Firewall allows only 80/443; 27017 and 4000 are blocked
- [ ] HTTPS certificate installed; HTTP redirects to HTTPS
- [ ] `CORS_ORIGIN` contains only the real site origin(s)
- [ ] `TRUST_PROXY=1`
- [ ] `BOOTSTRAP_ADMIN_PASSWORD` removed from `.env` after setup
- [ ] Default/demo accounts and demo data are **not** on the customer database
- [ ] `ZARINPAL_SANDBOX=false` and the real merchant ID set
- [ ] SMTP uses an app password, not the mailbox password
- [ ] Backups scheduled, copied off-server, and restore-tested
- [ ] Node/MongoDB/Windows updates are applied regularly
- [ ] `npm audit` reviewed; production dependencies only on the server

---

## 13. Troubleshooting

| Symptom | Likely cause |
|---|---|
| `502.3` / `502.5` from IIS | `NewsApi` service stopped or Node crashed; check `api-error.log` |
| `500.19` web.config error | URL Rewrite not installed, or IIS section locked |
| API returns `404` instead of JSON | ARR **Enable proxy** is off |
| `MongoServerSelectionError` | MongoDB service down, wrong URI, or auth failure |
| `Authentication failed` | User created in another DB; `authSource` / URL-encoded password |
| `JWT_SECRET must be ...` on start | `.env` still contains the default secret |
| CORS error in browser | Public origin missing from `CORS_ORIGIN` |
| Upload works but image 404s | `/uploads` rewrite missing, or file missing on disk |
| Deep link → IIS 404 | Angular fallback rule missing from `web.config` |
| `EADDRINUSE` | Another process is already on port 4000 |
| Login fails after setup | Check the bootstrap email, or reset the admin password |
| `npm run seed` refuses to run | `NODE_ENV=production`; use `db:setup` instead |

---

## 14. Go-live checklist

- [ ] Release built from a tagged commit
- [ ] MongoDB installed, secured and reachable only from localhost
- [ ] `.env` filled in and stored securely
- [ ] `npm ci --omit=dev` completed
- [ ] `npm run db:setup:prod` completed
- [ ] Admin password changed to a strong unique value
- [ ] `NewsApi` service starts automatically and survives a reboot
- [ ] IIS site + HTTPS certificate working
- [ ] `/api/health` returns success over the public URL
- [ ] Article publish, image upload, contact form, email and payment tested
- [ ] Daily backup task scheduled and a restore tested
- [ ] Previous release kept for rollback
- [ ] Release tag and `VERSION.txt` recorded in the handover notes
