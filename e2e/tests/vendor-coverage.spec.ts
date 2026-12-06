import type { BrowserContext, Page } from "@playwright/test";
import { installSession, loginAs, uniqueTestEmail } from "../lib/auth";
import { expect, test, type Fixture, type Fixtures, type StripeCustomerSeed, type SubscriptionStatus } from "../lib/fixtures";
import { resolveDefaultAccountToken } from "../lib/accounts";
import { realStripe } from "../lib/stripe";
import { bust, errorAlerts, expectCleanPage, expectNoErrorBleed } from "../lib/helpers";
import {
  adminOpenZone,
  approveZone,
  billingEmailLine,
  createAndSubmitPendingZone,
  createNewZone,
  currentPlanCard,
  expectSubmitRefused,
  expectSubmitted,
  FIXTURE_BILLING_EMAIL,
  freshZoneData,
  getVendorZone,
  isVendorAdmin,
  loginAsVendorAdmin,
  rejectZone,
  STUB_REFRESHED_EMAIL,
  SUBSCRIPTION_REQUIRED,
  UPDATE_BILLING_DETAILS,
  UPGRADE_BUTTON,
  UPGRADE_MESSAGE,
  upgradeButtonName,
  upgradeOfferText,
  zonePath,
  zoneUrlParams,
} from "../lib/vendor";

// Vendor zones for an account with a live subscription — plan checks, covered
// rows and the coverage gate.
//
// Each test seeds a subscription-only fixture through `api e2e fixture
// create` (status active, plan name "E2E fixture") and logs in as its owner.
// The fixture user has one account, so pages without a= use it.
//
// Both gates read the zone's account (Go subscription.AccountCoverage): a live
// subscription covers a zone while the account's Approved zone count is below
// max_zones and its Approved devices plus the zone's device_count stay within
// max_devices. Only Approved zones count.
//
// show.html gives a covered New or Rejected zone one plain "Submit for
// production" / "Resubmit for production" button (:91-99), and an over-limit
// New zone either the upgrade offer (a device overage on one tiered
// subscription) or the upgrade message, with no submit control (:132-160).
// Perl refuses before calling the API, so the Go gate is checked with a
// direct SubmitVendorZone call.
//
// vendor.spec.ts's vendor_admin preflight doesn't run for this file, so the
// admin steps fail, rather than skip, when a minted vendor admin can't reach
// /manage/vendor/admin.

// A fixture create, an admin mint and many page loads don't fit in 30 s.
test.describe.configure({ timeout: 90_000 });

const VENDOR_ADMIN_REQUIRED =
  "a freshly minted vendor_admin session could not reach /manage/vendor/admin; " +
  "the api-dev binary must honor the grant_vendor_admin flag of `api e2e session`";

const SUBMIT_CONTROL = /Submit for production|Resubmit for production/;
const START_SUBSCRIPTION = "Start a subscription";

