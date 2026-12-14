# News

A full-stack practice project with an Angular client and a Node/Express server.

## Structure

- `client/` — Angular frontend
- `server/` — Node.js/Express backend API
- `deploy/` — Windows installer, build and backup scripts; IIS configuration is optional

## Getting started

### Server

```bash
cd server
npm install
cp .env.example .env   # fill in your environment variables
npm run build
npm start
```

### Client

```bash
cd client
npm install
npm start   # or ng serve
```

The client uses `proxy.conf.json` to forward API calls to the server during development.

## Database

- Development: leave `MONGODB_URI` empty in `server/.env` and the server starts a
  local MongoDB instance (data in `server/.mongodb-data`).
- Production: set `MONGODB_URI` to a real MongoDB instance. MongoDB creates the
  database on first write.
- Demo data: `npm run seed` (or `npm run seed:reset` to wipe first). This is for
  development only and refuses to run in production.
- Fresh production database: `npm run db:setup:prod`. It creates indexes,
  default settings and the first administrator without adding demo content.
- Schema changes after release: add a versioned migration in
  `server/src/migrations/` and run `npm run db:migrate:prod`.

## Production deployment

### Simple path (recommended)

Build the release:

```powershell
.\deploy\windows\build-release.ps1
```

Copy `release.zip` to the customer server, extract it, and run `setup.bat` as
Administrator. It installs Node.js, MongoDB and NSSM when needed, creates the
database and users, generates secrets, installs the `NewsApi` service, and
prints the site URL.

For later releases, extract the new zip and run `update.bat`. It backs up the
database and current code, preserves `.env` and uploads, runs migrations and
restarts the service without resetting the admin password.

See [INSTALL.md](INSTALL.md) for the step-by-step instructions.

### Advanced path (IIS on 80/443)

See [DEPLOYMENT.md](DEPLOYMENT.md) for the full IIS + MongoDB guide, including:

- manual IIS site and reverse proxy configuration;
- HTTPS setup;
- custom MongoDB connection strings;
- backups and restore;
- database schema migrations;
- rollback and go-live checklists.
