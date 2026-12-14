# Simple installation (Windows)

This is the one-click install for the customer server. It runs the client and
API from a single Node.js process on one port, so you do **not** need IIS.

## What the installer does

- Installs Node.js, MongoDB 8.0 and NSSM automatically when `winget` is available.
- Copies the application to `C:\NewsPortal` (or another folder you choose).
- Creates the MongoDB database, application user and admin user.
- Enables MongoDB authentication.
- Generates `JWT_SECRET` and the panel admin password.
- Runs migrations and creates the first panel admin.
- Installs the API as the `NewsApi` Windows service.
- Opens the chosen port in Windows Firewall.
- Prints the site URL and writes credentials to `CREDENTIALS.txt`.

## 1. Requirements

- Windows Server 2019/2022/2025, or Windows 10/11.
- Administrator access.
- Internet access **only if** Node.js/MongoDB/NSSM are not already installed.
- A free TCP port. The default is **4000**.

## 2. Install

1. Copy `release.zip` to the server.
2. Extract it to a temporary folder, for example:

   ```text
   C:\NewsPortal-setup
   ```

3. Open the extracted folder and run:

   ```text
   setup.bat
   ```

   Double-click it, or right-click → **Run as administrator**. It
   self-elevates if needed.

4. Answer the prompts:

   | Prompt | Recommended |
   |---|---|
   | Install folder | `C:\NewsPortal` |
   | HTTP port | `4000` |
   | Public URL | The address users will open, e.g. `http://192.168.1.20:4000` |
   | Admin email | The customer's real admin email |
   | Database | `1` for local MongoDB, or `2` for an existing MongoDB URI |

   The installer generates the admin password; you do not need to invent one.

5. Wait for the script to finish. It can take a few minutes while prerequisites
   install and the database is created.

6. Open the URL shown at the end, for example:

   ```text
   http://192.168.1.20:4000
   ```

7. Log in with the email and password from:

   ```text
   C:\NewsPortal\CREDENTIALS.txt
   ```

   Then open the admin panel at:

   ```text
   http://192.168.1.20:4000/login
   ```

## 3. If the server has no internet

The installer cannot download prerequisites. Install these manually first:

- **Node.js LTS** — <https://nodejs.org/en/download>
- **MongoDB 8.0 Community Server** — <https://www.mongodb.com/try/download/community>
  - Install as a Windows service.
  - Do not enable authentication manually; the installer handles it.
- **NSSM** — <https://nssm.cc/download>
  - Place `nssm.exe` somewhere on `PATH`, for example `C:\ProgramData\chocolatey\bin`.
- **MongoDB Database Tools** — <https://www.mongodb.com/try/download/database-tools>
  - Needed for automatic database backups and updates.
  - The updater downloads them automatically when internet is available.

Then run `setup.bat` again. It detects the installed components.

> The release includes production `api\node_modules`, so the server does not
> need internet for `npm install`. If you build with `-SkipNodeModules`, the
> server needs internet once for `npm ci --omit=dev`, or copy `node_modules`
> from a machine with the same Node.js version.

## 4. Using an existing MongoDB server

Choose option `2` at the database prompt and paste a connection string such as:

```text
mongodb://news_app:Password@127.0.0.1:27017/zoomit
```

The user must have `readWrite` on the target database. If the database is
already secured and you know the MongoDB admin credentials, you can press
Enter at the URI prompt and let the installer create/reset the `news_app` user.

## 5. After installation

| Item | Value |
|---|---|
| Install folder | `C:\NewsPortal` |
| Windows service | `NewsApi` |
| Service status | `Get-Service NewsApi` |
| Restart service | `Restart-Service NewsApi` |
| Application logs | `C:\NewsPortal\api\logs\api.out.log` |
| Error log | `C:\NewsPortal\api\logs\api.err.log` |
| Install log | `C:\NewsPortal\install.log` |
| Environment | `C:\NewsPortal\api\.env` |

The service starts automatically after a reboot and depends on MongoDB.

## 6. Updating an existing installation