test("the account picker covers approved commercial and open-source zones", async ({ page, context, browser }) => {
  const { sessionToken } = await loginAs(context, uniqueTestEmail("vendor-existing"));
  const accountToken = await resolveDefaultAccountToken(page);
  const overview = `/manage/vendor?a=${accountToken}`;
  const first = freshZoneData("ea");
  const second = { ...freshZoneData("eb"), deviceCount: "10000" };
  const pending = freshZoneData("ec");
  const firstToken = await createAndSubmitPendingZone(page, first);
  const secondToken = await createAndSubmitPendingZone(page, second);
  await createAndSubmitPendingZone(page, pending);

  await expectCleanPage(page, bust(overview));
  const start = page.getByRole("link", { name: START_SUBSCRIPTION });
  await expect(start).toHaveCount(0);

  const admin = await loginAsVendorAdmin(browser, uniqueTestEmail("vendor-existing-admin"));
  try {
    await approveZone(admin.page, firstToken, first.zoneName, { grant: true });
    await approveZone(admin.page, secondToken, second.zoneName, { grant: false });
  } finally {
    await admin.context.close();
  }
  expect((await getVendorZone(sessionToken, firstToken)).opensourceApproved).toBe(true);
  expect((await getVendorZone(sessionToken, secondToken)).opensourceApproved).toBe(false);

  await expectCleanPage(page, bust(overview));
  await expect(start).toBeVisible();
  await start.click();
  await expect(page).toHaveURL((url) =>
    url.pathname === "/manage/vendor/plan/existing" && url.searchParams.get("a") === accountToken);
  await expect(page.getByRole("row").filter({ hasText: first.zoneName })).toContainText("5,000");
  await expect(page.getByRole("row").filter({ hasText: second.zoneName })).toContainText("10,000");
  await expect(page.getByText(pending.zoneName, { exact: true })).toHaveCount(0);
  await expect(page.getByText(/This subscription covers 15,000 devices across your approved DNS zones/)).toBeVisible();
  await expect(page.getByRole("link", { name: "email us" })).toHaveAttribute("href", "mailto:vendors@ntppool.test");
  await expect(page.getByRole("button", { name: /\$[\d,.]+ per year/ }).first()).toBeVisible();
  await expect(page.locator('textarea[name="opensource_info"]')).toHaveCount(0);

  const support = await browser.newContext();
  try {
    await loginAs(support, uniqueTestEmail("vendor-existing-support"), { grantStaff: true });
    const supportPage = await support.newPage();
    await expectCleanPage(supportPage, bust(overview));
    await expect(supportPage.getByRole("heading", { name: first.zoneName })).toBeVisible();
    await expect(supportPage.getByRole("link", { name: START_SUBSCRIPTION })).toHaveCount(0);
    const purchase = page.locator('form[action*="create_session"]').first();
    const post = await supportPage.request.post("/manage/vendor/plan/create_session", {
      form: {
        a: accountToken,
        existing_zones: "1",
        auth_token: await supportPage.locator('input[name="auth_token"]').first().inputValue(),
        product_id: await purchase.locator('input[name="product_id"]').inputValue(),
        price_id: await purchase.locator('input[name="price_id"]').inputValue(),
      },
      maxRedirects: 0,
    });
    expect(post.status()).toBe(403);
    const picker = await supportPage.goto(page.url());
    expect(picker?.status()).toBe(403);
  } finally {
    await support.close();
  }
});

test("a zone's plan list counts the account's approved zones", async ({ page, context, browser }) => {
  test.skip(realStripe, "the stripe-gw stub's products answer for zones=2");
  // The stub's Personal plan covers one zone (MaxZones 1); Production covers four.
  const personal = { product: "prod_HKAEosLuFsXC7c", price: "price_1K2YDO2ZWuSKvxWMLdJLsrCv" };
  await loginAs(context, uniqueTestEmail("vendor-zonecount"));
  const approved = freshZoneData("za");
  const approvedToken = await createAndSubmitPendingZone(page, approved);
  const admin = await loginAsVendorAdmin(browser, uniqueTestEmail("vendor-zonecount-admin"));
  try {
    expect(await isVendorAdmin(admin.page), VENDOR_ADMIN_REQUIRED).toBe(true);
    await approveZone(admin.page, approvedToken, approved.zoneName, { grant: false });
  } finally {
    await admin.context.close();
  }

  // A second zone is priced with the approved one: two zones.
  await createNewZone(page, freshZoneData("zb"));
  const card = (name: string) => page.locator(".product-group > .col").filter({ has: page.locator("b", { hasText: name }) });
  await expect(card("Personal")).toContainText("This plan cannot cover this zone together with your approved zones and their devices.");
  await expect(card("Personal").locator('form[action*="create_session"]')).toHaveCount(0);
  await expect(card("Production").locator('form[action*="create_session"]').first()).toBeVisible();

  // Checkout prices the same way, so a hand-made POST for the one-zone plan is refused.
  const purchase = card("Production").locator('form[action*="create_session"]').first();
  const action = new URL((await purchase.getAttribute("action"))!, page.url());
  const post = await page.request.post(action.toString(), {
    form: {
      a: await purchase.locator('input[name="a"]').inputValue(),
      auth_token: await purchase.locator('input[name="auth_token"]').inputValue(),
      product_id: personal.product,
      price_id: personal.price,
    },
    maxRedirects: 0,
  });
  expect(post.status()).toBe(200);
  expect(await post.text()).toContain("That plan is unavailable.");
});

/**
 * Submit with the covered vendor's plain button on the zone's show page,
 * which `page` must already show, and check the confirmation. `button` is
 * anchored because "Resubmit for production" contains "submit for production".
 */
async function plainSubmit(page: Page, zoneName: string, button: RegExp) {
  await expect(page.getByRole("button", { name: SUBMIT_CONTROL }), "one plain submit control").toHaveCount(1);
  await expect(page.locator('textarea[name="opensource_info"]'), "no open-source justification form").toHaveCount(0);
  await expect(page.locator('input[name="opensource_request"]'), "no opensource_request field").toHaveCount(0);
  await Promise.all([
    page.waitForNavigation({ waitUntil: "load" }),
    page.getByRole("button", { name: button }).click(),
  ]);
  await expectNoErrorBleed(page, page.url());
  await expect(errorAlerts(page)).toHaveCount(0);
  // The ticket paragraph in submitted.html renders only for an uncovered vendor.
  await expectSubmitted(page, zoneName);
  await expect(page.locator("body")).not.toContainText("You'll get an email shortly with a ticket number");
}

