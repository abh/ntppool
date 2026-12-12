import type { BrowserContext, Locator, Page } from "@playwright/test";
import { installSession, loginAs, mintSession, uniqueTestEmail } from "../lib/auth";
import { expect, monitorFamily, test, type Fixture } from "../lib/fixtures";
import { bust, expectCleanPage, expectNoErrorBleed } from "../lib/helpers";
import {
  ADMIN_MONITOR_LIST_PATH,
  getMonitorDefaults,
  getMonitorLevels,
  MONITOR_DEFAULTS_PATH,
  MONITOR_LEVEL_PATH,
  monitorUrl,
  setMonitorConfigs,
  setMonitorDefaults,
  type MonitorConfigRow,
} from "../lib/monitors";

// The monitor-admin forms for the OTLP log level and the default base checks.
//
// Routes (lib/NTPPool/Control/Manage/Monitor.pm manage_dispatch):
//   - GET/POST /manage/monitors/admin/defaults   render_monitor_defaults
//                       -> tpl/monitors/defaults.html
//   - POST /manage/monitors/monitor/config?name= render_monitor_config_update
//                       -> the "Admin actions" form of tpl/monitors/show.html
//                          (tpl/monitors/log_level_fields.html)
// A save redirects to a fresh GET (303 is not used; Combust's redirect is a
// 302), a stale or invalid submission renders the same page with the API's
// message in a role="alert" box, the submitted text and the *original* hidden
// expectations, and answers 409 (stale) or 400 (invalid).
//
// Both forms send only the controls the admin changed: a textarea is compared
// with the text the page rendered, the level with the option the page
// selected. The Mixed option (the two rows of a monitor, or the two default
// rows, carry different levels) is display-only.
//
// The defaults are the two singleton settings rows, and the mixed-read,
// mixed-normalize and mixed-clear monitors are dual-stack monitors whose two
// rows carry different log levels, a state no RPC can create. stack/seed.sql
// creates these rows with an empty config; this spec owns their configs and
// writes them with `api e2e monitor-config set` (setMonitorConfigs) in a
// beforeAll, so it can run again on a used stack. The IPv4 defaults row is at
// debug and the IPv6 one unset, so the defaults page starts at "Mixed".
// Saving a level makes the rows uniform, so the defaults scenarios run in
// order, and each mixed-* monitor belongs to one test. A retry starts a new
// worker, which writes the configs again.

const LEVEL_LABEL = "OTLP log level";
const DEFAULTS_LEVEL_OPTIONS = ["not set (monitors get info)", "debug", "info", "warn", "error"];
const MONITOR_LEVEL_OPTIONS = ["use default", "debug", "info", "warn", "error"];

const SEEDED_ACCOUNT = "2zrqgk7";
const mixedName = (name: string) => `${name}.devel.mon.ntppool.dev`;

// The defaults the first scenarios start from: the two levels differ.
const START_DEFAULTS: MonitorConfigRow[] = [
  {
    tlsName: "settings-v4.system",
    ipVersion: 4,
    config: { samples: 3, otlp_log_level: "debug", base_checks: ["v4-a.example.com", "192.0.2.53"] },
  },
  {
    tlsName: "settings-v6.system",
    ipVersion: 6,
    config: { samples: 5, base_checks: ["v6-a.example.com", "2001:db8::53"] },
  },
];

// Each seeded mixed-* monitor: IPv4 at debug, IPv6 unset.
const START_MIXED: MonitorConfigRow[] = ["mixed-read", "mixed-normalize", "mixed-clear"].flatMap((name) => [
  { tlsName: mixedName(name), ipVersion: 4, config: { otlp_log_level: "debug" } },
  { tlsName: mixedName(name), ipVersion: 6, config: {} },
]);

const NOTICE_FETCH = "Changes reach monitors at their next config fetch, within 60 minutes.";
const NOTICE_RESTART = "Base-check changes take effect only when the monitor restarts.";
const NOTICE_RESOLVE =
  "Before saving, check that each hostname resolves for that address family and answers NTP. A name that doesn't resolve is skipped silently.";

// The defaults the conflict and validation tests start from.
const BASELINE_DEFAULTS = {
  level: "info",
  ipv4Checks: ["v4-a.example.com", "192.0.2.53"],
  ipv6Checks: ["v6-a.example.com", "2001:db8::53"],
};

