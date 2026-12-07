import type { Locator, Page } from "@playwright/test";
import { accountFormUrl } from "../lib/accounts";
import { installSession, loginAs, mintSession, uniqueTestEmail } from "../lib/auth";
import { expect, monitorFamily, test, type Fixture } from "../lib/fixtures";
import { bust, expectCleanPage } from "../lib/helpers";
import {
  ADMIN_MONITOR_LIST_PATH,
  listMonitors,
  MONITOR_LIST_PATH,
  monitorListUrl,
  monitorUrl,
  openMonitorConfigEditor,
  saveMonitorConfig,
  updateAccountMonitorConfig,
} from "../lib/monitors";

// Account flag badges in the monitor lists.
//
// tpl/monitors/list.html renders one <h2> per account group inside
// <div class="block">, with tpl/monitors/account_flags_badge.html in it. The
// badge template renders nothing unless the viewer is a monitor admin and the
// API sent mon.account.flags, and no <small> at all when no flag is set. The
// per-account list (/manage/monitors?a=) has one group; the admin list
// (/manage/monitors/admin) has one per account, whose heading links to
// /manage/monitors?a=<token>. The per-account list redirects to
// /manage/monitors/new unless the account has a testing, active or paused
// monitor (Monitor.pm manage_dispatch), so the badge fixtures use a paused
// monitor.
//
// Badges (account_flags_badge.html):
//   .badge-success "Bypass"        monitor_enabled
//   .badge-danger  "Disabled"      registration disabled (monitor_limit -1)
//   .badge-info    "Custom Limit"  other monitor_limit override,
//                                  title "Custom monitor limit: N"
//   .badge-warning "Per-Server"    per-server override,
//                                  title "Custom monitors per server limit: N"
//
// A monitor admin can open another account's pages (IsStaff() includes
// monitor_admin, so ?a= resolves for them). The fixture's own session is an
// ordinary member. The lists can show a metrics warning when devel Prometheus
// is unavailable; these tests don't assert on it.
//
// Monitor cards, tpl/monitors/list_card.html with badges.html: an IPv4 and an
// IPv6 row sharing a TLS name make one .monitor-card whose .monitor-card-name
// link shows the TLS name minus the monitor domain. Each address is a
// .monitor-address holding a .monitor-health symbol and its IP in a
// .monitor-ip. All status and connection badges sit in the
// .monitor-card-head (the admin table's Status column): first the ones both
// addresses share (combined_status, combined_last_seen), then each
// address's own, named by family ("IPv4 status pending"). A single-address
// monitor has one of each.
// Fixture monitors have no last_seen, so the API sends the "Never connected"
// connection status with the warning class; NP::MonitorDisplay hides the
// "Connection" pill for a pending address. With both addresses paused it is
// combined into one pill like the status.
//
// The admin list (/manage/monitors/admin) renders one table.monitor-table per
// account with one row per monitor (admin_row.html); the detail page
// (detail_card.html in show.html) has a .monitor-detail card with a <dl> and,
// for monitor admins, a .monitor-admin box with the status and log level
// forms.

type ListView = "account" | "admin";
const VIEWS: ListView[] = ["account", "admin"];

/** Load one monitor list and return the fixture account's group heading. */
async function openAccountHeading(page: Page, view: ListView, fixture: Fixture): Promise<Locator> {
  const path = view === "account" ? monitorListUrl(fixture.accountToken) : ADMIN_MONITOR_LIST_PATH;
  await expectCleanPage(page, bust(path));
  if (view === "account") {
    expect(
      new URL(page.url()).pathname,
      "the account monitor list redirected (the account needs a testing, active or paused monitor)",
    ).toBe(MONITOR_LIST_PATH);
  }
  const headings = page.locator(".block h2");
  const heading = view === "account"
    ? headings
    : headings.filter({ has: page.locator(`a[href*="a=${fixture.accountToken}"]`) });
  await expect(heading, `the ${view} list should have one heading for the fixture account`).toHaveCount(1);
  return heading;
}

async function expectNoBadges(page: Page, view: ListView, fixture: Fixture) {
  const heading = await openAccountHeading(page, view, fixture);
  await expect(heading.locator(".badge"), `no badges in the ${view} list`).toHaveCount(0);
  // The badge wrapper is a <small class="ml-2">; its absence means no stray gap.
  await expect(heading.locator("small"), `no badge wrapper in the ${view} list`).toHaveCount(0);
}