/**
 * A covered New zone over its plan limits: the show page has the upgrade
 * message and no submit control, a crafted POST to /manage/vendor/submit gets
 * the upgrade message again, and the Go gate refuses SubmitVendorZone.
 */
async function expectOverLimitRefusal(page: Page, fixture: Fixture, idToken: string) {
  await expectCleanPage(page, bust(zonePath(idToken)));
  await expect(page.getByText(UPGRADE_MESSAGE)).toBeVisible();
  await expect(page.getByRole("button", { name: UPGRADE_BUTTON }), "no upgrade offer").toHaveCount(0);
  await expect(page.getByRole("button", { name: SUBMIT_CONTROL })).toHaveCount(0);
  await expect(page.locator('form[action*="/manage/vendor/submit"]')).toHaveCount(0);
  await expect(page.locator('textarea[name="opensource_info"]')).toHaveCount(0);

  // The show page has no submit form, and the only other form with an
  // auth_token is the sidebar's "New account" form (a=new), so take id, a and
  // auth_token from the edit form (form.html:15-17).
  await expectCleanPage(page, bust(zonePath(idToken, "edit")));
  const form = page.locator('form[action="/manage/vendor/zone"]');
  const post = await page.request.post("/manage/vendor/submit", {
    form: {
      id: await form.locator('input[name="id"]').inputValue(),
      a: await form.locator('input[name="a"]').inputValue(),
      auth_token: await form.locator('input[name="auth_token"]').inputValue(),
    },
  });
  expect(post.status(), "the crafted submit POST").toBe(200);
  const body = await post.text();
  expect(body, "the crafted submit gets the upgrade message again").toContain(UPGRADE_MESSAGE);
  // The upgrade message alone doesn't prove the Perl gate refused: had
  // render_submit called SubmitVendorZone, Go's refusal would render in the
  // _errors.html alert with a Trace ID (Vendor.pm:429-440), and render_zone
  // would still add the upgrade message for this New zone.
  expect(body, "Perl refuses before calling SubmitVendorZone").not.toContain(SUBSCRIPTION_REQUIRED);
  expect(body, "no API error alert").not.toContain("alert-danger");
  expect(body, "no API error Trace ID").not.toContain("Trace ID");

  await expectSubmitRefused(fixture.sessionToken, fixture.accountToken, idToken, "the owner");
  expect((await getVendorZone(fixture.sessionToken, idToken)).status).toBe("New");
}

// Subscription row, covered rows, coverage gate (covered).
test("a covered vendor gets a plain submit and stays off the open-source path", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ subscription: { maxZones: 1, maxDevices: 10000 } });
  await installSession(context, fixture.sessionToken);
  const data = freshZoneData("cv"); // 5,000 devices
  const { idToken } = zoneUrlParams(await createNewZone(page, data));

  await plainSubmit(page, data.zoneName, /^Submit for production/);

  await expectCleanPage(page, bust("/manage/vendor"));
  const zoneLink = page.locator(`a[href*="id=${idToken}"]`);
  await expect(page.locator("p").filter({ has: zoneLink }).locator("i"), "a covered Pending zone").toHaveText("Processing");
  const plan = await currentPlanCard(page);
  await expect(plan.locator("b")).toHaveText("E2E fixture");
  await expect(plan.locator(".product-details li")).toHaveText(["Up to 1 DNS zones", "Up to 10,000 client devices"]);

  // Blank until a product is chosen, but it must load.
  await expectCleanPage(page, bust("/manage/vendor/plan"));

  await expectCleanPage(page, bust(zonePath(idToken)));
  await expect(page.locator("body")).not.toContainText("Open Source information");

  const zone = await getVendorZone(fixture.sessionToken, idToken);
  expect(zone.status).toBe("Pending");
  expect(zone.opensourceRequested).toBe(false);
  expect(zone.opensourceApproved, "the grant is undecided").toBeUndefined();
});

// Coverage gate, over-limit, device limit.
test("a covered vendor over the device limit is refused by the site and by the API", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ subscription: { maxZones: 1, maxDevices: 5000 } });
  await installSession(context, fixture.sessionToken);
  const { idToken } = zoneUrlParams(await createNewZone(page, { ...freshZoneData("od"), deviceCount: "10000" }));

  await expectOverLimitRefusal(page, fixture, idToken);
});

