import { test, expect, type Page } from "@playwright/test";
import { loginAs, uniqueTestEmail } from "../lib/auth";
import { watchCspViolations } from "../lib/csp";
import { bust, errorAlerts, expectCleanPage } from "../lib/helpers";
import {
  approveZone,
  createAndSubmitPendingZone,
  createNewZone,
  currentDnsNames,
  freshZoneData,
  isVendorAdmin,
  loginAsVendorAdmin,
  setDnsNames,
  settingsPath,
  zonePath,
  zoneUrlParams,
} from "../lib/vendor";

// The zone Settings page (/manage/vendor/zone/settings): the DNS names a zone
// serves, sntp (one name) or legacy (also the numbered names).
// Route: lib/NTPPool/Control/Vendor.pm render_settings. Template:
// docs/manage/tpl/vendor/settings.html. API: UpdateVendorZoneSettings.
//
// Only the switch-back window's open side is covered here. Closing it takes
// 30 hours, and the API has no clock to move; the API's integration tests
// cover the closed window.

// Uncaught page errors and CSP violations for the page's life. The stack has
// no internet, so console "failed to load resource" lines for external assets
// are expected and are not collected.
async function watchBrowserErrors(page: Page): Promise<() => string[]> {
  const errors: string[] = [];
  page.on("pageerror", (err) => errors.push(`pageerror: ${err.message}`));
  const csp = await watchCspViolations(page);
  return () => [...errors, ...csp()];
}

// "<zone>.<origin>", as the Settings page shows it under "DNS zone".
async function zoneDnsName(page: Page): Promise<string> {
  const text = (await page.locator("blockquote").first().innerText()).trim();
  expect(text, "the DNS zone name").toMatch(/^[a-z0-9-]+\.[a-z0-9.-]+$/);
  return text;
}

function numberedNames(dnsName: string): string[] {
  return [dnsName, ...[0, 1, 2, 3].map((i) => `${i}.${dnsName}`)];
}

test.describe.serial("vendor zone settings", () => {
  test("a New zone switches between one name and the numbered names", async ({ page, context }) => {
    await loginAs(context, uniqueTestEmail("vendor-settings-new"));
    const data = freshZoneData("sn");
    const browserErrors = await watchBrowserErrors(page);
    const idToken = zoneUrlParams(await createNewZone(page, data)).idToken;

    await expectCleanPage(page, bust(settingsPath(idToken)));
    const dnsName = await zoneDnsName(page);
    expect(dnsName.startsWith(`${data.zoneName}.`)).toBe(true);
    await expect(page.locator("#client_type_sntp"), "new zones start on one name").toBeChecked();
    expect(await currentDnsNames(page)).toEqual([dnsName]);

    await setDnsNames(page, idToken, "legacy");
    expect(await currentDnsNames(page)).toEqual(numberedNames(dnsName));

    await setDnsNames(page, idToken, "sntp");
    expect(await currentDnsNames(page)).toEqual([dnsName]);

    // Saving the current value again is not an error.
    await setDnsNames(page, idToken, "sntp");
    expect(await currentDnsNames(page)).toEqual([dnsName]);

    expect(browserErrors(), "browser errors").toEqual([]);
  });

  test("an Approved zone's owner switches to the numbered names and back", async ({
    page,
    context,
    browser,
  }) => {
    test.setTimeout(90_000);
    await loginAs(context, uniqueTestEmail("vendor-settings-approved"));
    const data = freshZoneData("sa");
    const idToken = await createAndSubmitPendingZone(page, data);

    const admin = await loginAsVendorAdmin(browser, uniqueTestEmail("vendor-admin"));
    try {
      test.skip(!(await isVendorAdmin(admin.page)), "minted session lacks vendor_admin; cannot approve");
      await approveZone(admin.page, idToken, data.zoneName, { grant: true });
    } finally {
      await admin.context.close();
    }

    await expectCleanPage(page, bust(settingsPath(idToken)));
    const dnsName = await zoneDnsName(page);
    await expect(page.locator("#switch-back-note"), "no switch-back note while on one name").toHaveCount(0);

    await setDnsNames(page, idToken, "legacy");
    expect(await currentDnsNames(page)).toEqual(numberedNames(dnsName));
    await expect(page.locator("#switch-back-note")).toContainText(/You can switch back to one name until\s+[A-Z][a-z]+ \d{1,2}, \d{4}, \d{2}:\d{2} UTC\./);
    await expect(page.locator("#client_type_sntp"), "the one-name choice is open inside the window").toBeEnabled();

    await setDnsNames(page, idToken, "sntp");
    expect(await currentDnsNames(page)).toEqual([dnsName]);
    await expect(page.locator("#switch-back-note")).toHaveCount(0);
  });

  test("the Settings and Application tabs link to each other", async ({ page, context }) => {
    await loginAs(context, uniqueTestEmail("vendor-settings-tabs"));
    const browserErrors = await watchBrowserErrors(page);
    const idToken = zoneUrlParams(await createNewZone(page, freshZoneData("st"))).idToken;

    await expectCleanPage(page, bust(settingsPath(idToken)));
    const tabs = page.locator("ul.nav-tabs");
    await expect(tabs.locator("a.nav-link.active")).toHaveText("Settings");
    await Promise.all([page.waitForURL(/\/manage\/vendor\/zone\?/), tabs.getByRole("link", { name: "Application" }).click()]);
    await expect(page).toHaveURL(new RegExp(`id=${idToken}`));
    await expect(errorAlerts(page)).toHaveCount(0);
    await expect(page.locator("ul.nav-tabs a.nav-link.active")).toHaveText("Application");

    await Promise.all([
      page.waitForURL(/\/manage\/vendor\/zone\/settings\?/),
      page.locator("ul.nav-tabs").getByRole("link", { name: "Settings" }).click(),
    ]);
    await expect(page.locator("ul.nav-tabs a.nav-link.active")).toHaveText("Settings");

    // The Application page still renders on its own URL.
    await expectCleanPage(page, bust(zonePath(idToken)));

    expect(browserErrors(), "browser errors").toEqual([]);
  });
});