/**
 * The form's error box. Every manage page also carries the development site
 * banner, which has role="alert" too, so the role alone is not unique.
 */
function errorAlert(page: Page): Locator {
  return page.locator("#defaults-error, #monitor-level-error");
}

async function adminSession(context: BrowserContext, prefix: string): Promise<string> {
  return (await loginAs(context, uniqueTestEmail(prefix), { grantMonitorAdmin: true })).sessionToken;
}

/** The monitor admin's defaults page, loaded fresh. */
async function openDefaults(page: Page) {
  await expectCleanPage(page, bust(MONITOR_DEFAULTS_PATH));
  return defaultsForm(page);
}

function defaultsForm(page: Page) {
  return {
    level: page.getByLabel(LEVEL_LABEL, { exact: true }),
    v4: page.getByLabel("IPv4 base checks", { exact: true }),
    v6: page.getByLabel("IPv6 base checks", { exact: true }),
    save: page.getByRole("button", { name: "Save defaults" }),
  };
}

/** Click a submit button and return the status of the POST's first response. */
async function submitForm(page: Page, path: string, button: Locator): Promise<number> {
  const response = page.waitForResponse(
    (r) => new URL(r.url()).pathname === path && r.request().method() === "POST",
  );
  await button.click();
  return (await response).status();
}

/** The labels of a select's options, in order. */
async function optionLabels(select: Locator): Promise<string[]> {
  return (await select.locator("option").allTextContents()).map((text) => text.trim());
}

async function expectSelected(select: Locator, label: string) {
  await expect(select.locator("option:checked")).toHaveText(label);
}