// Coverage gate, over-limit, device limit, on a tiered plan: the upgrade offer.
// The fixture's e2e_ subscription doesn't exist in Stripe, so stripe-gw can't
// open a portal session for it and the page falls back to the email text. The
// real portal is stripe-checkout.spec.ts. The offer is for the zone's own
// account. A vendor admin's GET of the zone opens it there (Vendor.pm
// render_zone), with the button; a POST in the admin's own account gets a 403
// from the upgrade route.
test("a covered vendor on a tiered plan over the device limit is offered an upgrade", async ({
  page,
  context,
  browser,
  fixtures,
}) => {
  const fixture = await fixtures.create({
    subscription: { maxZones: 1, maxDevices: 5000, quantity: 5000, tiered: true },
  });
  await installSession(context, fixture.sessionToken);
  const { idToken } = zoneUrlParams(await createNewZone(page, { ...freshZoneData("ou"), deviceCount: "10000" }));

  await expectCleanPage(page, bust(zonePath(idToken)));
  await expect(page.getByText(upgradeOfferText(5000, 10000))).toBeVisible();
  await expect(page.getByText(UPGRADE_MESSAGE), "the offer replaces the email text").toHaveCount(0);
  await expect(page.getByRole("button", { name: SUBMIT_CONTROL })).toHaveCount(0);

  const admin = await loginAsVendorAdmin(browser, uniqueTestEmail("vendor-coverage-admin"));
  try {
    expect(await isVendorAdmin(admin.page), VENDOR_ADMIN_REQUIRED).toBe(true);

    const adminAccount = await resolveDefaultAccountToken(admin.page);
    expect(adminAccount, "the vendor admin's own account").not.toBe(fixture.accountToken);

    // A GET of the zone page in another account redirects into the zone's
    // account, so the admin never sees the zone with their own account current.
    await admin.page.goto(bust(`${zonePath(idToken)}&a=${encodeURIComponent(adminAccount)}`));
    await expectNoErrorBleed(admin.page, admin.page.url());
    expect(new URL(admin.page.url()).searchParams.get("a"), "the zone page opens in the zone's account").toBe(
      fixture.accountToken,
    );

    // The admin route does the same. show.html's admin form carries the
    // page's a= and the session's auth_token. Staff in the zone's account may
    // upgrade like a member.
    await adminOpenZone(admin.page, idToken);
    const adminForm = admin.page.locator('form[action="/manage/vendor/admin"]');
    await expect(adminForm.locator('input[name="a"]'), "the admin zone page opens in the zone's account").toHaveValue(
      fixture.accountToken,
    );
    await expect(admin.page.getByRole("button", { name: upgradeButtonName(10000) })).toBeVisible();

    // A POST is not redirected, so the upgrade route itself must refuse the
    // zone when the admin's own account is selected.
    const refused = await admin.page.request.post("/manage/vendor/plan/upgrade", {
      form: {
        id: idToken,
        a: adminAccount,
        auth_token: await adminForm.locator('input[name="auth_token"]').inputValue(),
      },
      maxRedirects: 0,
    });
    expect(refused.status(), "the upgrade route refuses a zone of another account").toBe(403);
  } finally {
    await admin.context.close();
  }

  await Promise.all([
    page.waitForNavigation({ waitUntil: "load" }),
    page.getByRole("button", { name: upgradeButtonName(10000) }).click(),
  ]);
  await expectNoErrorBleed(page, page.url());
  await expect(page.getByText(UPGRADE_MESSAGE), "a refused portal session shows the email text").toBeVisible();
  await expect(page.getByRole("button", { name: UPGRADE_BUTTON })).toHaveCount(0);
  await expect(page.getByRole("button", { name: SUBMIT_CONTROL })).toHaveCount(0);

  await expectSubmitRefused(fixture.sessionToken, fixture.accountToken, idToken, "the owner");
  expect((await getVendorZone(fixture.sessionToken, idToken)).status).toBe("New");
});

