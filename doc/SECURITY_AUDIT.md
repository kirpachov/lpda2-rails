# Security audit: HTTP endpoints and dependencies

- **Date:** 2026-12-14
- **Scope:** `config/routes.rb`, every controller under `app/controllers`, the interactions and models they call, Rack/framework configuration, Docker/compose files, and `Gemfile.lock`. I ran `bundle-audit` against the current ruby-advisory-db.
- **Method:** static review only. Nothing was exploited against a running instance, and no source code was changed.

Findings are ordered by priority. Each one says what the issue is, how an attacker could use it, and how to fix it.

| # | Severity | Issue | Area |
|---|----------|-------|------|
| 1 | **Critical** | Anyone can forge the Nexi payment callback and mark a reservation as paid | `POST /v1/nexi/receive_order_outcome` |
| 2 | **Critical** | Vulnerable and end-of-life dependencies (Rails 7.0, Rack, image_processing, Active Storage, Puma, …) | `Gemfile.lock` |
| 3 | **High** | Login: brute force gets around the lockout, lockout can be abused, and `sleep 5` can take the API down | `POST /v1/auth/login`, `/v1/auth/root` |
| 4 | **High** | Sidekiq Web is public whenever the basic-auth env vars are missing | `/sidekiq` |
| 5 | **High** | Production database dumps sit in the project folder and are not git-ignored | repo root |
| 6 | **High** | Uploaded files are served inline with any content type (stored XSS on the API origin) | `GET /v1/images/:id/download` and similar |
| 7 | **High** | Password reset and password change leave existing sessions alive; reset accepts any password | `/v1/auth/reset_password`, `/v1/profile/password` |
| 8 | **High** | No rate limiting anywhere: fake bookings, email spam and expensive endpoints | public endpoints |
| 9 | Medium | Email can be changed without the password, and the OTP can be brute-forced | `/v1/profile/email` |
| 10 | Medium | Webhooks log or store whole request headers and echo params back | Stripe/Nexi controllers |
| 11 | Medium | Action Cable has no authentication and accepts any origin | `/cable` |
| 12 | Medium | CORS and cookie settings are too permissive for production | `cors.rb`, `app.yml`, reservation cookie |
| 13 | Medium | User input is passed to `constantize` | images endpoints |
| 14 | Medium | JWT key handling: blank key check missing, key shared with other uses, algorithm implicit | `Auth::JsonWebToken` |
| 15 | Medium | Compose defaults to `RAILS_ENV=development`, which exposes dev-only routes and error pages | `docker-compose.yml`, `puma.rb` |
| 16 | Low | Hardening items | various |

---

## 1. [Critical] The Nexi payment callback is not authenticated and can be forged

**Where:** [nexi_controller.rb](../app/controllers/v1/nexi_controller.rb), [receive_order_outcome.rb](../app/interactions/nexi/receive_order_outcome.rb), [simple_payment.rb](../app/interactions/nexi/simple_payment.rb)

**Why it's an issue:** `POST /v1/nexi/receive_order_outcome` does not require authentication, which is expected for a webhook. But it trusts the request body completely:

- It never checks the `mac` field that Nexi signs every notification with.
- It doesn't confirm the outcome with Nexi's API.
- It doesn't compare `importo` (the amount) with the expected value.

If `esito=OK`, it looks up the payment by `codTrans`, marks it `paid`/`authorized`, and sends the confirmation email.

`codTrans` is not secret either. It is `"PS" + Time.zone.now.strftime("%Y%m%d%H%M%S")`, so it can be guessed down to the second. It also appears in the payment HTML form the customer receives from `GET /v1/reservations/:secret/do_payment`. (Two payments created in the same second also get the same `codTrans`, which is a separate bug.)

**How it can be used:** a customer books a table that requires a prepayment or card hold, opens the payment page, reads `codTrans`, and sends:

```
curl -X POST https://api.example/v1/nexi/receive_order_outcome -d 'codTrans=PS20261214193012&esito=OK'
```

The reservation now shows as paid or authorized and the customer gets a confirmation, without paying anything. An attacker can also loop over recent timestamps to confirm other people's pending payments. Since `default_payment_gateway` is `nexi` in production, this affects the live payment flow.