test.describe("monitor defaults", () => {
  test.describe.configure({ mode: "serial" });
  test.beforeAll(() => setMonitorConfigs(START_DEFAULTS));

  test("shows the stored values, with an unchanged Mixed level sending no patch", async ({ page, context }) => {
    const session = await adminSession(context, "monitor-defaults-mixed");
    const stored = await getMonitorDefaults(session);
    expect(stored.ipv4.level, "START_DEFAULTS sets IPv4 at debug").toBe("debug");
    expect(stored.ipv6.level, "START_DEFAULTS leaves IPv6 unset").toBe("");

    const form = await openDefaults(page);
    await expectSelected(form.level, "Mixed");
    expect(await optionLabels(form.level)).toEqual(["Mixed", ...DEFAULTS_LEVEL_OPTIONS]);
    // Valid stored JSON is pretty-printed, one entry per line.
    await expect(form.v4).toHaveValue('[\n   "v4-a.example.com",\n   "192.0.2.53"\n]');
    await expect(form.v6).toHaveValue('[\n   "v6-a.example.com",\n   "2001:db8::53"\n]');
    await expect(page.locator("#defaults-samples-v4")).toContainText("3");
    await expect(page.locator("#defaults-samples-v6")).toContainText("5");
    await expect(page.getByText(NOTICE_FETCH)).toHaveCount(1);
    await expect(page.getByText(NOTICE_RESTART)).toHaveCount(1);
    await expect(page.getByText(NOTICE_RESOLVE)).toHaveCount(1);
    await expect(errorAlert(page)).toHaveCount(0);

    // Nothing changed: a successful no-op that leaves the rows as they were.
    expect(await submitForm(page, MONITOR_DEFAULTS_PATH, form.save)).toBe(302);
    await expect(page).toHaveURL(new RegExp(`${MONITOR_DEFAULTS_PATH}\\?`));
    await expectNoErrorBleed(page);
    await expect(errorAlert(page)).toHaveCount(0);
    await expectSelected(defaultsForm(page).level, "Mixed");
    const after = await getMonitorDefaults(session);
    expect(after.ipv4.level).toBe("debug");
    expect(after.ipv6.level).toBe("");
    expect(after.ipv4.checksJson).toBe(stored.ipv4.checksJson);
    expect(after.ipv6.checksJson).toBe(stored.ipv6.checksJson);
  });

  test("the admin list links to the defaults page and back", async ({ page, context }) => {
    await adminSession(context, "monitor-defaults-nav");
    await expectCleanPage(page, bust(ADMIN_MONITOR_LIST_PATH));
    // Both links keep the account (a=), like every other monitor link.
    const link = page.getByRole("link", { name: "Monitor defaults" });
    const account = new URL((await link.getAttribute("href"))!, page.url()).searchParams.get("a");
    expect(account, "the defaults link carries the account").toMatch(/^acc_/);
    await link.click();
    await expect(page).toHaveURL((u) => u.pathname === MONITOR_DEFAULTS_PATH && u.searchParams.get("a") === account);
    await expect(defaultsForm(page).level).toBeVisible();
    await page.getByRole("link", { name: "Back to the monitor list" }).click();
    await expect(page).toHaveURL((u) => u.pathname === ADMIN_MONITOR_LIST_PATH && u.searchParams.get("a") === account);
  });

  test("a level edit and a clear change both rows, and the options match the plan", async ({ page, context }) => {
    const session = await adminSession(context, "monitor-defaults-level");
    // The first edit from the starting Mixed state: pick a level for both rows,
    // sending the original expectation of each.
    const form = await openDefaults(page);
    await form.level.selectOption("warn");
    expect(await submitForm(page, MONITOR_DEFAULTS_PATH, form.save)).toBe(302);
    const afterSet = await getMonitorDefaults(session);
    expect(afterSet.ipv4.level).toBe("warn");
    expect(afterSet.ipv6.level).toBe("warn");

    // Uniform now, so there is no Mixed option.
    await expectCleanPage(page, bust(MONITOR_DEFAULTS_PATH));
    const reloaded = defaultsForm(page);
    await expectSelected(reloaded.level, "warn");
    expect(await optionLabels(reloaded.level)).toEqual(DEFAULTS_LEVEL_OPTIONS);

    // Clearing removes the key from both rows and selects the unset option.
    await reloaded.level.selectOption({ label: "not set (monitors get info)" });
    expect(await submitForm(page, MONITOR_DEFAULTS_PATH, reloaded.save)).toBe(302);
    const afterClear = await getMonitorDefaults(session);
    expect(afterClear.ipv4.level).toBe("");
    expect(afterClear.ipv6.level).toBe("");
    await expectCleanPage(page, bust(MONITOR_DEFAULTS_PATH));
    await expectSelected(defaultsForm(page).level, "not set (monitors get info)");
  });

  test("a list saved in one page and a level saved from the old baseline in another both persist", async ({
    page,
    context,
  }) => {
    const session = await adminSession(context, "monitor-defaults-dirty");
    await setMonitorDefaults(session, BASELINE_DEFAULTS);

    const pageA = page;
    const pageB = await context.newPage();
    const a = await openDefaults(pageA);
    const b = await openDefaults(pageB);

    await a.v4.fill('["v4-b.example.com", "192.0.2.54"]');
    expect(await submitForm(pageA, MONITOR_DEFAULTS_PATH, a.save)).toBe(302);

    // B never touched a textarea, so it sends the level and nothing else. Were
    // it to send the old list as well, the API would answer FailedPrecondition.
    await b.level.selectOption("error");
    expect(await submitForm(pageB, MONITOR_DEFAULTS_PATH, b.save)).toBe(302);
    await expect(errorAlert(pageB)).toHaveCount(0);

    const stored = await getMonitorDefaults(session);
    expect(JSON.parse(stored.ipv4.checksJson)).toEqual(["v4-b.example.com", "192.0.2.54"]);
    expect(JSON.parse(stored.ipv6.checksJson)).toEqual(["v6-a.example.com", "2001:db8::53"]);
    expect(stored.ipv4.level).toBe("error");
    expect(stored.ipv6.level).toBe("error");
    await pageB.close();
  });

  test("a stale level conflicts, keeps the submitted text and the original expectations", async ({
    page,
    context,
  }) => {
    const session = await adminSession(context, "monitor-defaults-conflict");
    await setMonitorDefaults(session, BASELINE_DEFAULTS);

    const pageA = page;
    const pageB = await context.newPage();
    const a = await openDefaults(pageA);
    const b = await openDefaults(pageB);

    await a.level.selectOption("debug");
    expect(await submitForm(pageA, MONITOR_DEFAULTS_PATH, a.save)).toBe(302);

    // B's edit is stale: it saw info, the rows now say debug.
    const submitted = '["v4-c.example.com"]';
    await b.level.selectOption("error");
    await b.v4.fill(submitted);
    expect(await submitForm(pageB, MONITOR_DEFAULTS_PATH, b.save)).toBe(409);
    await expect(errorAlert(pageB)).toBeVisible();
    await expect(errorAlert(pageB)).toContainText(/changed|stale|since/i);
    const retained = defaultsForm(pageB);
    await expectSelected(retained.level, "error");
    await expect(retained.v4).toHaveValue(submitted);
    await expect(retained.v6).toHaveValue('[\n   "v6-a.example.com",\n   "2001:db8::53"\n]');
    await expectNoErrorBleed(pageB);

    // The conflict changed nothing: A's level stands and B's list was not saved.
    const stored = await getMonitorDefaults(session);
    expect(stored.ipv4.level).toBe("debug");
    expect(stored.ipv6.level).toBe("debug");
    expect(JSON.parse(stored.ipv4.checksJson)).toEqual(["v4-a.example.com", "192.0.2.53"]);

    // Resolving it: the reload link shows the current values.
    await pageB.getByRole("link", { name: "Reload the current values" }).click();
    const reloaded = defaultsForm(pageB);
    await expectSelected(reloaded.level, "debug");
    await expect(reloaded.v4).toHaveValue('[\n   "v4-a.example.com",\n   "192.0.2.53"\n]');
    await expect(errorAlert(pageB)).toHaveCount(0);
    await pageB.close();
  });

  test("invalid multiline input keeps the exact text and can be corrected", async ({ page, context }) => {
    const session = await adminSession(context, "monitor-defaults-invalid");
    await setMonitorDefaults(session, BASELINE_DEFAULTS);

    const form = await openDefaults(page);
    // Leading blank line, indentation and a host name that is not one.
    const invalid = '\n["v4-d.example.com",\n  "not a host name"]';
    await form.v4.fill(invalid);
    expect(await submitForm(page, MONITOR_DEFAULTS_PATH, form.save)).toBe(400);
    await expect(errorAlert(page)).toBeVisible();
    await expect(errorAlert(page)).toContainText("IPv4");
    const retained = defaultsForm(page);
    await expect(retained.v4).toHaveValue(invalid);
    expect((await getMonitorDefaults(session)).ipv4.checksJson).toBe('["v4-a.example.com", "192.0.2.53"]');

    // An IPv6 literal in the IPv4 list is invalid too.
    await retained.v4.fill('["2001:db8::1"]');
    expect(await submitForm(page, MONITOR_DEFAULTS_PATH, retained.save)).toBe(400);
    await expect(defaultsForm(page).v4).toHaveValue('["2001:db8::1"]');

    // The original expectations survived both failures: a valid list saves.
    const fixed = defaultsForm(page);
    await fixed.v4.fill('["v4-e.example.com"]');
    expect(await submitForm(page, MONITOR_DEFAULTS_PATH, fixed.save)).toBe(302);
    await expect(errorAlert(page)).toHaveCount(0);
    expect(JSON.parse((await getMonitorDefaults(session)).ipv4.checksJson)).toEqual(["v4-e.example.com"]);
  });

  test("an owner without the monitor admin role can neither read nor post the defaults", async ({
    page,
    context,
    fixtures,
  }) => {
    const fixture = await fixtures.create({ monitors: [{ ipv4: { status: "paused" } }] });
    await installSession(context, fixture.sessionToken);
    // The monitor page carries a real CSRF token; without one the dispatcher's
    // own 403 would make the POST assertions pass for the wrong reason.
    await expectCleanPage(page, bust(monitorUrl(fixture.accountToken, fixture.monitors[0].tlsName)));
    const authToken = await page.locator('input[name="auth_token"]').first().inputValue();
    expect(authToken, "the monitor page should carry a CSRF token").toBeTruthy();

    expect((await page.request.get(MONITOR_DEFAULTS_PATH, { maxRedirects: 0 })).status()).toBe(403);
    const post = await page.request.post(MONITOR_DEFAULTS_PATH, {
      form: { auth_token: authToken, level: "debug" },
      maxRedirects: 0,
    });
    expect(post.status()).toBe(403);
  });
});