// Coverage gate, over-limit, zone limit. max_devices is large, so only the zone
// count can refuse. Pending zones don't count toward max_zones, so zone A is
// approved first.
test("a covered vendor at the zone limit is refused by the site and by the API", async ({
  page,
  context,
  browser,
  fixtures,
}) => {
  const fixture = await fixtures.create({ subscription: { maxZones: 1, maxDevices: 100000 } });
  await installSession(context, fixture.sessionToken);

  const first = freshZoneData("zla");
  const { idToken: firstToken } = zoneUrlParams(await createNewZone(page, first));
  await plainSubmit(page, first.zoneName, /^Submit for production/);

  const admin = await loginAsVendorAdmin(browser, uniqueTestEmail("vendor-coverage-admin"));
  try {
    expect(await isVendorAdmin(admin.page), VENDOR_ADMIN_REQUIRED).toBe(true);
    await approveZone(admin.page, firstToken, first.zoneName, { grant: false });
  } finally {
    await admin.context.close();
  }
  expect((await getVendorZone(fixture.sessionToken, firstToken)).status).toBe("Approved");
  await expectCleanPage(page, bust("/manage/vendor"));
  await expect(page.getByRole("link", { name: START_SUBSCRIPTION })).toHaveCount(0);

  const second = freshZoneData("zlb");
  const { idToken: secondToken } = zoneUrlParams(await createNewZone(page, second));
  await expectOverLimitRefusal(page, fixture, secondToken);
});

// Coverage gate, vendor admin, covered resubmit of a Rejected zone.
test("a vendor admin submits for a covered account, and the owner resubmits after a rejection", async ({
  page,
  context,
  browser,
  fixtures,
}) => {
  const fixture = await fixtures.create({ subscription: { maxZones: 1, maxDevices: 10000 } });
  await installSession(context, fixture.sessionToken);
  const data = freshZoneData("as");
  const { idToken } = zoneUrlParams(await createNewZone(page, data));

  const admin = await loginAsVendorAdmin(browser, uniqueTestEmail("vendor-coverage-admin"));
  try {
    expect(await isVendorAdmin(admin.page), VENDOR_ADMIN_REQUIRED).toBe(true);

    const adminAccount = await resolveDefaultAccountToken(admin.page);
    expect(adminAccount, "the vendor admin's own account").not.toBe(fixture.accountToken);

    // The admin's own account has no subscription. The zone page opens in the
    // zone's account (Vendor.pm render_zone), so the submit form posts that
    // account as a (show.html:100), which SubmitVendorZone requires, and the
    // zone's subscription covers the submit.
    await expectCleanPage(admin.page, bust(zonePath(idToken)));
    await expect(
      admin.page.locator('form[action="/manage/vendor/submit"] input[name="a"]'),
      "the submit form posts the zone's account",
    ).toHaveValue(fixture.accountToken);
    await plainSubmit(admin.page, data.zoneName, /^Submit for production/);

    const zone = await getVendorZone(fixture.sessionToken, idToken);
    expect(zone.status).toBe("Pending");
    expect(zone.opensourceRequested).toBe(false);
    expect(zone.opensourceApproved).toBeUndefined();

    await rejectZone(admin.page, idToken, data.zoneName);
  } finally {
    await admin.context.close();
  }

  // need_subscription is only set for New zones, so a covered Rejected zone
  // gets a plain resubmit and no open-source form.
  await expectCleanPage(page, bust(zonePath(idToken)));
  await plainSubmit(page, data.zoneName, /^Resubmit for production/);
  expect((await getVendorZone(fixture.sessionToken, idToken)).status).toBe("Pending");
});