**How to fix:**

1. **Verify the MAC** before doing anything else. Nexi's "esito" notification MAC is
   `SHA1("codTrans=<v>esito=<v>importo=<v>divisa=<v>data=<v>orario=<v>codAut=<v>" + nexi_mac_key)`.
   Check the exact field list against the Nexi docs linked in the controller. Compare with `ActiveSupport::SecurityUtils.secure_compare`. If the MAC is missing or wrong, return 401/400 and change nothing.
2. **Don't rely on the body alone.** On `esito=OK`, call the existing `Nexi::GetOrderStatus` (or `payment.fetch_status!`) and only change state from what Nexi's backoffice API returns. This is how the Stripe webhook already works: it re-fetches the event from Stripe.
3. **Check the amount and currency:** `params[:importo].to_i == (payment.value * 100).to_i` and `divisa == "EUR"`.
4. **Make it idempotent:** only allow `todo -> paid/authorized`, and ignore payments that are already final.
5. **Make `codTrans` unique and unguessable,** for example `"PS#{Time.zone.now.strftime('%Y%m%d')}#{SecureRandom.alphanumeric(16)}"`. Nexi allows up to 30 characters. Add a unique index on `reservation_payments.external_id`.
6. Add request specs: a forged callback (bad or missing MAC) must leave the payment in `todo`.

---

## 2. [Critical] Vulnerable and end-of-life dependencies

**Where:** `Gemfile`, `Gemfile.lock`, `.ruby-version`/`Dockerfile` (Ruby 3.1.7)

**Why it's an issue:** `bundle-audit` reports more than 150 advisories. The structural problem is that **Rails 7.0 and Ruby 3.1 are both end-of-life**. Most current Rails advisories only ship fixes for 7.2/8.0/8.1, so 7.0.8.5 can't be patched in place. These are the ones this app actually reaches:

