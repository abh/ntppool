// The vendor admin overview at /manage/vendor/admin: vendor zones grouped by
// account, with each account's plans and the reasons it needs staff to act.
// Which accounts and zones get which flags is tested in the Go API
// (ListVendorAccountsAdmin); these tests check the page shows what the API
// returns.

import type { Browser, Page } from "@playwright/test";
import { installSession } from "../lib/auth";
import { expect, test, type Fixture, type Fixtures, type SubscriptionSeed } from "../lib/fixtures";
import { bust, expectCleanPage } from "../lib/helpers";
import { createNewZone, freshZoneData, submitVendorZoneApi, withAdmin, zoneUrlParams } from "../lib/vendor";

const ADMIN = "/manage/vendor/admin";

interface SubmittedZone {
  fixture: Fixture;
  zoneName: string;
  idToken: string;
}

/**
 * A fixture account with the given subscription and one submitted zone of
 * 5000 devices. The zone is created in the account's own browser context.
 */
async function accountWithPendingZone(
  browser: Browser,
  fixtures: Fixtures,
  prefix: string,
  subscription: SubscriptionSeed,
): Promise<SubmittedZone> {
  const fixture = await fixtures.create({ subscription });
  const context = await browser.newContext();
  try {
    await installSession(context, fixture.sessionToken);
    const page = await context.newPage();
    const data = freshZoneData(prefix);
    const { idToken } = zoneUrlParams(await createNewZone(page, data, fixture.accountToken));
    await submitVendorZoneApi(fixture.sessionToken, fixture.accountToken, idToken);
    return { fixture, zoneName: data.zoneName, idToken };
  } finally {
    await context.close();
  }
}

function accountBlock(page: Page, accountToken: string) {
  return page.locator(`[data-account-token="${accountToken}"]`);
}

const PLAN = { maxZones: 5, maxDevices: 100000 };

test("pending view groups by account and links the account", async ({ browser, fixtures }) => {
  const overdue = await accountWithPendingZone(browser, fixtures, "ovw", {
    ...PLAN, status: "past_due", overdueDays: 4,
  });
  const token = overdue.fixture.accountToken;

  await withAdmin(browser, "vendor-overview-admin", async (ap) => {
    await expectCleanPage(ap, bust(ADMIN));
    const block = accountBlock(ap, token);
    await expect(block).toHaveCount(1);
    await expect(block.locator(`a[href*="/manage/account?a=${token}"]`)).toHaveCount(1);
    await expect(block.locator(`a[href*="/manage/vendor?a=${token}"]`)).toHaveCount(1);
    await expect(block).toContainText("Overdue · 4 days");
    await expect(block.locator('[data-attention="VENDOR_ACCOUNT_ATTENTION_OVERDUE"]')).toHaveCount(1);

    const row = block.locator(`[data-zone-token="${overdue.idToken}"]`);
    await expect(row).toContainText(overdue.zoneName);
    await expect(row).toContainText("fits the plan");
    await expect(row).not.toContainText("not in the agreement");
    await expect(row).not.toContainText("first invoice unpaid");
  });
});

test("attention view lists the overdue account and not a covered one", async ({ browser, fixtures }) => {
  const overdue = await accountWithPendingZone(browser, fixtures, "ova", {
    ...PLAN, status: "past_due", overdueDays: 2,
  });
  const covered = await accountWithPendingZone(browser, fixtures, "ovc", { ...PLAN, status: "active" });

  await withAdmin(browser, "vendor-overview-admin", async (ap) => {
    await expectCleanPage(ap, bust(`${ADMIN}?view=attention`));
    await expect(ap.getByRole("heading", { name: "Vendor zones needing attention" })).toBeVisible();
    await expect(accountBlock(ap, overdue.fixture.accountToken)).toHaveCount(1);
    await expect(accountBlock(ap, covered.fixture.accountToken)).toHaveCount(0);

    await expectCleanPage(ap, bust(`${ADMIN}?view=all`));
    await expect(ap.getByRole("heading", { name: "All vendor zones" })).toBeVisible();
    await expect(accountBlock(ap, overdue.fixture.accountToken)).toHaveCount(1);
    await expect(accountBlock(ap, covered.fixture.accountToken)).toHaveCount(1);

    // No view parameter is the pending view.
    await expectCleanPage(ap, bust(ADMIN));
    await expect(ap.getByRole("heading", { name: "Pending zones" })).toBeVisible();
    await expect(accountBlock(ap, covered.fixture.accountToken)).toHaveCount(1);
  });
});

test("a negotiated agreement shows on the plan line and the pending zone", async ({ browser, fixtures }) => {
  // A negotiated agreement starts with no covered zones, and its first
  // invoice is open.
  const agreed = await accountWithPendingZone(browser, fixtures, "ovn", {
    ...PLAN, agreement: { terms: "negotiated", firstInvoiceStatus: "open" },
  });

  await withAdmin(browser, "vendor-overview-admin", async (ap) => {
    await expectCleanPage(ap, bust(ADMIN));
    const block = accountBlock(ap, agreed.fixture.accountToken);
    await expect(block).toContainText("negotiated agreement");
    const row = block.locator(`[data-zone-token="${agreed.idToken}"]`);
    await expect(row).toContainText("not in the agreement");
    await expect(row).toContainText("first invoice unpaid");
  });
});

test("an unknown view is a bad request", async ({ browser }) => {
  await withAdmin(browser, "vendor-overview-admin", async (ap) => {
    const response = await ap.goto(bust(`${ADMIN}?view=bogus`));
    expect(response?.status()).toBe(400);
  });
});

test("search narrows to the matching account", async ({ browser, fixtures }) => {
  const first = await accountWithPendingZone(browser, fixtures, "ovs", { ...PLAN, status: "active" });
  const second = await accountWithPendingZone(browser, fixtures, "ovt", { ...PLAN, status: "active" });

  await withAdmin(browser, "vendor-overview-admin", async (ap) => {
    await expectCleanPage(ap, bust(`${ADMIN}?view=all&q=${encodeURIComponent(first.zoneName)}`));
    await expect(accountBlock(ap, first.fixture.accountToken)).toHaveCount(1);
    await expect(accountBlock(ap, second.fixture.accountToken)).toHaveCount(0);

    // Switching views keeps the search.
    await ap.getByRole("link", { name: "Pending", exact: true }).click();
    await expect(ap).toHaveURL(/view=pending/);
    await expect(ap.locator('input[name="q"]')).toHaveValue(first.zoneName);
    await expect(accountBlock(ap, second.fixture.accountToken)).toHaveCount(0);
  });
});

test("a too-short search shows the API's error", async ({ browser }) => {
  await withAdmin(browser, "vendor-overview-admin", async (ap) => {
    await expectCleanPage(ap, bust(`${ADMIN}?q=a`));
    await expect(ap.locator("body")).toContainText("query must have at least 2 characters");
    await expect(ap.getByRole("heading", { name: "Pending zones" })).toBeVisible();
    await expect(ap.locator("[data-account-token]")).toHaveCount(0);
  });
});