// The billing contact on the vendor overview (billing.html). A fixture
// customer is cus_e2e_<attempt> with a saved copy of the Stripe email;
// stripe-stub.caddy answers a lookup of it with refreshed@example.com, and a
// cus_e2e_down_ customer with a gateway error. The API only seeds a customer
// together with a subscription row, so an account with a customer and no
// subscription rows (the template shows the block for it too) can't be seeded.
test.describe("billing contact", () => {
  const seed = (stripeCustomer?: StripeCustomerSeed) => ({
    subscription: { maxZones: 1, maxDevices: 10000, stripeCustomer },
  });
  // /manage/vendor sends an account with no zones to the new-zone form, so
  // every test creates one first.
  const signIn = async (page: Page, context: BrowserContext, fixture: Fixture) => {
    await installSession(context, fixture.sessionToken);
    await createNewZone(page, freshZoneData("bc"));
  };
  const BILLING_BUTTON = (page: Page) => page.getByRole("button", { name: UPDATE_BILLING_DETAILS });

  test("billing member sees the billing email", async ({ page, context, fixtures }) => {
    const fixture = await fixtures.create(seed({ billingEmail: FIXTURE_BILLING_EMAIL }));
    await signIn(page, context, fixture);

    await expectCleanPage(page, bust("/manage/vendor"));
    await expect(billingEmailLine(page)).toHaveText(`Billing email: ${FIXTURE_BILLING_EMAIL}`);
    await expect(
      page.locator('form[action="/manage/vendor/billing"]').getByRole("button", { name: UPDATE_BILLING_DETAILS }),
      "the button posts to the billing route",
    ).toBeVisible();
  });

  test("a customer without a saved email shows the button and no email", async ({ page, context, fixtures }) => {
    const fixture = await fixtures.create(seed({}));
    await signIn(page, context, fixture);

    await expectCleanPage(page, bust("/manage/vendor"));
    await expect(BILLING_BUTTON(page)).toBeVisible();
    await expect(billingEmailLine(page)).toHaveCount(0);
  });

  test("account without a Stripe customer shows no billing email", async ({ page, context, fixtures }) => {
    const fixture = await fixtures.create(seed());
    await signIn(page, context, fixture);

    await expectCleanPage(page, bust("/manage/vendor"));
    await currentPlanCard(page);
    await expect(billingEmailLine(page)).toHaveCount(0);
    await expect(BILLING_BUTTON(page)).toHaveCount(0);
    await expect(page.locator('form[action="/manage/vendor/billing"]')).toHaveCount(0);
  });

  test("member without billing permission sees no billing block", async ({ page, context, browser, fixtures }) => {
    const fixture = await fixtures.create(seed({ billingEmail: FIXTURE_BILLING_EMAIL }));
    await signIn(page, context, fixture);
    await expectCleanPage(page, bust("/manage/vendor"));
    await expect(billingEmailLine(page), "the owner sees it").toHaveCount(1);

    // Staff may view the account without managing its billing, so the API
    // doesn't send the email, and billing_return=1 doesn't make the page
    // ask the gateway: the refresh needs billing permission.
    const support = await browser.newContext();
    try {
      await loginAs(support, uniqueTestEmail("vendor-billing-support"), { grantStaff: true });
      const supportPage = await support.newPage();
      for (const query of ["", "&billing_return=1"]) {
        await expectCleanPage(supportPage, bust(`/manage/vendor?a=${fixture.accountToken}${query}`));
        await currentPlanCard(supportPage);
        await expect(billingEmailLine(supportPage)).toHaveCount(0);
        await expect(BILLING_BUTTON(supportPage)).toHaveCount(0);
        await expect(supportPage.locator("body")).not.toContainText(FIXTURE_BILLING_EMAIL);
        await expect(supportPage.locator("body")).not.toContainText(STUB_REFRESHED_EMAIL);
      }
    } finally {
      await support.close();
    }
  });

  test("returning from the portal shows and saves the email Stripe has now", async ({ page, context, fixtures }) => {
    test.skip(realStripe, "the fixture customer exists only in the stripe-gw stub, which answers with refreshed@example.com");
    const fixture = await fixtures.create(seed({ billingEmail: FIXTURE_BILLING_EMAIL }));
    await signIn(page, context, fixture);

    await expectCleanPage(page, bust(`/manage/vendor?a=${fixture.accountToken}&billing_return=1`));
    await expect(billingEmailLine(page)).toHaveText(`Billing email: ${STUB_REFRESHED_EMAIL}`);

    // The refresh saved it: the next plain page load reads the new copy.
    await expectCleanPage(page, bust(`/manage/vendor?a=${fixture.accountToken}`));
    await expect(billingEmailLine(page)).toHaveText(`Billing email: ${STUB_REFRESHED_EMAIL}`);
  });

  test("a failing gateway on return keeps the saved email and the page", async ({ page, context, fixtures }) => {
    const fixture = await fixtures.create(seed({ billingEmail: FIXTURE_BILLING_EMAIL, gatewayDown: true }));
    await signIn(page, context, fixture);

    await expectCleanPage(page, bust(`/manage/vendor?a=${fixture.accountToken}&billing_return=1`));
    await expect(errorAlerts(page)).toHaveCount(0);
    await expect(billingEmailLine(page)).toHaveText(`Billing email: ${FIXTURE_BILLING_EMAIL}`);
    await expect(BILLING_BUTTON(page)).toBeVisible();
  });
});

