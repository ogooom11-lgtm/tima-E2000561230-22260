# FinAxis licensing

Use a dedicated Telegram bot and a private chat. Apply migrations/0001_initial.sql once only. Bind D1 as DB. Production text settings: TRIAL_DAYS=7, ACTIVATION_TIMEOUT_SECONDS=60, TELEGRAM_CHAT_ID and TELEGRAM_ADMIN_ID (numeric IDs). Secrets: LICENSE_PRIVATE_KEY (base64 PKCS8 Ed25519 DER), LICENSE_KEY_PEPPER, TELEGRAM_BOT_TOKEN, TELEGRAM_WEBHOOK_SECRET (random hex). Keep encrypted backups. Never put these secrets into Flutter, version control or a URL shared with others.

1. Deploy worker.js as an ES module. GET /health checks presence of configuration only.
2. Run ./license_server/connect.ps1 in local PowerShell for a dedicated bot. It prompts for the Worker origin and two secrets locally. Check the exact origin before entering them. This registers POST /telegram and refuses to replace a different webhook.
3. Send /check in the configured admin chat. It tests signing and a D1 read. Send /new once per sale. Each message creates one code. An uncertain delivery disables the code. Keep the chat private as it contains full codes.
4. Use Node 24 to run node license_server/test.mjs. This is local SQLite and mocked Telegram, not a live D1 test.
5. In the Flutter app root on Windows, replace both placeholders. Use only the public JWK x value (base64url). No trailing slash on the HTTPS origin.

~~~powershell
flutter pub get
flutter analyze
flutter build windows --release --dart-define=FINAXIS_SERVER=https://finaxis-license-server.SUBDOMAIN.workers.dev --dart-define=FINAXIS_PUBLIC_KEY=PUBLIC_KEY
~~~

Release builds require both settings. Debug builds without either setting bypass the gate for development. FINAXIS_SUPPORT is optional. Never distribute debug builds. Test a disposable code first: compare the request prefix on the device and in Telegram, approve, then restart offline. Separately test rejection, simultaneous devices, a delayed decision and loss of connectivity after approval. Verify live audit_logs and certificate rows before selling. Configure Cloudflare rate limiting for trial and activation before public distribution. Allow status polling every two seconds.

Trials require a connection on launch. Windows MachineGuid is hashed before transmission. It identifies a Windows installation, can change on reinstall and can be cloned. The pending file is a bearer credential scoped to one request. Keep it private. Losing the local certificate and pending file requires support. No automatic device transfer or remote revocation of permanent offline certificates. A decision timeout is enforced by server time even if no client is polling. Expired pending rows are cleaned lazily on poll, decision or new request. Local test keys are ephemeral.
