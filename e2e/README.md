# ntppool E2E tests

Playwright end-to-end tests that drive the site as a logged-in user
without going through Auth0. Login works by minting a real session token with
the api-e2e binary's `api e2e session` command (reached through
`NTP_API_CLI`), then setting it as the browser `npuid` session cookie.

**Dev only.** Before minting a session, global setup requires the API's
database-backed `environment` setting and the public and manage sites'
`X-NTPPool-Environment` response headers to all report `devel`. The `api e2e`
commands repeat the check: they refuse to run unless `deployment_mode` and the
database `environment` are both devel.

## Install

```sh
npm install
npx playwright install chromium
```

## The stack

The suite runs against a throwaway compose stack in `e2e/stack/` (postgres,
API, Perl app, Caddy). Start it with `e2e/stack/up` and run the suite with
`e2e/stack/test`; `e2e/stack/down` removes it. The stack sets all `NTP_*`
values itself (defaults in `lib/target.ts`), so no `.env` is needed. It uses
`*.ntppool.test` names behind Caddy's own CA, so the browser ignores HTTPS
errors. It answers as stripe-gw with a stub and skips the Stripe checkout
spec, unless it was started with `E2E_STRIPE=1` (see "Real Stripe on the
stack").

The API comes from the image pinned in `e2e/stack/api-image` (and, for CI, in
`.woodpecker/e2e.yaml`; the two must match). It has to be
`harbor.ntppool.org/ntporg/api-e2e`, the API's E2E fixtures build, at a
`sha-…` (main) or `x.y.z` (release) tag. The `api` and `api-dev` images don't
have the `api e2e` commands, and `api-e2e` is never deployed. The pinned image
must also know the `website` service type: every stack creates an `e2e-website`
service (`seed website-key`) and starts the Perl app with its key as
`capi_service_key`, which it sends with `SystemService/GetSettings`.
Playwright uses the same key through `NTP_SETTINGS_TOKEN_FILE`. Set that
variable to a settings-read credential file when running outside the stack
against an API that requires authentication for `GetSettings`.

The API image also needs `stripe_gw_token_file` support. Each stack generates
one random client key and mounts it for the API, Perl app and Playwright.
The stub requires a bearer header. Real Stripe runs need a stripe-gw image
that accepts `CLIENT_KEYS_FILE` (0.13.0 or later); `stack/stripe-gw-start`
runs it with workload tokens off, in enforce mode.
`tests/stripe-gw-auth.spec.ts` checks that either one answers 401 without
the key.

The stack also runs the connector OAuth browser tests, against a test-only
Auth0 server (`stack/auth0-stub`) that answers under the proxy's name,
`https://proxy`. They check the API and Perl logs and collected traces under
`e2e/test-logs/` for OAuth data, so they run only against the stack (local
and CI), not with another `E2E_TARGET`.

## Real Stripe on the stack

`E2E_STRIPE=1 e2e/stack/up` runs the real stripe-gw (the image pinned in
`e2e/stack/stripe-gw-image`) against the Stripe test sandbox, with
`stripe listen` forwarding the sandbox's webhooks to it. `e2e/stack/test`
then runs `tests/stripe-checkout.spec.ts` too: `test` follows the mode the
stack was started in (`e2e/stack/.state/stripe`) and refuses an
`E2E_STRIPE` that disagrees. `e2e/.env` can't set it.

It needs a restricted test-mode key that only e2e uses. In the Stripe
dashboard (test mode, the shared sandbox), create a restricted key, valid
for at least six months, with these permissions and nothing else:

| Resource | Access | Used by |
|---|---|---|
| Products | Read | stripe-gw's plan list |
| Prices | Read | stripe-gw's plan list |
| Customers | Write | stripe-gw (search, create, email update); the specs' customer edit, and the delete after a passing test |
| Checkout Sessions | Write | stripe-gw (create, list, expire) |
| Subscriptions | Write | stripe-gw (create, list, cancel); the specs' reads |
| Invoices | Write | stripe-gw (preview, finalize, send, hold, list); the specs (finalize, pay, read) |
| Promotion codes | Write | stripe-gw reads them; the specs create one |
| Coupons | Write | stripe-gw reads them; the specs create one and `stripe-sweep` deletes it |
| Customer portal | Write | stripe-gw's billing portal sessions |
| Debugging tools (the Stripe CLI) | Write | `stripe listen` |

A key made before the invoice specs lacks Invoices, Promotion codes and
Coupons: edit its permissions in the dashboard (the key itself doesn't
change, so `stripe-key` needn't run again). The specs pay an invoice with the
test card through the API (they attach it to the customer first); if Stripe
refuses that with a permissions error, the key also needs PaymentIntents
(Write) or PaymentMethods (Write).

Then run `e2e/stack/stripe-key`: it asks for the key, the billing portal
configuration (the `bpc_` ID in Vault `kv/ntppool/devel/stripe`, field
`upgrade_portal_configuration`) and the key's expiry date, and stores them
in the macOS keychain (service `ntppool-e2e-stripe`). `--ci` also writes
them as the Woodpecker repo secrets. Elsewhere, set `STRIPE_SECRET_KEY`,
`STRIPE_UPGRADE_PORTAL_CONFIGURATION` and `STRIPE_KEY_EXPIRES` in the
environment of `up` and `down`. `up` fails once the key has expired and
warns in its last two weeks.

`stripe listen` forwards the events stripe-gw acts on: `checkout.session.completed`,
`customer.subscription.*`, the `invoice.*` events that report an invoice
(`finalized`, `paid`, `voided`, `marked_uncollectible`, `updated`, `deleted`)
and `customer.created`, `updated` and `deleted`. Add an event to
`e2e/stack/stripe-listen` when stripe-gw starts reading it.

Everything stripe-gw creates carries the metadata `e2e_stack=<stack id>`
(printed by `up`; it starts with the UTC time), and so do the coupons and
promotion codes the specs create. `e2e/stack/down` cancels the stack's
subscriptions and deletes its coupons before removing the stack
(`e2e/stack/stripe-sweep`); a weekly CI run (cron `e2e-stripe-weekly`) does
the same for tagged subscriptions and coupons older than two days. Deleting a
coupon ends its promotion codes; Stripe has no way to delete a promotion
code, so the dashboard keeps the dead ones.

A real-Stripe test that passes deletes the Stripe customers it created, after
its assertions and its subscription cancel (the `stripeCustomers` fixture in
`lib/fixtures.ts`). It finds each customer through the API, as the
`stripe_customer_id` of the account it billed, and deletes it only when the
customer's `e2e_stack` metadata is the stack's id; any other value fails the
test. A test that fails, times out or skips partway keeps its customers so
they can be inspected in the dashboard; the test's annotations in the report
name them. The sweep doesn't delete customers, since it can't tell which tests
passed, and nothing deletes invoices: find leftovers in the dashboard by the
`e2e_stack` metadata (a customer has it; an invoice shows its customer). To
list the live tagged subscriptions and the coupons without removing them:

```sh
STRIPE_SECRET_KEY=$(security find-generic-password -s ntppool-e2e-stripe -a secret_key -w) \
  docker run --rm -e STRIPE_SECRET_KEY -v "$PWD/e2e/stack:/stack:ro" alpine:3.22 \
  sh /stack/stripe-sweep --dry-run --older-than 0d
```

### The real-Stripe specs

`tests/stripe-checkout.spec.ts` buys plans through Stripe Checkout (including
a promotion code). The "real Stripe" block of `tests/vendor-invoice.spec.ts`
invoices a vendor account: an external recipient with a discount, a double
confirm, a refused Checkout after an invoice, a negotiated quantity, paying
the first invoice and then approving the zone, a zero balance after a 100%
discount, a draft finalized in Stripe, and a Dashboard edit of the
billing email. They skip unless the stack started with `E2E_STRIPE=1`, and the
specs that read the stub's fixed answers skip when it did.

`e2e/stack/test` gives the Playwright container the e2e key
(`STRIPE_SECRET_KEY`, read from the keychain like `up` does) and the stack id
(`E2E_STACK_ID`) of a real-Stripe stack, never of a stub stack. `lib/stripe.ts`
calls the sandbox with `fetch`, not Playwright's request fixture, so the key
can't reach a trace. The tests wait for webhooks (stripe-gw reports a paid
invoice or an edited customer to the API) by reloading the zone page or the
vendor overview for up to 90 seconds; a wait that runs out says the webhook may not have arrived.
Each test cancels its subscription when it ends, and a passing test then
deletes its customer.

In CI the Stripe steps run on a manual pipeline with `E2E_STRIPE=1`, on the
weekly cron, and on pushes to `main` that touch Stripe-related paths.

## Configuration

The stack sets these; an explicitly set variable wins over the defaults in
`lib/target.ts`.

- `E2E_TARGET` — `stack`, the only target.
- `NTP_BASE_URL` — site under test (`https://web.ntppool.test`).
- `NTP_MANAGE_URL` — authenticated management site
  (`https://manage.ntppool.test`). This is a separate site from
  `NTP_BASE_URL`, so `lib/auth.ts` has no fallback of its own.
- `NTP_INTERNAL_API_URL` — base URL of the internal Go API
  (`http://api:4211/int/rpc`), for API reads (`GetSettings`, `GetServer`,
  `GetAccountAuditLogs`, `GetAccount`). Must include the `/int/rpc` prefix the
  ConnectRPC services are mounted under, with no trailing slash. The harness
  appends the procedure path.
- `NTP_API_CLI` — command prefix that runs the api-e2e binary for test
  sessions and fixtures. See "Reaching the API CLI".
- `NTP_SCORES_TEST_IP` — the server for the public score/graph specs (the one
  server `stack/seed.sql` creates). The isolated server-management specs
  allocate their own addresses and don't accept an existing server or
  caller-selected IP.
- `E2E_STRIPE` — `1` on a stack started with `E2E_STRIPE=1` (real stripe-gw,
  Stripe sandbox); empty otherwise. `stack/test` sets it from the stack's mode.
  `STRIPE_SECRET_KEY` and `E2E_STACK_ID` come with it, for the real-Stripe
  specs.
- `NTP_SKIP_STRIPE_CHECKOUT` — set to any value to skip
  `tests/stripe-checkout.spec.ts`. That spec buys a real subscription in the
  Stripe sandbox, so it needs outbound access to `checkout.stripe.com` and the
  real stripe-gw. The stack sets it unless it was started with `E2E_STRIPE=1`.

## Reaching the API CLI

Test sessions and fixtures come from `api e2e` subcommands that are
only compiled into the api-e2e image (build tag `e2efixtures`). The harness
runs them through `NTP_API_CLI`: it splits the value on whitespace, starts it
without a shell from the `e2e/` directory, appends the subcommand, writes a
JSON request on stdin and reads one JSON object from stdout. The stack copies
the binary out of the pinned API image and sets `NTP_API_CLI` to it
(`/apibin/api` in the Playwright container, `$PWD/apibin/api` in CI); the
child inherits `deployment_mode` and the database settings.

- `api e2e session` only accepts emails at `example.com`, `example.net`,
  `example.org` and `ntppool.test`, whether the user is new or existing.
  It creates a new user named with the run's tag (see "Runs and cleanup");
  an existing email fails unless the request sets `existing_user`
  (`opts.existingUser` in `loginAs`), which only works for a user the same
  run created. Use `uniqueTestEmail()` for new users.
- The login preflight in global setup catches a CLI pointed at a different
  database than the site under test, because the minted session won't log in.

## Runs and cleanup

Global setup generates a run ID, prints `e2e run <id>` and sets
`E2E_RUN_ID`; it refuses to start if `E2E_RUN_ID` is already set. Every user
`api e2e session` and `api e2e fixture create` create for the run is named
`E2E run <id>`.

Global teardown runs `api e2e run finish` for that ID. In one transaction the
API schedules the run's users for deletion through the normal user deletion
task (they're purged 7 days later) and deletes their sessions, then teardown
prints `flagged_users`, `already_pending`, `deleted_sessions`,
`canceled_subscriptions` and `reset_zones`. Teardown also runs after a failed
global setup and after the first Ctrl-C. If it fails, the run fails.

`run finish` also cleans up what a checkout leaves behind. Before it schedules
the users it cancels the run's unfinished Stripe subscriptions through
stripe-gw (nothing happens when there are none), and in the transaction it
moves the run's Approved vendor zones back to Pending so account deletion can
remove them 7 days later.

Trace zips in `test-results/` and `playwright-report/` hold `npuid` session
cookies. Those sessions stop working when the run finishes.

If teardown never ran (the process was killed), finish the run by hand with
the printed ID, or remove the stack with `e2e/stack/down`. The scripts here
and under "Fixtures" need `NTP_API_CLI` and the stack's database settings, so
run them in the stack's Playwright container. Finishing a run twice is
harmless:

```sh
node --input-type=module - "<run id>" <<'NODE'
import "dotenv/config";
import { runApiCli } from "./lib/apicli.ts";

const runId = process.argv[2];
if (!runId) throw new Error("missing run ID");
const result = await runApiCli(
  "e2e run finish",
  ["e2e", "run", "finish"],
  { run_id: runId },
  runId,
  process.cwd(),
);
if (result.run_id !== runId) throw new Error("run finish returned a different run ID");
console.log(result);
NODE
```

## Fixtures

The verification, deletion, netspeed, scores-context, staff-search,
staff-server-edit, monitor-badges and vendor-coverage specs use
`api e2e fixture create` and `api e2e fixture cleanup`. A command failure is a
setup failure; the tests don't skip.

Each create call owns a fresh ordinary user, a private account, zero to four
servers, at most one monitor and at most one subscription, and needs at least
one of them.
Fresh accounts can add servers; `can_add_servers` turns false after two active
unverified servers (scheduled servers don't count as active for that check).
Servers use `198.51.100.0/24`, `203.0.113.0/24` and `2001:db8::/32`; monitors
use `192.0.2.0/24` and `2001:db8::/32`. Allocation locks and uniqueness checks
cover active attempts. Server fixtures seed no score rows, log-score rows or
monitor-review rows, and both publication flags are off.

A server seed can name a `zone` (for example `de`). The server joins that
zone and its parents up to `.`, and the create response lists them in
`zones`, root first. Without a `zone` the server is in no zone and `zones` is
empty. Zoned fixture servers stay out of DNS and zone counts because they
have `in_pool = 0` and score 0, but they do show up in staff `zone:`
searches while they exist. Cleanup removes their zone rows. An unknown zone
fails the create with "fixture zone does not exist".

That initial state keeps fixtures out of the normal monitor and selector
queues, but it isn't a permanent no-probe barrier. A concurrent devel monitor
admin status update to active/testing can insert score rows for all undeleted
servers of the same address family, including these reserved addresses. Use a
quiesced devel monitor environment or verified egress policy when a strict
no-probe guarantee is required.

A fixture monitor is an IPv4 row, an IPv6 row, or both sharing the TLS name
`fixture-<attempt>.devel.mon.ntppool.dev`. Each row starts as `pending` (the
default), `testing`, `active` or `paused`, with no API key, so it can't
connect and starts with no score rows. Non-pending fixture monitors count
toward the devel account and global monitor limits while they exist. Two
things give a fixture monitor score rows, and cleanup then refuses: the
monitor admin status control (moving it to testing or active), and any
server added or restored on devel while the fixture monitor is `testing` or
`active`. The suite only creates `pending` and `paused` fixture monitors;
don't use the status control on them. If cleanup refuses because of a
candidate row that was never scored, remove those rows for the attempt's
monitors and clean up again (read the monitor IDs from the
`fixture-cleanup-failures` attachment):

```sql
DELETE FROM server_scores
 WHERE monitor_id IN (<monitor ids>) AND status = 'candidate' AND score_ts IS NULL;
```

A subscription seed adds one `account_subscriptions` row to the fixture
account: status `active`, name `E2E fixture`, the requested `max_zones` and
`max_devices`, optionally `quantity` and `tiered` (both or neither; the
harness sends them only when set), and `stripe_subscription_id`
`e2e_<attempt_id>`. The account's `stripe_customer_id` stays empty. The
harness sends the `subscription` key only for a seed that has one, because an
API image from before the seed rejects unknown fields. Neither the account
nor the user deletion task removes subscription rows, and the row's account
foreign key doesn't cascade, so don't combine the seed with account or user
deletion flows.

Cleanup uses the attempt ID recorded before create. It deletes only the
fixture's recorded server and monitor IDs and the servers' related rows,
clears any scheduled deletion with the server rows, deletes the subscription
row whose `stripe_subscription_id` is `e2e_<attempt_id>`, and leaves the
generated user/account plus the fixture tombstone as inert identities. It
never deletes subscriptions by account. It refuses, and leaves the attempt
uncleaned, when a recorded server or monitor or the seeded subscription has
moved to another account, or a fixture monitor has score, log-score or
API-key rows.
Cleanup is idempotent. Cleaning an unknown attempt creates a tombstone, so a
delayed create with that ID can't add data. If a test loses the create
response or teardown fails, run this from `e2e/` in the stack's Playwright
container. Replace the example UUID with the attempt printed in the failure.
The script sends only `attempt_id`, and calls the harness's own `runApiCli`, so `NTP_API_CLI` is
split the same way as in tests (zsh doesn't word-split `$NTP_API_CLI` in a
shell command).

```sh
node --input-type=module - 00000000-0000-4000-8000-000000000000 <<'NODE'
import "dotenv/config";
import { runApiCli } from "./lib/apicli.ts";

const attemptId = process.argv[2];
if (!attemptId) throw new Error("missing attempt ID");
const result = await runApiCli(
  "e2e fixture cleanup",
  ["e2e", "fixture", "cleanup"],
  { attempt_id: attemptId },
  attemptId,
  process.cwd(),
);
if (result.attempt_id !== attemptId) throw new Error("cleanup returned a different attempt ID");
console.log(`cleaned ${attemptId}; deleted_servers=${result.deleted_servers} deleted_monitors=${result.deleted_monitors} deleted_subscriptions=${result.deleted_subscriptions}`);
NODE
```

Cleanup finds a seeded subscription only by its `stripe_subscription_id`,
`e2e_<attempt_id>`. If that column is edited by hand, cleanup locks and
deletes nothing, then tombstones the attempt, which can't be cleaned again.
The active row stays behind, and the harness fails the cleanup because it
requires exactly one deleted subscription. To find leftover seeded rows, list
`e2e_` rows on accounts whose attempt is already cleaned, then delete them by
ID:

```sql
SELECT s.id, s.stripe_subscription_id, f.attempt_id
  FROM account_subscriptions s JOIN e2e_fixtures f ON f.account_id = s.account_id
 WHERE s.stripe_subscription_id LIKE 'e2e\_%' AND f.cleaned_on IS NOT NULL;
DELETE FROM account_subscriptions WHERE id IN (<subscription ids>);
```

## Run

From `e2e/`, with the stack started by `stack/up`. `stack/test` passes its
arguments to `npx playwright test` in the stack's Playwright container:

```sh
stack/test                 # the whole suite, headless
stack/test --grep @smoke
```

List the tests without running them (no stack needed):

```sh
npx playwright test --list
```

For the acceptance set, run with retries disabled, then repeat the
fixture-dependent specs so the second run allocates and cleans fresh
attempts:

```sh
npm run test:unit
npm run typecheck
npx playwright test --list
stack/test tests/server.spec.ts tests/server-verification.spec.ts tests/server-deletion.spec.ts tests/server-netspeed.spec.ts tests/server-scores-context.spec.ts tests/staff-search.spec.ts tests/staff-server-edit.spec.ts tests/monitor-badges.spec.ts tests/vendor-coverage.spec.ts --project=manage --retries=0
stack/test tests/server-verification.spec.ts tests/server-deletion.spec.ts tests/server-netspeed.spec.ts tests/server-scores-context.spec.ts tests/staff-search.spec.ts tests/staff-server-edit.spec.ts tests/monitor-badges.spec.ts tests/vendor-coverage.spec.ts --project=manage --retries=0
stack/test tests/scores.spec.ts --project=web --retries=0
stack/test tests/monitor-config.spec.ts --project=manage --retries=0
```

Ordinary suite runs keep the retries configured in `playwright.config.ts`.
Acceptance reports count passed, failed, retried, skipped, did-not-run and
teardown failures separately.

## Saving validation-run logs

Playwright clears its `outputDir` (`test-results/`) at the start of every run,
so a second run deletes the first run's output and can even unlink the log
it's currently writing. When a run's output needs to survive past the next
run — a coverage/validation pass, for example — redirect it into
`e2e/test-logs/` instead, which is gitignored and never touched by Playwright:

```sh
mkdir -p test-logs
stack/test --project=manage --reporter=list > test-logs/run-1.log 2>&1
```

## How login works

`lib/auth.ts`:

- `mintSession(email, opts?)` — runs `api e2e session` through `runApiCli`
  (`lib/apicli.ts`) with `{ email, run_id, existing_user, grant_staff,
  grant_vendor_admin, grant_monitor_admin }` on stdin and returns
  `session_token`. `opts.existingUser` mints another session for a user an
  earlier mint in the same run created, for example to log back in after logout.
  With it, `opts.revokeStaff` (`revoke_staff`, sent only when set) also takes
  the user's support_staff privilege away.
- `loginAs(context, email, opts?)` — mints a session and sets the `npuid`
  cookie. The cookie attributes mirror the Perl side
  (`lib/NTPPool/Control.pm` and `lib/NTPPool/Control/Login.pm`): value
  `"{session_token};{unix_seconds}"`, path `/`, `secure`, `httpOnly`,
  `SameSite=Lax`, domain = the `NTP_BASE_URL` host. `opts.grantStaff` /
  `opts.grantVendorAdmin` / `opts.grantMonitorAdmin` mint a staff /
  vendor-admin / monitor-admin user (dev-only, via the command's `grant_staff` /
  `grant_vendor_admin` / `grant_monitor_admin` flags) for the staff and
  monitor-admin-gated specs.
- `uniqueTestEmail(prefix?)` — fresh per-run email so each run gets an
  isolated new user.

## Coverage

Specs are named for the area they cover; see `e2e/tests/`.
Staff specs rely on the `grant_staff` / `grant_vendor_admin` flags of
`api e2e session`; `monitor-config`, `monitor-badges` and
`monitor-config-editor` use `grant_monitor_admin`.

`monitor-config-editor` edits the default monitor config (the
`settings-v4.system` and `settings-v6.system` rows) and the `mixed-*` monitors
seeded in `stack/seed.sql`, whose two rows it gives different log levels (no
RPC can create that state). `seed.sql` creates these rows with an empty
config; the spec holds the configs it starts from and writes them with
`api e2e monitor-config set` in a `beforeAll`, so it runs again on a used
stack. Saving a level makes the rows uniform, so the defaults tests run in
order.
Selectors are derived from the templates.

The suite has no DB verification layer — there is no read-only Postgres
connection anywhere in `e2e/`. State is confirmed through the UI (a fresh page
read, as in `cancelAccountDeletionAsStaff` in `lib/accounts.ts`) or through
authorized API calls, never by querying the database directly.