// The subscription status label on the plan card (billing.html). Every seeded
// status is live, so the overview lists the subscription. past_due and unpaid
// show one badge with the API's overdue_display text, incomplete shows
// "Payment pending", and active and trialing show no label.
test.describe("subscription status label", () => {
  // /manage/vendor sends an account with no zones to the new-zone form, so
  // every test creates one first.
  const signIn = async (page: Page, context: BrowserContext, fixture: Fixture) => {
    await installSession(context, fixture.sessionToken);
    await createNewZone(page, freshZoneData("ss"));
  };
  const seed = (status: SubscriptionStatus, overdueDays?: number) => ({
    subscription: { maxZones: 1, maxDevices: 10000, status, overdueDays },
  });
  const BADGE = (page: Page) => page.locator(".subscription-status");

  const overdueCases = [
    { name: "past due 23 days", status: "past_due", days: 23, label: "Overdue · 23 days" },
    { name: "unpaid 1 day", status: "unpaid", days: 1, label: "Overdue · 1 day" },
    { name: "past due 0 days", status: "past_due", days: 0, label: "Overdue · today" },
    { name: "past due with no overdue date", status: "past_due", days: undefined, label: "Overdue" },
    { name: "unpaid with no overdue date", status: "unpaid", days: undefined, label: "Overdue" },
  ] as const;

  for (const c of overdueCases) {
    test(`${c.name} shows one overdue badge`, async ({ page, context, fixtures }) => {
      const fixture = await fixtures.create(seed(c.status, c.days));
      expect(fixture.subscription?.overdueDays ?? undefined).toBe(c.days);
      await signIn(page, context, fixture);

      await expectCleanPage(page, bust("/manage/vendor"));
      const card = await currentPlanCard(page);
      await expect(card.locator(".subscription-status")).toHaveCount(1);
      await expect(card.locator(".subscription-status")).toHaveText(c.label);
      await expect(card.locator(".subscription-status")).toHaveClass(/text-bg-warning/);
      await expect(page.locator(".subscription-status-note")).toHaveCount(0);
      await expect(page.locator("body")).not.toContainText("Past due");
      await expect(page.locator("body")).not.toContainText("Unpaid");
    });
  }

  test("incomplete shows payment pending", async ({ page, context, fixtures }) => {
    const fixture = await fixtures.create(seed("incomplete"));
    await signIn(page, context, fixture);

    await expectCleanPage(page, bust("/manage/vendor"));
    const card = await currentPlanCard(page);
    await expect(card.locator(".subscription-status")).toHaveText("Payment pending");
    await expect(page.locator("body")).not.toContainText("Overdue");
  });

  for (const status of ["active", "trialing"] as const) {
    test(`${status} shows no badge`, async ({ page, context, fixtures }) => {
      const fixture = await fixtures.create(seed(status));
      await signIn(page, context, fixture);

      await expectCleanPage(page, bust("/manage/vendor"));
      await currentPlanCard(page);
      await expect(BADGE(page)).toHaveCount(0);
      await expect(page.locator("body")).not.toContainText("Overdue");
      await expect(page.locator("body")).not.toContainText("Payment pending");
    });
  }

  test("a vendor admin viewing the account sees the same badge", async ({ page, context, browser, fixtures }) => {
    const fixture = await fixtures.create(seed("past_due", 23));
    await signIn(page, context, fixture);
    await expectCleanPage(page, bust("/manage/vendor"));
    await expect(BADGE(page), "the owner sees it").toHaveText("Overdue · 23 days");

    const admin = await loginAsVendorAdmin(browser, uniqueTestEmail("vendor-status-admin"));
    try {
      await expectCleanPage(admin.page, bust(`/manage/vendor?a=${fixture.accountToken}`));
      const card = await currentPlanCard(admin.page);
      await expect(card.locator(".subscription-status")).toHaveText("Overdue · 23 days");
      await expect(admin.page.locator(".subscription-status-note")).toHaveCount(0);
    } finally {
      await admin.context.close();
    }
  });
});