Do **not** use `setup.bat` for updates. Use `update.bat` from the new release.

1. Build or obtain the new release zip.
2. Copy it to the server and extract it to a temporary folder, for example:

   ```text
   C:\NewsPortal-update
   ```

3. Run:

   ```text
   update.bat
   ```

   Right-click → **Run as administrator**. It self-elevates.

4. Choose the install folder of the running site, then type `UPDATE` to confirm.

The updater automatically:

1. backs up the database and uploads;
2. backs up the current application code;
3. stops `NewsApi`;
4. copies the new `api` and `client` files;
5. runs pending database migrations and adds new default settings;
6. starts `NewsApi`;
7. checks `/api/health`.

It preserves:

- `api\.env`
- `api\uploads`
- `api\logs`
- `CREDENTIALS.txt`

It does **not** reset the panel admin password.

If the update fails, the service remains stopped and the script prints the
backup paths and rollback steps. Keep the backups until the new version is
verified.

### Database changes

When you change the database structure:

1. Add a new migration in `server/src/migrations/`, for example
   `002-add-user-phone.ts`.
2. Never edit a migration that was already applied on the customer server.
3. Test it against a copy of the production database.
4. Build the release and run `update.bat` on the server.

The updater runs migrations automatically. API-only and client-only changes use
the same update process. Expect a short downtime while the service is stopped.

If the new version needs new `.env` values, edit `api\.env` before or after the
update; the updater does not overwrite it.

## 7. HTTPS / a real domain

The simple installer serves HTTP on port 4000. For a public customer site, put
a reverse proxy in front of it:

- IIS with URL Rewrite and ARR,
- Nginx,
- Caddy, or
- Cloudflare Tunnel.

Point the proxy at:

```text
http://127.0.0.1:4000
```

Then update `.env`:

```ini
PUBLIC_URL=https://example.com
CORS_ORIGIN=https://example.com,https://www.example.com
TRUST_PROXY=1
```

and restart the service:

```powershell
Restart-Service NewsApi
```

The advanced IIS setup is in `DEPLOYMENT.md`.

## 8. Backups

The release includes:

```text
C:\NewsPortal\deploy\backup.ps1
C:\NewsPortal\deploy\restore.ps1
```

`update.bat` also creates a backup automatically before every update. If
`mongodump` is missing, the updater downloads MongoDB Database Tools to
`C:\ProgramData\NewsPortal\tools` (internet required).

Run:

```powershell
powershell -ExecutionPolicy Bypass -File C:\NewsPortal\deploy\backup.ps1 `
  -AppDir C:\NewsPortal\api `
  -BackupDir D:\Backups\News
```

Schedule it daily with Task Scheduler and copy backups off the server.

## 9. Troubleshooting

**Port already in use**

Choose another port at the prompt, or stop the process using it.

**`winget` is not available**

Install Node.js, MongoDB and NSSM manually (section 3), then rerun.

**MongoDB authentication failed**

If you chose an existing URI, verify the username, password and database. The
application user is usually `news_app`; the authentication database defaults to
the database in the URI (`zoomit`). For a MongoDB admin user, use
`?authSource=admin`.

**Service does not start**

```powershell
Get-Service NewsApi
Get-Content C:\NewsPortal\api\logs\api.err.log -Tail 50
Get-Content C:\NewsPortal\install.log -Tail 100
```

**Open MongoDB in Compass**

If the installer created the local MongoDB admin, the credentials are stored in:

```text
C:\NewsPortal\CREDENTIALS.txt
```

Connect to `mongodb://siteAdmin:<password>@127.0.0.1:27017/admin`.

If you supplied an existing MongoDB URI, the installer did not create or
change a MongoDB admin account; use the credentials that already exist.

## 10. Before handing over to the customer

- Change the admin password and MongoDB passwords.
- Delete `CREDENTIALS.txt`.
- Configure HTTPS and a real domain.
- Set the real Zarinpal merchant ID and SMTP credentials in `.env` or the admin panel.
- Schedule and test backups.
- Keep the previous release folder for rollback.