/** The monitor page of a fixture or seeded monitor, loaded fresh. */
async function openMonitor(page: Page, accountToken: string, tlsName: string) {
  await expectCleanPage(page, bust(monitorUrl(accountToken, tlsName)));
  return monitorForm(page);
}

function monitorForm(page: Page) {
  return {
    level: page.getByLabel(LEVEL_LABEL, { exact: true }),
    save: page.getByRole("button", { name: "Save log level" }),
  };
}

test.describe("monitor log level", () => {
  test.beforeAll(() => setMonitorConfigs(START_MIXED));

  test("dual-stack monitor: set, no-op, change and clear", async ({ page, context, fixtures }) => {
    const fixture = await fixtures.create({ monitors: [{ ipv4: { status: "paused" }, ipv6: { status: "paused" } }] });
    const tlsName = fixture.monitors[0].tlsName;
    const session = await adminSession(context, "monitor-level-dual");

    let form = await openMonitor(page, fixture.accountToken, tlsName);
    await expect(form.level).toHaveCount(1);
    await expectSelected(form.level, "use default");
    expect(await optionLabels(form.level)).toEqual(MONITOR_LEVEL_OPTIONS);
    await expect(page.getByText(NOTICE_FETCH)).toHaveCount(1);
    await expect(page.getByText(NOTICE_RESTART)).toHaveCount(0);
    expect(await getMonitorLevels(session, fixture.accountToken, tlsName)).toEqual({ ipv4: "", ipv6: "" });

    // No edit: success, nothing changes.
    expect(await submitForm(page, MONITOR_LEVEL_PATH, form.save)).toBe(302);
    await expect(errorAlert(page)).toHaveCount(0);
    expect(await getMonitorLevels(session, fixture.accountToken, tlsName)).toEqual({ ipv4: "", ipv6: "" });

    // Set a level on both addresses.
    form = monitorForm(page);
    await form.level.selectOption("debug");
    expect(await submitForm(page, MONITOR_LEVEL_PATH, form.save)).toBe(302);
    expect(await getMonitorLevels(session, fixture.accountToken, tlsName)).toEqual({ ipv4: "debug", ipv6: "debug" });
    form = monitorForm(page);
    await expectSelected(form.level, "debug");

    // Change it, then clear it back to the default.
    await form.level.selectOption("warn");
    expect(await submitForm(page, MONITOR_LEVEL_PATH, form.save)).toBe(302);
    expect(await getMonitorLevels(session, fixture.accountToken, tlsName)).toEqual({ ipv4: "warn", ipv6: "warn" });
    form = monitorForm(page);
    await form.level.selectOption({ label: "use default" });
    expect(await submitForm(page, MONITOR_LEVEL_PATH, form.save)).toBe(302);
    expect(await getMonitorLevels(session, fixture.accountToken, tlsName)).toEqual({ ipv4: "", ipv6: "" });
    await expectSelected(monitorForm(page).level, "use default");
    await expectNoErrorBleed(page);

    // The status form beside it is a separate form.
    await expect(page.locator("form").filter({ has: page.locator('select[name="status"]') }).first()).toBeVisible();
  });

  test("single-stack monitor: the level is set on its one address", async ({ page, context, fixtures }) => {
    const fixture = await fixtures.create({ monitors: [{ ipv6: { status: "paused" } }] });
    const tlsName = fixture.monitors[0].tlsName;
    expect(monitorFamily(fixture.monitors[0], "ipv6").ip).toBeTruthy();
    const session = await adminSession(context, "monitor-level-single");

    const form = await openMonitor(page, fixture.accountToken, tlsName);
    await form.level.selectOption("error");
    expect(await submitForm(page, MONITOR_LEVEL_PATH, form.save)).toBe(302);
    expect(await getMonitorLevels(session, fixture.accountToken, tlsName)).toEqual({ ipv6: "error" });
    await expectSelected(monitorForm(page).level, "error");
  });

  test("a seeded Mixed monitor stays Mixed when saved unchanged", async ({ page, context }) => {
    const session = await adminSession(context, "monitor-level-mixed-read");
    const tlsName = mixedName("mixed-read");
    const form = await openMonitor(page, SEEDED_ACCOUNT, tlsName);
    await expectSelected(form.level, "Mixed");
    expect(await optionLabels(form.level)).toEqual(["Mixed", ...MONITOR_LEVEL_OPTIONS]);

    expect(await submitForm(page, MONITOR_LEVEL_PATH, form.save)).toBe(302);
    await expect(errorAlert(page)).toHaveCount(0);
    await expectSelected(monitorForm(page).level, "Mixed");
    expect(await getMonitorLevels(session, SEEDED_ACCOUNT, tlsName)).toEqual({ ipv4: "debug", ipv6: "" });
  });

  test("a Mixed monitor is normalized, and a stale second edit conflicts", async ({ page, context }) => {
    const session = await adminSession(context, "monitor-level-mixed-normalize");
    const tlsName = mixedName("mixed-normalize");
    const pageA = page;
    const pageB = await context.newPage();
    const a = await openMonitor(pageA, SEEDED_ACCOUNT, tlsName);
    const b = await openMonitor(pageB, SEEDED_ACCOUNT, tlsName);
    await expectSelected(a.level, "Mixed");
    await expectSelected(b.level, "Mixed");

    await a.level.selectOption("warn");
    expect(await submitForm(pageA, MONITOR_LEVEL_PATH, a.save)).toBe(302);
    expect(await getMonitorLevels(session, SEEDED_ACCOUNT, tlsName)).toEqual({ ipv4: "warn", ipv6: "warn" });

    // B still believes the rows are debug and unset.
    await b.level.selectOption("error");
    expect(await submitForm(pageB, MONITOR_LEVEL_PATH, b.save)).toBe(409);
    await expect(errorAlert(pageB)).toBeVisible();
    await expectSelected(monitorForm(pageB).level, "error");
    expect(await getMonitorLevels(session, SEEDED_ACCOUNT, tlsName)).toEqual({ ipv4: "warn", ipv6: "warn" });

    await pageB.getByRole("link", { name: "Reload the current values" }).click();
    await expectSelected(monitorForm(pageB).level, "warn");
    await expect(errorAlert(pageB)).toHaveCount(0);
    await pageB.close();
  });

  test("a Mixed monitor can be cleared to the default", async ({ page, context }) => {
    const session = await adminSession(context, "monitor-level-mixed-clear");
    const tlsName = mixedName("mixed-clear");
    const form = await openMonitor(page, SEEDED_ACCOUNT, tlsName);
    await expectSelected(form.level, "Mixed");
    await form.level.selectOption({ label: "use default" });
    expect(await submitForm(page, MONITOR_LEVEL_PATH, form.save)).toBe(302);
    expect(await getMonitorLevels(session, SEEDED_ACCOUNT, tlsName)).toEqual({ ipv4: "", ipv6: "" });
    await expectSelected(monitorForm(page).level, "use default");
  });

  test("the owner sees no level control and cannot post one", async ({ page, context, fixtures }) => {
    const fixture: Fixture = await fixtures.create({ monitors: [{ ipv4: { status: "paused" } }] });
    const tlsName = fixture.monitors[0].tlsName;
    await installSession(context, fixture.sessionToken);
    await openMonitor(page, fixture.accountToken, tlsName);
    await expect(page.getByLabel(LEVEL_LABEL)).toHaveCount(0);
    await expect(page.getByRole("button", { name: "Save log level" })).toHaveCount(0);
    const authToken = await page.locator('input[name="auth_token"]').first().inputValue();
    expect(authToken, "the monitor page should carry a CSRF token").toBeTruthy();

    const adminToken = await mintSession(uniqueTestEmail("monitor-level-control"), { grantMonitorAdmin: true });
    const before = await getMonitorLevels(adminToken, fixture.accountToken, tlsName);

    const post = await page.request.post(`${MONITOR_LEVEL_PATH}?name=${encodeURIComponent(tlsName)}&a=${encodeURIComponent(fixture.accountToken)}`, {
      form: {
        auth_token: authToken,
        name: tlsName,
        level: "debug",
        exp_v4_id: monitorFamily(fixture.monitors[0], "ipv4").monitorId,
        exp_v4_level: "",
      },
      maxRedirects: 0,
    });
    expect(post.status()).toBe(403);
    expect(await getMonitorLevels(adminToken, fixture.accountToken, tlsName)).toEqual(before);
  });
});