// Back from Checkout (Vendor.pm _update_subscription). The stripe-gw stub
// picks its checkout/complete and checkout/session_data answers by the session
// ID, cs_e2e_<case>_<account token> (stripe-stub.caddy). The fixture's own
// subscription covers the zone, so the zone page has a real submit button.
// In every case the zone stays New: nothing is submitted for the vendor
// unless the session is known to be this zone's.
test.describe("checkout return", () => {
  test.skip(realStripe, "the session IDs are the stripe-gw stub's");

  const PAID_SUBMIT_BELOW = "Your payment went through. Submit the zone below to finish.";

  async function newCoveredZone(page: Page, context: BrowserContext, fixtures: Fixtures) {
    const fixture = await fixtures.create({ subscription: { maxZones: 5, maxDevices: 50000 } });
    await installSession(context, fixture.sessionToken);
    const { idToken } = zoneUrlParams(await createNewZone(page, freshZoneData("cr")));
    return { fixture, idToken };
  }

  function returnPath(fixture: Fixture, idToken: string, kind: string): string {
    return `/manage/vendor/plan?id=${idToken}&a=${fixture.accountToken}&session_id=cs_e2e_${kind}_${fixture.accountToken}`;
  }

  // The `name` link on the page goes to the same checkout return URL again.
  async function expectReturnLink(page: Page, name: string, fixture: Fixture, idToken: string, kind: string) {
    const url = new URL((await page.getByRole("link", { name }).getAttribute("href"))!, page.url());
    expect(url.pathname).toBe("/manage/vendor/plan");
    expect(url.searchParams.get("session_id")).toBe(`cs_e2e_${kind}_${fixture.accountToken}`);
    expect(url.searchParams.get("id")).toBe(idToken);
    expect(url.searchParams.get("a")).toBe(fixture.accountToken);
  }

  for (const [kind, what] of [
    ["sd500", "the session lookup fails"],
    ["nodebug", "the session lookup has no return URL"],
  ] as const) {
    test(`a paid checkout whose zone can't be confirmed shows the zone to submit: ${what}`, async ({
      page,
      context,
      fixtures,
    }) => {
      const { fixture, idToken } = await newCoveredZone(page, context, fixtures);

      await expectCleanPage(page, returnPath(fixture, idToken, kind));
      await expect(page.getByRole("status").filter({ hasText: PAID_SUBMIT_BELOW })).toBeVisible();
      await expect(page.getByRole("button", { name: /^Submit for production/ })).toBeVisible();
      expect((await getVendorZone(fixture.sessionToken, idToken)).status).toBe("New");
    });
  }

  test("a checkout the gateway can't complete says the payment went through and offers a retry", async ({
    page,
    context,
    fixtures,
  }) => {
    const { fixture, idToken } = await newCoveredZone(page, context, fixtures);

    const path = returnPath(fixture, idToken, "fail");
    const response = await page.goto(path);
    expect(response?.status()).toBe(500);
    await expectNoErrorBleed(page, path);
    await expect(
      page.getByRole("alert").filter({ hasText: "Your payment went through, but we couldn't record the subscription yet." }),
    ).toBeVisible();
    await expectReturnLink(page, "Try again", fixture, idToken, "fail");
    expect((await getVendorZone(fixture.sessionToken, idToken)).status).toBe("New");
  });

  test("a checkout whose payment isn't confirmed yet says so and offers to check again", async ({
    page,
    context,
    fixtures,
  }) => {
    const { fixture, idToken } = await newCoveredZone(page, context, fixtures);

    // The stub answers incomplete as live, as the API counts it; the zone
    // still waits for the payment.
    await expectCleanPage(page, returnPath(fixture, idToken, "pending"));
    await expect(
      page
        .getByRole("alert")
        .filter({ hasText: "Stripe hasn't confirmed the payment for this subscription yet (status: incomplete)." }),
    ).toBeVisible();
    await expectReturnLink(page, "Check again", fixture, idToken, "pending");
    expect((await getVendorZone(fixture.sessionToken, idToken)).status).toBe("New");
  });

  for (const [kind, what, alert] of [
    ["expired", "a subscription that won't become live", "This checkout didn't start a subscription (status: incomplete_expired)."],
    ["nosub", "no subscription (the vendor left without paying)", "This checkout didn't start a subscription."],
  ] as const) {
    test(`a checkout with ${what} sends the vendor back to start again`, async ({ page, context, fixtures }) => {
      const { fixture, idToken } = await newCoveredZone(page, context, fixtures);

      await expectCleanPage(page, returnPath(fixture, idToken, kind));
      await expect(page.getByRole("alert").filter({ hasText: alert })).toBeVisible();
      await expect(page.getByRole("link", { name: "Check again" })).toHaveCount(0);
      const back = new URL((await page.getByRole("link", { name: "Go back" }).getAttribute("href"))!, page.url());
      expect(back.pathname).toBe("/manage/vendor/zone");
      expect(back.searchParams.get("id")).toBe(idToken);
      expect((await getVendorZone(fixture.sessionToken, idToken)).status).toBe("New");
    });
  }

  test("a checkout for another account changes nothing and says so", async ({ page, context, fixtures }) => {
    const { fixture, idToken } = await newCoveredZone(page, context, fixtures);

    const path = returnPath(fixture, idToken, "other");
    const response = await page.goto(path);
    expect(response?.status()).toBe(409);
    await expectNoErrorBleed(page, path);
    await expect(
      page.getByRole("alert").filter({ hasText: "This checkout isn't for the account selected here" }),
    ).toBeVisible();
    expect((await getVendorZone(fixture.sessionToken, idToken)).status).toBe("New");
  });
});