interface BadgeState {
  bypass: boolean;
  disabled: boolean;
  customLimit?: number;
  perServer?: number;
}

async function expectBadges(page: Page, view: ListView, fixture: Fixture, state: BadgeState) {
  const heading = await openAccountHeading(page, view, fixture);
  const bypass = heading.locator(".badge-success");
  const disabled = heading.locator(".badge-danger");
  const customLimit = heading.locator(".badge-info");
  const perServer = heading.locator(".badge-warning");

  if (state.bypass) {
    await expect(bypass, `Bypass in the ${view} list`).toHaveText(/Bypass/);
  } else {
    await expect(bypass, `no Bypass in the ${view} list`).toHaveCount(0);
  }
  if (state.disabled) {
    await expect(disabled, `Disabled in the ${view} list`).toHaveText(/Disabled/);
  } else {
    await expect(disabled, `no Disabled in the ${view} list`).toHaveCount(0);
  }
  if (state.customLimit !== undefined) {
    await expect(customLimit, `Custom Limit in the ${view} list`).toHaveText(/Custom Limit/);
    await expect(customLimit, `Custom Limit tooltip in the ${view} list`).toHaveAttribute(
      "title",
      `Custom monitor limit: ${state.customLimit}`,
    );
  } else {
    await expect(customLimit, `no Custom Limit in the ${view} list`).toHaveCount(0);
  }
  if (state.perServer !== undefined) {
    await expect(perServer, `Per-Server in the ${view} list`).toHaveText(/Per-Server/);
    await expect(perServer, `Per-Server tooltip in the ${view} list`).toHaveAttribute(
      "title",
      `Custom monitors per server limit: ${state.perServer}`,
    );
  } else {
    await expect(perServer, `no Per-Server in the ${view} list`).toHaveCount(0);
  }
}

test("monitor admin sees account flag badges in both monitor lists", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ monitors: [{ ipv4: { status: "paused" } }] });
  const { sessionToken: adminSession } = await loginAs(context, uniqueTestEmail("monitor-badges-admin"), {
    grantMonitorAdmin: true,
  });

  // Defaults: no badges and no badge wrapper.
  for (const view of VIEWS) await expectNoBadges(page, view, fixture);

  // The form sets the checkbox and the -1 limit, which monitor-config.spec.ts
  // doesn't cover.
  await expectCleanPage(page, bust(accountFormUrl(fixture.accountToken)));
  await expect(page.locator("#monitor-config-section")).toBeVisible();
  await openMonitorConfigEditor(page);
  const form = page.locator("#monitor-config-display");
  await form.locator('input[name="monitor_enabled"]').check();
  await form.locator('select[name="monitor_limit"]').selectOption("-1");
  await form.locator('select[name="monitors_per_server_limit"]').selectOption("3");
  await saveMonitorConfig(page);
  for (const view of VIEWS) {
    await expectBadges(page, view, fixture, { bypass: true, disabled: true, perServer: 3 });
  }

  // A custom limit replaces Disabled with Custom Limit.
  await updateAccountMonitorConfig(adminSession, fixture.accountToken, { monitorLimit: 10 });
  for (const view of VIEWS) {
    await expectBadges(page, view, fixture, { bypass: true, disabled: false, customLimit: 10, perServer: 3 });
  }
});

