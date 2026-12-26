# Web and iOS authentication

Pace uses its existing Supabase Auth project for identity, password storage,
email verification, password recovery, token issuance and session revocation.
The Rust API exposes browser and native session endpoints; Next.js is only a UI and does
not own authentication or run a second application backend.

## Activate live authentication

Use the **Pace** project (not Sociable). Its configured project reference is
`ruuignamiyvttcjsgcql`.

1. Open the Pace project's [API Keys](https://supabase.com/dashboard/project/ruuignamiyvttcjsgcql/settings/api-keys)
   settings. Copy the **publishable** key beginning with `sb_publishable_`.
2. In the private, ignored `services/api/.env`, set
   `SUPABASE_PUBLISHABLE_KEY=<your publishable key>`. Keep `SUPABASE_URL`
   pointed at Pace. Never use a service-role key or signing secret.
3. In [Authentication providers](https://supabase.com/dashboard/project/ruuignamiyvttcjsgcql/auth/providers),
   enable email/password sign-in and enable email confirmations.
   Set a minimum password length of at least 8 characters.
4. In [Authentication email templates](https://supabase.com/dashboard/project/ruuignamiyvttcjsgcql/auth/templates),
   set the **Confirm signup** template body to:

   ```html
   <h2>Verify your Pace email</h2>
   <p>Enter this code in Pace: <strong>{{ .Token }}</strong></p>
   <p>If you did not request this, ignore this message.</p>
   ```

   Set the **Reset password** template body to:

   ```html
   <h2>Reset your Pace password</h2>
   <p>Enter this code in Pace: <strong>{{ .Token }}</strong></p>
   <p>If you did not request this, ignore this message.</p>
   ```

   These flows expect codes, not open redirects or browser token fragments.
   Configure custom SMTP for reliable delivery to real students. New free-tier
   projects using the default SMTP may not permit editing auth email templates.
   Keep OTP expiry short and provider rate limits enabled.
5. In the Authentication URL configuration, set the Site URL to the intended
   Pace web origin. This code-based flow does not require an OAuth redirect.
6. Start the API and web app as documented in the root README. Restart the
   API after changing its environment. Open `http://localhost:3000/login`.
   Run Pace in Xcode; Debug simulators default to the loopback API.
   Set the public HTTPS `PACE_API_BASE_URL` build setting for release builds.

Use a real test account under your control to create an account, verify its
email, sign in, reload, sign out and reset its password. Real email
delivery and provider settings must be verified against your project.
Do not create test users in production without approval.

## Google and Microsoft OAuth

Configure both providers in the [Pace Auth providers dashboard](https://supabase.com/dashboard/project/ruuignamiyvttcjsgcql/auth/providers).
The callback configured in both external provider portals must be the **Supabase**
callback URL, not the web login or iOS scheme:

`https://ruuignamiyvttcjsgcql.supabase.co/auth/v1/callback`

- **Google:** Create a Google OAuth web application in Google Cloud, configure
  its consent screen, add the Supabase callback as an authorized redirect URI,
  and enter the Google client ID and secret in the Supabase Google provider.
- **Microsoft:** Register an application in Microsoft Entra, choose the supported
  account types (personal and school/work if both are intended), add the Supabase
  callback as a **Web** redirect URI, create a client secret, and configure the
  Azure provider in Supabase. Pace requests the email scope. Set the tenant URL
  consistent with your intended audience. School-managed accounts may require
  institutional approval.
- Keep provider secrets in Supabase only. Never add them to Pace source or
  mobile/web environment variables.

In [Supabase Auth URL configuration](https://supabase.com/dashboard/project/ruuignamiyvttcjsgcql/auth/url-configuration),
allow these exact redirect URLs (no broad wildcards):
- `http://localhost:3000/login`
- `http://127.0.0.1:3000/login` if using that host
- The deployed HTTPS web login URL, e.g. `https://app.example.com/login`
- `app.pace.planner://auth/callback`

Web generates a short-lived PKCE verifier in an HttpOnly cookie and exchanges
the one-time code with the API. Native generates its own verifier using
CryptoKit/Security and uses ASWebAuthenticationSession with the registered
callback scheme. Tokens never appear in auth callback URLs. Configure exact
redirects; do not log callback queries or auth request bodies.

References: [Google provider](https://supabase.com/docs/guides/auth/social-login/auth-google),
[Microsoft Azure provider](https://supabase.com/docs/guides/auth/social-login/auth-azure),
[PKCE](https://supabase.com/docs/guides/auth/sessions/pkce-flow).

## Browser flow

| Endpoint (POST) | Purpose |
| --- | --- |
| `/v1/auth/signup` | Register via Supabase |
| `/v1/auth/verify`, `/v1/auth/resend` | Verify or resend an email confirmation code |
| `/v1/auth/login` | Exchange email/password for a browser session |
| `/v1/auth/session` | Restore identity and rotate expired access token |
| `/v1/auth/recover`, `/v1/auth/reset` | Recover account with a one-time code and new password |
| `/v1/auth/logout` | Revoke current Supabase session and clear cookies |
| `/v1/auth/oauth/start`, `/v1/auth/oauth/finish` | Start and finish Google/Microsoft PKCE authorization |

All routes require an exact approved browser Origin. Auth responses are
non-cacheable, password validation errors do not echo secrets, and Supabase
tokens remain in HttpOnly SameSite=Strict host-only cookies scoped to auth
routes. Cookies are Secure for HTTPS app origins. The Rust API validates issued
access tokens using the existing verifier. Web Locks serialize session
changes in supported browsers and cross-tab storage events recheck identity.
There is no replica-local user session state and no new DB migration.
Existing bearer-token endpoints (including `/v1/me`) are unchanged. Browser integration with account-owned planner APIs is future work.

## Native flow

The same routes exist under `/v1/native-auth` with token responses instead of cookies; they reject browser origins and require JSON. The native client stores tokens in a device-only Keychain item and refreshes through the API. OAuth code exchange uses the verifier held by iOS. Access tokens can be used with existing authenticated API endpoints. For App Store distribution, configure the trusted HTTPS backend origin and validate provider login and platform review requirements.

## Deployment

Use a trusted HTTPS API origin under the same registrable domain as the app
(e.g. `app.example.com` and `api.example.com`) so browsers accept same-site
cookies. Set `NEXT_PUBLIC_PACE_API_BASE_URL` at web build time and
`PACE_CORS_ORIGINS` to exact trusted origins at API runtime. Use no wildcard
origins. For loopback development the web client aligns localhost/127.0.0.1
hostnames for cookie consistency.

Disable `PACE_PERSONAL_CANVAS_IMPORT` for shared deployments. Rate-limit
anonymous auth endpoints at shared ingress before public launch and use
Supabase's Auth rate limits (the API forwards 429s). Never log request bodies,
authorization headers, or cookies. Recovery and sign-out use Supabase
revocation; already-issued access JWTs can remain valid until expiry.

## Existing coursework

The development-only **Continue to local preview** option preserves the
existing browser workspace and personal Canvas import. The account login
starts a separate local planner, using a workspace key scoped to the verified
Supabase user UUID. It does not automatically copy prior personal Canvas data
or credentials. Data is still stored in the browser, not synced across
devices; this separation prevents accidental account mixing in the UI but
does not encrypt local data or protect it from someone with access to browser
storage. Institutional Canvas OAuth and central account-owned planner storage
are separate work. Sign out from **Settings → Profile & account** (or the first
setup screen).

The iOS account plan is stored in a separate protected JSON file per verified UUID. The Debug-only preview preserves the existing device plan and personal Canvas import. Google/Microsoft sign-in is implemented in both clients but will not work until the external providers and redirect URLs are configured.

## Verification

```sh
cd services/api
cargo test --locked
cd ../../apps/web
npm run test:canvas
npm run build
```

Build the iOS target from Xcode using the Pace scheme.

Tests exercise the auth contract with mock Supabase responses and a generated
signing key, including origin rejection, cookie protection, refresh and
revocation, password validation redaction, email verification and recovery,
and local workspace separation.

References: [Supabase Auth HTTP API](https://github.com/supabase/auth),
[Auth email templates](https://supabase.com/docs/guides/auth/auth-email-templates),
[JWT signing keys](https://supabase.com/docs/guides/auth/signing-keys).