| Gem (locked) | Advisory | Why it matters here |
|---|---|---|
| activestorage 7.0.8.5 | **Critical**: arbitrary file read/write in image analysis; **High**: file read/RCE in previews/analysis/variant processing; several path traversal/DoS issues | The app stores uploads with Active Storage and processes them (vips `GenerateImageVariants`). A malicious image uploaded by any staff account, or a stolen one, is analysed on the server. |
| image_processing 1.12.2 | **Critical** ×2: code execution through operation dispatch / option names | Used for `resize_to_limit` on uploaded images. |
| rack 2.2.14 | **High** ×9: unbounded multipart/urlencoded body parsing (memory DoS), `params_limit` bypass, … | Reachable **without authentication** on every endpoint (e.g. `POST /v1/reservations`). |
| actionpack 7.0.8.5 | **High**: Strong Parameters bypass in `Parameters#each_key`; cache poisoning; others | Controllers rely on `params.permit`. |
| activesupport 7.0.8.5 | **High**: DoS in `safe_constantize`; ReDoS in number helpers | See #13: user input goes to `constantize`. |
| puma 5.6.9 | **High**: PROXY protocol issues; several slow-client/DoS issues | The web server itself. Fixes need Puma ≥ 7.2.x. |
| jwt 2.7.1 | **High**: empty-key HMAC bypass | See #14. |
| websocket-driver 0.7.6 / websocket-extensions 0.1.5 | **Critical**/**High**: message corruption, memory exhaustion | `/cable` is mounted and unauthenticated (#11). |
| oj 3.14.3 | **High**: stack/heap overflows, use-after-free | The JSON parser. |
| net-imap 0.4.20 | **High**: command injection, STARTTLS stripping | IMAP retriever is configured in `application.rb`. |
| nokogiri 1.18.9, loofah, rails-html-sanitizer, crass | High/Medium: ReDoS, use-after-free, sanitizer bypasses | Transitive (mail, Action View). |
| ransack 4.1.1 | **High**: memory DoS; quadratic-time parsing | Used in model search scopes. |
| mustache 1.1.1 | **Critical**: RCE via template | Templates only come from config, so this isn't reachable today. Upgrade anyway, because it becomes reachable as soon as a template is editable. |
| faraday 1.10.3, addressable 2.8.5, mail 2.8.1, icalendar 2.10.3, sidekiq-cron 1.11.0, concurrent-ruby, msgpack, rexml, aws-sdk-s3 | Various | Patch or minor bumps. |

**How it can be used:** the unauthenticated Rack/Puma/Oj/websocket DoS issues let anyone crash or freeze the API with crafted requests. The Active Storage and image_processing issues turn "an attacker gets any staff session" (for example via #3, #6 or #9) into file read or code execution on the server.

**How to fix:**

1. **Now (no framework change needed):** run `bundle update --conservative` for the gems that have fixed versions in their current line, then run the test suite:
   `rack (~> 2.2.26)`, `faraday (~> 1.10.6)`, `jwt (~> 2.10.3)`, `net-imap (~> 0.4.24)`, `nokogiri (>= 1.19.5)`, `oj (>= 3.17.3)`, `loofah (>= 2.25.3)`, `rails-html-sanitizer (>= 1.7.2)`, `crass`, `mustache (>= 1.1.3)`, `websocket-driver (>= 0.9.2)`, `websocket-extensions (>= 0.2.0)`, `addressable (>= 2.10.0)`, `concurrent-ruby (>= 1.3.7)`, `msgpack`, `rexml (>= 3.4.2)`, `mail (>= 2.9.1)`, `icalendar (>= 2.12.2)`, `ransack (~> 4.4.4)`, `sidekiq-cron (>= 2.4.0)`, `aws-sdk-s3 (>= 1.208.0)`, `bcrypt (>= 3.1.22)`.
   Several of these are pinned with `~>` in the `Gemfile` (e.g. `jwt "~> 2.7.1"`, `oj "~> 3.14.3"`, `faraday "~> 1.10.3"`, `mustache "~> 1.1.1"`, `sidekiq-cron "~> 1.11.0"`, `icalendar "~> 2.10.3"`), so loosen those constraints first.
2. **Next:** upgrade `image_processing` to `>= 2.0.3` (a major version; check `GenerateImageVariants`) and Puma to 7.2.x or later.
3. **Planned upgrade (start now):** Ruby 3.1 → 3.3/3.4, then Rails 7.0 → 7.1 → 7.2 → 8.0/8.1. Go one minor version at a time and run `rails app:update` at each step. Rails 8 requires Ruby ≥ 3.2. Until this is done, the Active Storage advisories stay open, so findings #6 and #8 are the stopgaps that matter most.
4. Add `bundle-audit check --update` (or `bundler-audit` in CI) so new advisories fail the build.

---

## 3. [High] Login: brute force gets around the lockout, lockout can be abused, and `sleep 5` can take the API down

**Where:** [auth_controller.rb](../app/controllers/v1/auth_controller.rb) (`login`, `root`), [authenticate_user.rb](../app/interactions/auth/authenticate_user.rb)

**Why it's an issue:** there are three separate problems here.

1. **The lockout doesn't stop guessing, and it leaks the answer.** `user_blocked?` only adds an error for temporarily blocked users and returns `false`, so the password is still checked. If the guess is right, `authenticate!` resets `locked_at`/`failed_attempts`. The response contains only `temporarily_blocked` for a correct password, and also `authentication` (invalid password) for a wrong one. An attacker can keep guessing while "locked", see from the error set when they found the password, and log in on the next request because the lock was just cleared.
2. **Lockout abuse:** anyone who knows a staff email can send 10 wrong passwords and lock that account for 10 minutes, then repeat. Different error messages ("account deleted", "temporarily blocked", "invalid email or password") also reveal which emails/usernames exist.
3. **Thread exhaustion:** every failed login and failed root password runs `sleep 5`, which holds a Puma thread. Committed `puma.rb` uses 16 threads (your local uncommitted change sets it to **1**). Sending about 16 bad logins every 5 seconds (or 1, with the local change) blocks **the whole API**, including public booking. This needs no account and very little bandwidth.

**How to fix:**

- In `find_user`, if `user.temporarily_blocked?`, return the generic error **without** calling `authenticate`. Return the same message and status for unknown user, wrong password, deleted and locked accounts.
- Remove `sleep 5`. Use rate limiting instead (#8), e.g. `rack-attack` throttles per IP and per username on `/v1/auth/login`, `/v1/auth/root`, `/v1/auth/reset_password`, `/v1/auth/require_reset_password`. If you still want an artificial delay, return `429` with `Retry-After` instead of sleeping in the request thread.
- Consider exponential backoff per account combined with per-IP throttling, rather than a hard lock that anyone can trigger.

---

## 4. [High] Sidekiq Web is public whenever the basic-auth env vars are missing

**Where:** [routes.rb](../config/routes.rb), [routes_basic_auth.rb](../lib/routes_basic_auth.rb)

**Why it's an issue:** `RoutesBasicAuth` only adds `Rack::Auth::Basic` when `BASIC_AUTH_USERNAME` and `BASIC_AUTH_PASSWORD` are both set. Otherwise it logs a warning and mounts Sidekiq Web **with no authentication**. Neither variable appears in `docker-compose.yml`, so a deploy can easily end up without them.

**How it can be used:** anyone can open `https://api…/sidekiq` and:

- read job arguments (reservation IDs, emails, and anything else passed to mailers or jobs);
- delete, retry or re-enqueue jobs, for example to re-send emails or re-run payment reminders;
- edit or kill cron jobs (sidekiq-cron UI). That UI also has a known XSS (sidekiq-cron < 2.4).

**How to fix:** make it fail closed. In `RoutesBasicAuth.call`, raise when the credentials are blank in production, or don't mount the app and return 404 instead. Use long random credentials. If possible, also restrict `/sidekiq` by IP/VPN at the reverse proxy. Remove the leftover `SidekiqAdminConstraint`, which always returns `true`, so it can't be re-enabled by mistake.

---

## 5. [High] Production database dumps sit in the project folder and are not git-ignored

**Where:** `backup-2026_09_15_22:13.sql` (7.2 GB) and `bkp.sql.zip` (330 MB) in the repo root. `.gitignore` only ignores `backup.sql`.

**Why it's an issue:** these dumps contain all customer PII (names, emails, phone numbers, notes), staff password hashes and, in plaintext, every **refresh token** and **reset-password secret** (both are stored unhashed, see #16). They are unencrypted and one `git add .` away from being pushed. The folder is also bind-mounted into the containers (`.:/lpda2`), so anything with read access to the container filesystem can read them. Under GDPR, a leaked dump is a reportable breach.

**How it can be used:** whoever gets the file can log in as any user whose refresh token is still valid (tokens last 1 week) by setting the `refresh_token` cookie value. They can also use pending reset secrets, run offline cracking against bcrypt hashes, and get every customer's contact data.

**How to fix:**

- Move the dumps out of the project folder now. Store them encrypted (e.g. `gpg`/`age`) and delete them once they're no longer needed.
- Add `*.sql`, `*.sql.zip`, `*.sql.gz`, `*.dump`, `backup*` to `.gitignore`. Check `git log --all -- '*.sql' '*.zip'`; it is clean today.
- Add a `.dockerignore` (there is none) so that `.git`, `config/master.key`, `config/app.yml`, dumps, `log/`, `tmp/`, `storage/` and `coverage/` never end up in an image if the Dockerfile ever does `COPY . .`.
- Hash refresh tokens and reset secrets in the DB (#16), so a future dump doesn't contain working credentials.

---

## 6. [High] Uploaded files are served inline with any content type (stored XSS on the API origin)

**Where:** [images_controller.rb](../app/controllers/v1/images_controller.rb) `serve_image`, [image.rb](../app/models/image.rb) `create_from_param!`, [create_image.rb](../app/interactions/create_image.rb)

**Why it's an issue:** uploads are not checked for content type or size. Any file is accepted, and the public `GET /v1/images/:id/download`, `/v1/images/key/:key` and `/v1/images/p/:secret` serve it with `send_data …, type: image.content_type, disposition: "inline"`. The content type is whatever Active Storage detected from the file and filename, so `.html` and `.svg` (with `<script>`) are served as active content from the **API origin**. That is the origin where the HttpOnly `refresh_token` cookie lives.

**How it can be used:** an attacker with a staff session (stolen via #3/#9 or a low-trust staff member) uploads `evil.svg`. The image is public (e.g. a dish photo), so any admin who opens the image URL runs the script on the API origin. The script can call `POST /v1/auth/refresh_token` same-origin with the cookie attached, read the returned JWT, and act as that admin, including root actions if the admin has `can_root`. Arbitrary uploaded files also reach the vulnerable Active Storage/vips processing paths (#2).

**How to fix:**

- Validate uploads: allow only `image/jpeg`, `image/png`, `image/webp` (and `image/gif` if needed). Check the type detected by `Marcel` from the file content, not the filename. Reject anything else, including SVG. Add a maximum size (e.g. 10 MB).
- When serving, send `X-Content-Type-Options: nosniff` and `Content-Security-Policy: default-src 'none'; sandbox`, and use `disposition: "attachment"` for anything that isn't a whitelisted raster image type.
- Longer term, serve user content from a separate cookieless domain or a CDN/S3 bucket.

---

## 7. [High] Password reset and password change leave existing sessions alive; reset accepts any password

**Where:** [auth_controller.rb](../app/controllers/v1/auth_controller.rb) `reset_password`, [change_password.rb](../app/interactions/profile/change_password.rb), [user.rb](../app/models/user.rb)

**Why it's an issue:**

- Neither reset nor change revokes the user's `RefreshToken`s, so any session an attacker already has keeps working for up to a week, with a new JWT every 15 minutes.
- `reset_password` calls `secret.user.update(password: …)` and `User` has no length validation (only `has_secure_password`). The minimum length (6) is enforced only in `ChangePassword`, so a reset can set a one-character password.
- If the update fails, `reset_password` calls the non-existent `render_record_errors`, which raises a 500.
- `reset_password` doesn't check the user's status, so a pending secret still works for an `inactive` user.
- "Root mode" (`root_at`) is stored on the user, not the session, so a stolen session also gets root while the real admin is elevated.

**How it can be used:** an admin notices suspicious activity and resets their password, but the attacker's stolen refresh cookie keeps working. Weak passwords make online guessing (#3) easier.

**How to fix:**

- After a successful reset or change, run `user.refresh_tokens.not_expired.update_all(expires_at: Time.zone.now)`. Keep the current session only on change-password, if you want.
- Move password rules into `User`: `validates :password, length: { minimum: 10 }, allow_nil: true`, optionally with a breached-password check. Raise `min_password_length` to at least 10.
- Fix `render_record_errors` → `render_unprocessable_entity`. Reject non-`active` users in `reset_password`.
- Store root elevation per refresh token/session (e.g. `refresh_tokens.root_at`) instead of per user.

---

## 8. [High] No rate limiting anywhere: fake bookings, email spam and expensive endpoints

**Where:** the whole app (there is no `rack-attack` or equivalent). The most exposed endpoints are below.

**Why it's an issue / how it can be used:**

| Endpoint | Abuse |
|---|---|
| `POST /v1/reservations` | A script creates many reservations with random names/emails. This fills turns and table types that need payment (`AvailableSeatsForReservationTurnAndPgroup`), spoils the admin view, and makes the restaurant send confirmation emails **to any address the attacker chooses**. `notes` has no length limit and is included in the confirmation email, so the restaurant's mail domain becomes a spam relay, which hurts its sender reputation. |
| `POST /v1/reservations/:secret/resend_confirmation_email` | Email bombing a customer; also burns SMTP quota. |
| `POST /v1/auth/require_reset_password` | Flooding a staff member's inbox with reset emails. |
| `POST /v1/auth/reset_password`, `PATCH /v1/profile/email` | Brute-force attempts (see #9). |
| `GET /v1/images/:id/download/:variant` | Public; triggers vips image processing on first request. |
| `GET\|POST /v1/stripe/receive_event` | Unauthenticated, and **GET** is allowed. Each call triggers `Stripe::Event.retrieve`, using up the Stripe API rate limit. |
| `GET /health_check/all` | Public; runs DB, migrations, cache and **SMTP** checks (30 s timeout), which holds threads. |
| `GET /v1/reservations/:secret?reload_payment=true` | Triggers a payment-gateway API call each time. |

**How to fix:**

- Add `rack-attack` with throttles per IP (and per email/secret where it makes sense). Suggested starting limits: login 5/min/IP and 10/hour/username; reservation create 5/hour/IP and 3/day/email; resend email 3/hour/secret; reset request 3/hour/email; health_check limited to internal IPs.
- Validate `notes` length (e.g. 500 chars) and other free-text fields in `PublicCreateReservation`.
- Consider a CAPTCHA (hCaptcha/Turnstile) on public reservation creation.
- Allow only `POST` on `/v1/stripe/receive_event` and verify the `Stripe-Signature` header with `Stripe::Webhook.construct_event(payload, sig_header, endpoint_secret)`. Use the verified event directly instead of re-fetching, and stop echoing `params` in the response.
- Restrict `/health_check/*` to localhost or the internal network, or have the public route run only the `database` check.

---

## 9. [Medium] Email can be changed without the password, and the OTP can be brute-forced

**Where:** [profile_controller.rb](../app/controllers/v1/profile_controller.rb), [change_email.rb](../app/interactions/profile/change_email.rb)

**Why it's an issue:** changing the account email only needs a valid session plus a 6-digit OTP sent to the **new** address, which the attacker controls. The current password isn't asked for. `drift_behind: 900` accepts about 31 time steps, there is no limit on attempts, and a used code isn't marked as used.

**How it can be used:** someone with a short-lived stolen JWT (e.g. via #6) changes the email to their own address, then uses "forgot password" to take over the account permanently. That turns a 15-minute token leak into full account takeover.

**How to fix:** require `current_password` in `PATCH /v1/profile/email`. Limit OTP attempts (e.g. 5 per code, then invalidate). Shrink the window, e.g. `drift_behind: 300`. Pass `after:` the last used timestamp so a code can't be reused. Revoke other sessions after the email changes. The notification to the old address already exists; consider adding an "undo" link to it.

---

## 10. [Medium] Webhooks log or store whole request headers and echo params back

**Where:** [stripe_controller.rb](../app/controllers/v1/stripe_controller.rb), [nexi_controller.rb](../app/controllers/v1/nexi_controller.rb), [receive_order_outcome.rb](../app/interactions/nexi/receive_order_outcome.rb)

**Why it's an issue:**

- `Rails.logger.warn "...#{params.inspect}, headers: #{request.headers.inspect}"`: `Headers#inspect` dumps the Rack env, including `Cookie`, `Authorization` and proxy headers. `filter_parameter_logging` does not apply to this.
- The Nexi handler stores `request.headers.to_s` in `OrderOutcomeRequest` and in `Log::ReservationEvent.payload`.
- The Stripe endpoint returns `params.permit!.to_h` in its response.

**How it can be used:** anyone who can read logs or the DB (log shipping, backups, a support person) gets session material and payment callback details.

**How to fix:** log only an allow-list (event id, `codTrans`, `esito`, remote IP, `Content-Type`). Store only `request.headers.to_h.slice("Content-Type", "User-Agent", "X-Forwarded-For")`, never the whole env. Return just `{ status: "ok" }`.

---

## 11. [Medium] Action Cable has no authentication and accepts any origin

**Where:** [connection.rb](../app/channels/application_cable/connection.rb), [reservations_channel.rb](../app/channels/reservations_channel.rb), [application.rb](../config/application.rb) (`allowed_request_origins = [%r{http://*}, %r{https://*}]`), [production.rb](../config/environments/production.rb) (`disable_request_forgery_protection = true`)

**Why it's an issue:** `/cable` is mounted. It's an "internal" route, so `rails routes` doesn't list it. Anyone from any website can subscribe to `ReservationsChannel` and receive every reservation create/cancel/update/delete event in real time. It is also the entry point for the websocket-driver DoS advisories (#2).

**How it can be used:** a competitor or scraper can watch booking volume and timing, and the reservation IDs can be correlated with other leaks. The socket can also be used as a DoS vector.

**How to fix:**

- In `ApplicationCable::Connection#connect`, authenticate with the JWT (e.g. passed as a query param or `Sec-WebSocket-Protocol`) via `Auth::AuthorizeApiRequest`, and call `reject_unauthorized_connection` on failure.
- Set `allowed_request_origins` to the exact frontend origins and remove `disable_request_forgery_protection`.

---

## 12. [Medium] CORS and cookie settings are too permissive for production

**Where:** [cors.rb](../config/initializers/cors.rb), `config/app.example.yml` (`cors_origins`, `cookie_same_site: None`), [reservations_controller.rb](../app/controllers/v1/reservations_controller.rb) (`PUBLIC_CREATE_COOKIE`)

**Why it's an issue:**

- `rack-cors` turns bare hostnames such as `laportadacqua.com` and `localhost` into "any scheme" patterns. Production therefore allows `http://laportadacqua.com`, `http://localhost`, `http://localhost:4250`, etc. to make **credentialed** requests. Any page on a plain-HTTP origin (open to man-in-the-middle) or a local dev server on a visitor's machine can call the API with their cookies.
- `public_data` returns the reservation linked to the `reservation_created` cookie (email, phone, secret), and `refresh_token` uses `SameSite=None`.
- The `reservation_created` cookie has no `secure` or `same_site` attribute.

**How to fix:** in production, use only exact `https://` origins (e.g. `https://laportadacqua.com`, `https://www.laportadacqua.com`) and move localhost entries to development. Use `SameSite=Lax` (or `Strict`) for `refresh_token` if the frontend is same-site with the API. Set the reservation cookie with `secure: Rails.env.production?, same_site: :lax, httponly: true`.

---

## 13. [Medium] User input is passed to `constantize`

**Where:** [images_controller.rb](../app/controllers/v1/images_controller.rb) `record`, [create_image.rb](../app/interactions/create_image.rb), [search_images.rb](../app/interactions/search_images.rb) (reachable **unauthenticated** via `GET /v1/images?record_type=…`)

**Why it's an issue:** `params[:record_type].titleize.gsub(...).constantize` loads any constant the caller names. Today it is mostly limited by the following `.find`/`.images` calls, but this is the classic "unsafe reflection" pattern:

- any authenticated user can attach images to any model that has `images`/`image=`;
- it is directly affected by the `safe_constantize` DoS advisory (#2);
- it becomes dangerous as soon as someone adds a call on the class.

**How to fix:** use an allow-list:

```ruby
IMAGE_RECORD_TYPES = {
  "menu/dish" => Menu::Dish, "menu/category" => Menu::Category, "table_type" => TableType,
}.freeze
klass = IMAGE_RECORD_TYPES[params[:record_type].to_s.underscore] or return render_error(status: 400, ...)
```

Related public endpoint: `GET /v1/images` searches `Image.all`, so it also lists **deleted** images. Use `Image.visible` there.

---

## 14. [Medium] JWT key handling: blank key check missing, key shared with other uses, algorithm implicit

**Where:** [json_web_token.rb](../app/interactions/auth/json_web_token.rb), [required_configs_check.rb](../config/initializers/required_configs_check.rb), [user.rb](../app/models/user.rb) (`crypt`)

**Why it's an issue:**

- Tokens are signed with `Rails.application.credentials.secret_key_base`. The boot check only rejects `nil`, but jwt 2.7.1 treats a missing or empty HMAC key as `""` (advisory in #2). If production ever gets an empty value (e.g. a misconfigured `SECRET_KEY_BASE` or credentials file), **anyone can forge a token for any user**.
- The same secret also encrypts cookies and, truncated to 32 bytes, OTP keys. Reusing one key for different purposes means a weakness in one use affects the others.
- `JWT.decode` relies on the library default (`HS256`) rather than pinning the algorithm.

**How to fix:**

- Upgrade jwt (#2).
- Derive a dedicated key: `Rails.application.key_generator.generate_key("jwt-auth-v1", 64)`. Do the same for OTP encryption instead of slicing `secret_key_base`.
- Decode with `JWT.decode(token, key, true, algorithm: "HS256", required_claims: ["exp"])`.
- Change the boot check to `.blank?`.

---

## 15. [Medium] Compose defaults to `RAILS_ENV=development`, which exposes dev-only routes and error pages

**Where:** `docker-compose.yml` (`RAILS_ENV: ${RAILS_ENV:-development}`), `config/puma.rb` (`environment ENV.fetch("RAILS_ENV") { "development" }`)

**Why it's an issue:** if the production `.env` doesn't set `RAILS_ENV`, the app silently runs in development mode. In that mode:

- full stack traces and request details are shown to anyone (`consider_all_requests_local`);
- `health_check` includes errors in its response;
- the **Action Mailbox conductor** (`/rails/conductor/action_mailbox/*`) is routed without authentication;
- `force_ssl` and other production-only settings are off.

**How to fix:** in `docker-compose.prod.yml`, set `RAILS_ENV: production` explicitly. Make the app refuse to boot in development when a production-only marker is set, or simply remove the development defaults from the compose and Puma files used in production. Also stop requiring frameworks you don't use (Action Mailbox, Action Text) by replacing `require "rails/all"` with the individual railties you need.

---

## 16. [Low] Hardening items

- **Tokens stored in plaintext:** `refresh_tokens.secret` and `reset_password_secrets.secret` are stored as-is (and `refresh_tokens.secret` isn't unique-indexed). Store `SHA256(secret)` and look tokens up by digest, so DB dumps and read-only SQL access don't give working credentials (#5).
- **Admin authorization is all-or-nothing:** any `active` staff user can read and export all customer PII and edit contacts, public messages, holidays, menu and images. Only some actions need root. Consider roles, or at least require root for exports and user-facing content (`public_messages`, `contacts`, `settings`). `require_root` also returns early when `current_user` is blank, so it depends on `authenticate_user` running first; make it render 401 in that case instead.
- **Active Storage routes are only blocked by accident:** they are drawn after the `match "*unmatched"` catch-all, so they're unreachable. That includes the unauthenticated `POST /rails/active_storage/direct_uploads`. It also means `Image#url` (`rails_blob_url`) returns links that 404. Set `config.active_storage.draw_routes = false` (and stop exposing `url`), or protect `ActiveStorage::DirectUploadsController` explicitly, so reordering routes can't open anonymous uploads.
- **Host header:** `config.hosts = Config.app[:origins]` is `nil` because the setting is commented out, which disables host authorization. Set it to the API hostnames.
- **TLS:** make sure `force_ssl: true` is set in the production `app.yml` and add HSTS (`config.ssl_options = { hsts: { subdomains: true, preload: true } }`).
- **`SearchReservations#order`** passes a raw string to `.order` after checking only the first word. Rails' raw-SQL guard currently blocks injection, but map the input to an allow-listed column and direction instead.
- **`ImagesController#update`** calls `render_unprocessable_entity` without `return`, then `show`. That causes a `DoubleRenderError` (500) and the error response is lost.
- **Tracking pixel** (`GET /v1/images/p/:secret`) writes a DB row on every hit. Throttle it or dedupe by IP and time window.
- **Public messages, holidays and notes:** if the frontend renders any of these as HTML, a staff account can store XSS for all visitors. Make sure the frontend treats them as text.

---

## Suggested order of work

1. **Today:** #1 (Nexi MAC + server-side verification), #4 (Sidekiq fail-closed), #5 (move/encrypt dumps, `.gitignore`, `.dockerignore`), #15 (explicit `RAILS_ENV=production`).
2. **This week:** #3 + #8 (`rack-attack`, remove `sleep`, fix lockout logic), #2 step 1 (in-range gem bumps), #6 (upload allow-list + safe serving headers), #7 (revoke sessions, password rules).
3. **Next sprint:** #9–#14, #2 steps 2–4 (image_processing/Puma, then the Ruby/Rails upgrade path, plus `bundle-audit` in CI).
4. **Backlog:** #16.