test("non-monitor-admin sees no badges, gets no flags, and can't open the admin list", async ({
  page,
  context,
  fixtures,
}) => {
  const fixture = await fixtures.create({ monitors: [{ ipv4: { status: "paused" } }] });
  const tlsName = fixture.monitors[0].tlsName;

  // Set flags as a monitor admin, so an admin *would* see badges here.
  const adminSession = await mintSession(uniqueTestEmail("monitor-badges-flagger"), { grantMonitorAdmin: true });
  await updateAccountMonitorConfig(adminSession, fixture.accountToken, {
    monitorEnabled: true,
    monitorsPerServerLimit: 3,
  });

  // Control: the same read as a monitor admin carries the flags.
  const asAdmin = (await listMonitors(adminSession, fixture.accountToken)).filter((m) => m.tlsName === tlsName);
  expect(asAdmin).toHaveLength(1);
  expect(asAdmin[0].flags, "a monitor admin gets the account flags").toBeDefined();
  expect(asAdmin[0].flags?.monitorEnabled).toBe(true);

  await installSession(context, fixture.sessionToken);
  const heading = await openAccountHeading(page, "account", fixture);
  await expect(heading.locator(".badge")).toHaveCount(0);
  await expect(heading.locator("small")).toHaveCount(0);
  await expect(
    page.locator(".monitor-card-name", { hasText: `fixture-${fixture.attemptId}` }),
    "the owner still sees the monitor itself",
  ).toBeVisible();

  const asOwner = (await listMonitors(fixture.sessionToken, fixture.accountToken)).filter((m) => m.tlsName === tlsName);
  expect(asOwner).toHaveLength(1);
  expect(asOwner[0].flags, "a non-admin's ListMonitors response has no flags key").toBeUndefined();

  const adminList = await page.request.get(ADMIN_MONITOR_LIST_PATH, { maxRedirects: 0 });
  expect(adminList.status(), "the all-accounts list is monitor-admin only").toBe(403);
});

function escapeRegExp(value: string): string {
  return value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

/** Matches an element whose whole text is `value`, ignoring surrounding whitespace. */
function exactText(value: string): RegExp {
  return new RegExp(`^\\s*${escapeRegExp(value)}\\s*$`);
}

/** Load the fixture account's list and return the fixture monitor's card. */
async function openMonitorCard(page: Page, fixture: Fixture): Promise<Locator> {
  await expectCleanPage(page, bust(monitorListUrl(fixture.accountToken)));
  expect(
    new URL(page.url()).pathname,
    "the account monitor list redirected (the account needs a testing, active or paused monitor)",
  ).toBe(MONITOR_LIST_PATH);
  const card = page
    .locator(".monitor-card")
    .filter({ has: page.locator(".monitor-card-name", { hasText: `fixture-${fixture.attemptId}` }) });
  await expect(card, "one card for the fixture monitor").toHaveCount(1);
  return card;
}

function statusPills(scope: Locator): Locator {
  return scope.locator(".badge").filter({ hasText: /^\s*(IPv[46] status|Status)\s/ });
}

function connectionPills(scope: Locator): Locator {
  return scope.locator(".badge").filter({ hasText: /^\s*(IPv[46] connection|Connection)\b/ });
}

/** The card's line for one address. */
function addressItem(page: Page, card: Locator, ip: string): Locator {
  return card
    .locator(".monitor-address")
    .filter({ has: page.locator(".monitor-ip").filter({ hasText: exactText(ip) }) });
}

test("dual-stack monitor cards show per-family or combined status", async ({ page, context, fixtures }) => {
  // Only pending and paused: an active or testing fixture monitor picks up a
  // candidate score row from any server add on devel, and cleanup then refuses.
  const split = await fixtures.create({ monitors: [{ ipv4: { status: "pending" }, ipv6: { status: "paused" } }] });
  const combined = await fixtures.create({ monitors: [{ ipv4: { status: "paused" }, ipv6: { status: "paused" } }] });

  await installSession(context, split.sessionToken);
  const splitCard = await openMonitorCard(page, split);
  const splitHead = splitCard.locator(".monitor-card-head");
  await expect(statusPills(splitHead), "one status pill per address, in the header").toHaveText([
    /^\s*IPv4 status pending\s*$/,
    /^\s*IPv6 status paused\s*$/,
  ]);
  await expect(splitCard.locator(".monitor-address .badge"), "no badges next to the addresses").toHaveCount(0);
  await expect(splitCard.getByText("See details")).toHaveCount(0);

  await installSession(context, combined.sessionToken);
  const combinedCard = await openMonitorCard(page, combined);
  const combinedV4 = monitorFamily(combined.monitors[0], "ipv4");
  const combinedV6 = monitorFamily(combined.monitors[0], "ipv6");
  await expect(addressItem(page, combinedCard, combinedV4.ip)).toHaveCount(1);
  await expect(addressItem(page, combinedCard, combinedV6.ip)).toHaveCount(1);
  await expect(statusPills(combinedCard), "one combined status pill").toHaveCount(1);
  await expect(statusPills(combinedCard)).toHaveText(/Status paused/);
  await expect(combinedCard.locator(".monitor-card-head .badge"), "combined badges sit in the header").toHaveCount(2);
  await expect(statusPills(addressItem(page, combinedCard, combinedV4.ip))).toHaveCount(0);
  await expect(statusPills(addressItem(page, combinedCard, combinedV6.ip))).toHaveCount(0);

  const connection = connectionPills(combinedCard);
  await expect(connection, "one combined connection pill").toHaveCount(1);
  await expect(connection).toHaveText(/^\s*Connection Never connected\s*$/);
  await expect(connection).toHaveClass(/\btext-bg-warning\b/);

  // A health symbol before each IP; paused addresses are idle (a circle).
  const health = combinedCard.locator(".monitor-address .monitor-health");
  await expect(health, "one health symbol per address").toHaveCount(2);
  await expect(health.first()).toHaveClass(/\bmonitor-health-idle\b/);
  await expect(health.first()).toHaveAttribute("aria-label", "IPv4: status paused, connection never connected");
});

test("single-address monitor card shows its status in the header", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ monitors: [{ ipv6: { status: "paused" } }] });
  await installSession(context, fixture.sessionToken);
  const card = await openMonitorCard(page, fixture);
  const v6 = monitorFamily(fixture.monitors[0], "ipv6");

  await expect(card.locator(".monitor-address"), "one address line").toHaveCount(1);
  await expect(card.locator(".monitor-card-head .badge").filter({ hasText: /Status paused/ })).toHaveCount(1);
  await expect(statusPills(addressItem(page, card, v6.ip)), "no status pill next to the address").toHaveCount(0);
});

test("admin list shows one row per monitor", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ monitors: [{ ipv4: { status: "paused" }, ipv6: { status: "paused" } }] });
  await loginAs(context, uniqueTestEmail("monitor-admin-rows"), { grantMonitorAdmin: true });
  await expectCleanPage(page, bust(ADMIN_MONITOR_LIST_PATH));

  const row = page.locator("table.monitor-table tbody tr").filter({ hasText: `fixture-${fixture.attemptId}` });
  await expect(row, "one row for the fixture monitor").toHaveCount(1);
  await expect(row.locator(".monitor-ip"), "both addresses in the row").toHaveCount(2);
  await expect(row.locator(".badge").filter({ hasText: /Status paused/ })).toHaveCount(1);
  // Fixture monitors have no metrics; a metrics outage renders the same dash.
  await expect(row.locator("td.monitor-tpm")).toHaveText(/—/);
  await expect(row.locator("a").first()).toHaveAttribute("href", /\/manage\/monitors\/monitor/);
});

test("monitor detail page", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ monitors: [{ ipv4: { status: "paused" }, ipv6: { status: "paused" } }] });
  await installSession(context, fixture.sessionToken);
  await expectCleanPage(page, bust(monitorUrl(fixture.accountToken, fixture.monitors[0].tlsName)));

  await expect(page.locator("h3", { hasText: /^Monitor / }), "no page heading above the card").toHaveCount(0);
  const labels = page.locator(".monitor-detail dt");
  await expect(labels.filter({ hasText: "Addresses" })).toHaveCount(1);
  await expect(labels.filter({ hasText: "Client" })).toHaveCount(1);
  await expect(page.locator(".monitor-detail .monitor-address")).toHaveCount(2);
  await expect(page.getByText("Monitor Actions")).toHaveCount(0);
  await expect(page.locator(".monitor-admin"), "no admin box for the owner").toHaveCount(0);

  const single = await fixtures.create({ monitors: [{ ipv4: { status: "paused" } }] });
  await loginAs(context, uniqueTestEmail("monitor-detail-admin"), { grantMonitorAdmin: true });
  await expectCleanPage(page, bust(monitorUrl(single.accountToken, single.monitors[0].tlsName)));
  await expect(page.locator(".monitor-admin")).toBeVisible();
  await expect(page.locator(".monitor-admin .monitor-ip"), "no IP next to a single address's status").toHaveCount(0);
  await expect(page.getByLabel("OTLP log level")).toBeVisible();
});
