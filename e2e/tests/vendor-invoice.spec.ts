import { readFileSync } from "node:fs";
import path from "node:path";
import type { Browser, BrowserContext, Page } from "@playwright/test";
import { installSession, loginAs, uniqueTestEmail } from "../lib/auth";
import { resolveDefaultAccountToken } from "../lib/accounts";
import { expect, test, type Fixture, type Fixtures } from "../lib/fixtures";
import { bust, errorAlerts, expectCleanPage, expectNoErrorBleed } from "../lib/helpers";
import { intField, record, stringField } from "../lib/json";
import { runId } from "../lib/run";
import {
  createPromotion,
  finalizeInvoice,
  FULL_DISCOUNT_ONCE,
  getInvoice,
  getSubscription,
  listCustomerSubscriptionIds,
  listSubscriptionInvoiceIds,
  payInvoice,
  realStripe,
  TWENTY_PERCENT_FOR_THREE_MONTHS,
  updateCustomerEmail,
} from "../lib/stripe";
import { cancelLiveSubscriptions, getAccountSubscriptions } from "../lib/subscriptions";
import {
  ADMIN_FORM,
  adminOpenZone,
  APPROVE_BUTTON,
  approveZone,
  billingEmailLine,
  createAndSubmitPendingZone,
  createNewZone,
  currentPlanCard,
  expectSubmitted,
  freshZoneData,
  getVendorZone,
  withAdmin,
  zoneUrlParams,
} from "../lib/vendor";

// Invoicing a vendor account for an agreed subscription: the form, the
// preview and the confirm step (lib/NTPPool/Control/Vendor.pm
// render_invoice_*, tpl/vendor/invoice_form.html, invoice_preview.html).
//
// The stack's stripe-gw is the stub (e2e/stack/stripe-stub.caddy), which
// answers every invoice preview with the same invoice,
// stack/stripe-stub/api/v1/invoice/preview.json: $1,234.00 due now,
// $1,500.00 a year after, "20% off for 3 months", a quantity of 12,345 and a
// Stripe customer email of ap@example.com. The API still resolves the terms
// against the account's zones, so the zones, device total and payment terms
// on the preview page are the API's. The stub has no invoice creation. The one create here ends at
// the stub's 502, which is the error path; creating a subscription is
// checked against the Stripe sandbox (E2E_STRIPE, the "real Stripe" tests at
// the end). The tests that read the stub's numbers skip on a real-Stripe stack.

test.describe.configure({ timeout: 150_000 });

const INVOICE_LINK = "Create an invoiced subscription";
const ZONE_INVOICE_LINK = "Create an invoiced subscription for this zone";
const LIVE_SUBSCRIPTION = "This account already has a live subscription.";

// The plan the invoice form offers for the stub's price.
const STUB_PLAN = /Production.*per year/;

// The stub's answer to PreviewInvoice. Its quantity matches no device total
// here, so the page can't pass the zone total off as the stub's quantity.
const STUB_PREVIEW_FILE = path.join(__dirname, "../stack/stripe-stub/api/v1/invoice/preview.json");
const STUB_PREVIEW = (() => {
  const label = "stripe-stub invoice/preview.json";
  const json = record(JSON.parse(readFileSync(STUB_PREVIEW_FILE, "utf8")), label);
  return {
    priceId: stringField(json.price_id, `${label} price_id`),
    planName: stringField(json.plan_name, `${label} plan_name`),
    interval: stringField(json.interval_display, `${label} interval_display`),
    quantity: intField(json.quantity, `${label} quantity`),
    currency: stringField(json.currency, `${label} currency`),
    amountDue: intField(json.amount_due, `${label} amount_due`),
    amountDueDisplay: stringField(json.amount_due_display, `${label} amount_due_display`),
    recurringAmount: intField(json.recurring_amount, `${label} recurring_amount`),
    recurringAmountDisplay: stringField(json.recurring_amount_display, `${label} recurring_amount_display`),
    discount: stringField(json.discount_description, `${label} discount_description`),
    customerEmail: stringField(json.customer_email, `${label} customer_email`),
  };
})();
const STUB_PRICE_ID = STUB_PREVIEW.priceId;
const STUB_CUSTOMER_EMAIL = STUB_PREVIEW.customerEmail;

/** A device count as the preview page prints it (Template's format_number). */
const devices = (n: number) => n.toLocaleString("en-US");

interface ZoneSeed {
  name: string;
  token: string;
  devices: string;
}

interface InvoiceAccount {
  accountToken: string;
  /** The owner's session, for API reads of the account. */
  ownerSessionToken: string;
  /** Approved zones, 5,000 and 10,000 devices. */
  approved: ZoneSeed[];
  /** The Pending zone the agreement is for, 2,500 devices. */
  pending: ZoneSeed;
}

/** The confirm form on the preview page. */
const CREATE_FORM = 'form[action="/manage/vendor/invoice/create"]';

interface InvoiceOptions {
  terms: "standard" | "negotiated";
  email: string;
  days?: string;
  promotionCode?: string;
  draft?: boolean;
  quantity?: string;
  /** The billing country; DE unless set. */
  country?: string;
}

const invoiceUrl = (accountToken: string, zoneToken?: string) =>
  `/manage/vendor/invoice?a=${encodeURIComponent(accountToken)}` +
  (zoneToken ? `&id=${encodeURIComponent(zoneToken)}` : "");

/**
 * The owner (logged in on `page`/`context`) has two Approved zones and a
 * Pending one: the account an invoice is for. A vendor admin approves them.
 */
async function accountWithZones(browser: Browser, page: Page, context: BrowserContext): Promise<InvoiceAccount> {
  const { sessionToken: ownerSessionToken } = await loginAs(context, uniqueTestEmail("vendor-invoice-owner"));
  const accountToken = await resolveDefaultAccountToken(page);

  const seeds = [
    { ...freshZoneData("ia"), deviceCount: "5000" },
    { ...freshZoneData("ib"), deviceCount: "10000" },
    { ...freshZoneData("ic"), deviceCount: "2500" },
  ];
  const zones: ZoneSeed[] = [];
  for (const seed of seeds) {
    const token = await createAndSubmitPendingZone(page, seed);
    zones.push({ name: seed.zoneName, token, devices: seed.deviceCount });
  }

  await withAdmin(browser, "vendor-invoice-approver", async (ap) => {
    for (const zone of zones.slice(0, 2)) {
      await approveZone(ap, zone.token, zone.name, { grant: false });
    }
  });
  return { accountToken, ownerSessionToken, approved: zones.slice(0, 2), pending: zones[2] };
}

/** Fill the form's terms fields; zones and quantity are left as the page has them. */
async function fillTerms(page: Page, opts: InvoiceOptions) {
  await page.locator(`#terms_${opts.terms}`).check();
  await page.locator("#price_id").selectOption({ label: await planLabel(page) });
  await page.locator("#billing_email").fill(opts.email);
  await page.locator("#billing_country").fill(opts.country ?? "DE");
  await page.locator("#days_until_due").selectOption(opts.days ?? "30");
  if (opts.promotionCode !== undefined) await page.locator("#promotion_code").fill(opts.promotionCode);
  if (opts.draft) await page.locator("#save_as_draft_yes").check();
  if (opts.quantity !== undefined) await page.locator("#quantity").fill(opts.quantity);
}

/** The label of the stub's Production yearly plan in the plan select. */
async function planLabel(page: Page): Promise<string> {
  const labels = await page.locator("#price_id option").allInnerTexts();
  const label = labels.find((text) => STUB_PLAN.test(text));
  expect(label, `a plan matching ${STUB_PLAN} in ${JSON.stringify(labels)}`).toBeTruthy();
  return label!;
}

async function submitPreview(page: Page) {
  await Promise.all([
    page.waitForNavigation({ waitUntil: "load" }),
    page.getByRole("button", { name: "Preview invoice" }).click(),
  ]);
  await expectNoErrorBleed(page, page.url());
}

async function authToken(page: Page): Promise<string> {
  await expectCleanPage(page, bust("/manage/account"));
  return page.locator('input[name="auth_token"]').first().inputValue();
}

test("vendor admin sees the invoice action on an account without a subscription", async ({ page, context, browser }) => {
  const account = await accountWithZones(browser, page, context);
  const overview = `/manage/vendor?a=${encodeURIComponent(account.accountToken)}`;

  // The account's own billing member can start a checkout, not an invoice.
  await expectCleanPage(page, bust(overview));
  await expect(page.getByRole("link", { name: "Start a subscription" })).toBeVisible();
  await expect(page.getByRole("link", { name: INVOICE_LINK })).toHaveCount(0);
  // INVOICE_LINK without exact also matches ZONE_INVOICE_LINK, so this
  // covers both forms of the zone page's link.
  await expectCleanPage(page, bust(`/manage/vendor/zone?id=${account.pending.token}`));
  await expect(page.getByRole("link", { name: INVOICE_LINK })).toHaveCount(0);

  await withAdmin(browser, "vendor-invoice-admin", async (ap) => {
    await expectCleanPage(ap, bust(overview));
    const link = ap.getByRole("link", { name: INVOICE_LINK, exact: true });
    await expect(link).toBeVisible();
    await expect(link).toHaveAttribute("href", new RegExp(`/manage/vendor/invoice\\?.*a=${account.accountToken}`));

    // The zone page offers it for the Pending zone, with the zone as the origin.
    await expectCleanPage(ap, bust(`/manage/vendor/zone?id=${account.pending.token}&a=${account.accountToken}`));
    const zoneLink = ap.getByRole("link", { name: ZONE_INVOICE_LINK });
    await expect(zoneLink).toBeVisible();
    await expect(zoneLink).toHaveAttribute("href", new RegExp(`id=${account.pending.token}`));

    // An Approved zone can't be the origin zone, so its page links to the
    // form without one.
    await expectCleanPage(
      ap,
      bust(`/manage/vendor/zone?id=${account.approved[0].token}&a=${account.accountToken}`),
    );
    await expect(ap.getByRole("link", { name: ZONE_INVOICE_LINK })).toHaveCount(0);
    const approvedLink = ap.getByRole("link", { name: INVOICE_LINK, exact: true });
    await expect(approvedLink).toBeVisible();
    await expect(approvedLink).toHaveAttribute("href", new RegExp(`a=${account.accountToken}`));
    await expect(approvedLink).not.toHaveAttribute("href", /[?&]id=/);
  });
});

test("billing member cannot open the invoice form", async ({ page, context }) => {
  await loginAs(context, uniqueTestEmail("vendor-invoice-member"));
  const accountToken = await resolveDefaultAccountToken(page);
  const token = await authToken(page);

  const get = await page.request.get(invoiceUrl(accountToken), { maxRedirects: 0 });
  expect(get.status(), "GET of the form").toBe(403);

  for (const action of ["preview", "create"]) {
    const post = await page.request.post(`/manage/vendor/invoice/${action}`, {
      form: {
        a: accountToken,
        auth_token: token,
        terms: "standard",
        price_id: STUB_PRICE_ID,
        billing_email: "billing@example.com",
        days_until_due: "30",
      },
      maxRedirects: 0,
    });
    expect(post.status(), `POST ${action}`).toBe(403);
  }
});

test("invoice preview shows the reviewed terms", async ({ page, context, browser }) => {
  test.skip(realStripe, "reads the stripe-gw stub's fixed invoice; the real-Stripe tests cover a real one");
  const account = await accountWithZones(browser, page, context);

  await withAdmin(browser, "vendor-invoice-admin", async (ap) => {
    await expectCleanPage(ap, bust(invoiceUrl(account.accountToken)));
    await expect(ap.locator("#terms_standard")).toBeChecked();
    await expect(ap.locator("#days_until_due")).toHaveValue("30");
    await expect(ap.locator("#save_as_draft_no")).toBeChecked();
    await expect(
      ap.locator("#days_until_due option"),
    ).toHaveText(["Due on receipt", "7 days", "14 days", "30 days", "45 days", "60 days"]);

    await fillTerms(ap, {
      terms: "standard",
      email: "billing@example.com",
      days: "30",
      promotionCode: "WELCOME20",
    });
    await submitPreview(ap);

    const term = (name: string) => ap.locator(`dt:text-is("${name}") + dd`);
    await expect(ap.getByRole("heading", { name: "Review the invoice" })).toBeVisible();
    await expect(term("Plan")).toHaveText(STUB_PREVIEW.planName);
    await expect(term("Quantity")).toHaveText(`${devices(STUB_PREVIEW.quantity)} devices`);
    await expect(term("First invoice")).toHaveText(STUB_PREVIEW.amountDueDisplay);
    await expect(term("Then")).toHaveText(`${STUB_PREVIEW.recurringAmountDisplay} per ${STUB_PREVIEW.interval}`);
    await expect(term("Discount")).toHaveText(STUB_PREVIEW.discount);
    await expect(term("Billing email")).toHaveText("billing@example.com");
    await expect(term("Billing address")).toHaveText("DE");
    await expect(term("Legal name")).toHaveText("The account name");
    await expect(term("VAT ID")).toHaveText("None");
    await expect(term("Payment terms")).toHaveText("Due in 30 days");
    // Standard terms cover the account's approved zones, 5,000 + 10,000
    // devices, and leave out the Pending one.
    const zones = term("Zones");
    await expect(zones).toContainText(account.approved[0].name);
    await expect(zones).toContainText(account.approved[1].name);
    await expect(zones).not.toContainText(account.pending.name);
    await expect(zones).toContainText(`${devices(15_000)} devices in these zones`);

    // The stub's customer has another email: the change is confirmed.
    const confirm = ap.locator('input[name="confirm_billing_email_change"]');
    await expect(confirm).toHaveAttribute("required", "");
    await expect(ap.locator("body")).toContainText(
      `Stripe sends this account's invoices to ${STUB_CUSTOMER_EMAIL}. Change it to billing@example.com.`,
    );

    // The confirm form posts the form's own terms, not the preview's resolved
    // ones: the API refuses a quantity or zones on standard terms.
    const create = ap.locator(CREATE_FORM);
    await expect(create.locator('input[name="quantity"]')).toHaveCount(0);
    await expect(create.locator('input[name="zone"]')).toHaveCount(0);
    await expect(create.locator('input[name="terms"]')).toHaveValue("standard");
    await expect(create.locator('input[name="billing_email"]')).toHaveValue("billing@example.com");
    await expect(create.locator('input[name="billing_country"]')).toHaveValue("DE");
    await expect(create.locator('input[name="vat_id"]')).toHaveValue("");
    await expect(create.locator('input[name="days_until_due"]')).toHaveValue("30");
    await expect(create.locator('input[name="promotion_code"]')).toHaveValue("WELCOME20");
    await expect(create.locator('input[name="reviewed_amount_due"]')).toHaveValue(String(STUB_PREVIEW.amountDue));
    await expect(create.locator('input[name="reviewed_recurring_amount"]')).toHaveValue(
      String(STUB_PREVIEW.recurringAmount),
    );
    await expect(create.locator('input[name="reviewed_currency"]')).toHaveValue(STUB_PREVIEW.currency);
    await expect(create.locator('input[name="request_id"]')).toHaveValue(
      /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/,
    );
    await expect(create.getByRole("button", { name: "Send invoice" })).toBeVisible();

    // Due on receipt, the customer's own email (nothing to confirm) and a draft.
    await expectCleanPage(ap, bust(invoiceUrl(account.accountToken)));
    await fillTerms(ap, { terms: "standard", email: STUB_CUSTOMER_EMAIL, days: "0", draft: true });
    await submitPreview(ap);
    await expect(ap.locator("body")).toContainText("Due on receipt");
    await expect(ap.locator("body")).not.toContainText("Due in 0 days");
    await expect(ap.locator('input[name="confirm_billing_email_change"]')).toHaveCount(0);
    await expect(
      ap.locator(`${CREATE_FORM} input[name="save_as_draft"]`),
    ).toHaveValue("1");
    await expect(ap.getByRole("button", { name: "Save draft in Stripe" })).toBeVisible();
  });
});

test("negotiated preview preselects approved zones and the origin zone", async ({ page, context, browser }) => {
  test.skip(realStripe, "reads the stripe-gw stub's fixed invoice; the real-Stripe tests cover a real one");
  const account = await accountWithZones(browser, page, context);

  await withAdmin(browser, "vendor-invoice-admin", async (ap) => {
    // From the Pending zone's page.
    await expectCleanPage(ap, bust(`/manage/vendor/zone?id=${account.pending.token}&a=${account.accountToken}`));
    const zoneLink = ap.getByRole("link", { name: ZONE_INVOICE_LINK });
    await expect(zoneLink).toBeVisible();
    await Promise.all([ap.waitForNavigation({ waitUntil: "load" }), zoneLink.click()]);
    await expectNoErrorBleed(ap, ap.url());
    expect(new URL(ap.url()).pathname).toBe("/manage/vendor/invoice");

    const boxes = ap.locator('input[name="zone"]');
    await expect(boxes).toHaveCount(3);
    for (let i = 0; i < 3; i++) {
      await expect(boxes.nth(i)).toBeChecked();
    }
    const rows: [ZoneSeed, string][] = [
      [account.approved[0], "5,000"],
      [account.approved[1], "10,000"],
      [account.pending, "2,500"],
    ];
    for (const [zone, devices] of rows) {
      const box = ap.locator(`input[name="zone"][value="${zone.token}"]`);
      await expect(box).toBeChecked();
      await expect(ap.locator(`label[for="${await box.getAttribute("id")}"]`)).toContainText(`${zone.name}`);
      await expect(ap.locator(`label[for="${await box.getAttribute("id")}"]`)).toContainText(`${devices} devices`);
    }
    await expect(ap.locator("#quantity")).toHaveValue("");

    // The plans show their price for standard terms: the stub's Production
    // yearly plan is $250, for the approved zones and the origin zone.
    expect(await planLabel(ap)).toBe("Production (per year): $250");
    await expect(ap.locator("#price_id + .form-text")).toContainText("3 zones and 17,500 devices");

    // Leave the origin zone checked, drop the first zone and agree a quantity.
    await ap.locator(`input[name="zone"][value="${account.approved[0].token}"]`).uncheck();
    await fillTerms(ap, { terms: "negotiated", email: STUB_CUSTOMER_EMAIL, days: "45", quantity: "20000" });
    await submitPreview(ap);

    const body = ap.locator("body");
    await expect(body).toContainText("Due in 45 days");
    await expect(body).toContainText(account.approved[1].name);
    await expect(body).toContainText(account.pending.name);
    await expect(body).not.toContainText(account.approved[0].name);
    // The zones' own total, 10,000 + 2,500, next to the agreed quantity.
    await expect(body).toContainText("12,500");

    const create = ap.locator(CREATE_FORM);
    await expect(create.locator('input[name="terms"]')).toHaveValue("negotiated");
    await expect(create.locator('input[name="quantity"]')).toHaveValue("20000");
    await expect(create.locator('input[name="zone"]')).toHaveCount(2);
    await expect(create.locator('input[name="origin_zone"]')).toHaveValue(account.pending.token);

    // A blank quantity stays blank: the zones' total is the API's to work out.
    await expectCleanPage(ap, bust(invoiceUrl(account.accountToken, account.pending.token)));
    await fillTerms(ap, { terms: "negotiated", email: STUB_CUSTOMER_EMAIL });
    await submitPreview(ap);
    await expect(ap.locator(`${CREATE_FORM} input[name="quantity"]`)).toHaveValue("");
    await expect(ap.locator("body")).toContainText("17,500");

    // An Approved origin zone is priced once: the two approved zones, once
    // each, and their 15,000 devices.
    await expectCleanPage(ap, bust(invoiceUrl(account.accountToken, account.approved[0].token)));
    await expect(ap.locator('input[name="zone"]')).toHaveCount(2);
    await expect(ap.locator("#price_id + .form-text")).toContainText("2 zones and 15,000 devices");
  });
});

test("a failed create shows the API's message and trace ID and keeps the preview", async ({ page, context, browser }) => {
  test.skip(realStripe, "reads the stripe-gw stub's fixed invoice; the real-Stripe tests cover a real one");
  const account = await accountWithZones(browser, page, context);

  await withAdmin(browser, "vendor-invoice-admin", async (ap) => {
    await expectCleanPage(ap, bust(invoiceUrl(account.accountToken)));
    await fillTerms(ap, { terms: "standard", email: STUB_CUSTOMER_EMAIL });
    await submitPreview(ap);

    // The stub has no invoice creation: the gateway answers 502.
    await Promise.all([
      ap.waitForNavigation({ waitUntil: "load" }),
      ap.getByRole("button", { name: "Send invoice" }).click(),
    ]);
    await expectNoErrorBleed(ap, ap.url());
    const alert = ap.locator(".alert-danger");
    await expect(alert).toBeVisible();
    await expect(alert).toContainText("Trace ID");
    await expect(alert).toContainText("Submitting again finishes the same invoice");

    // The preview is still there to submit again.
    await expect(ap.getByRole("heading", { name: "Review the invoice" })).toBeVisible();
    await expect(ap.locator("body")).toContainText(STUB_PREVIEW.amountDueDisplay);
    await expect(ap.getByRole("button", { name: "Send invoice" })).toBeVisible();
  });
});

test("account with a live subscription has no invoice action", async ({ page, context, browser, fixtures }) => {
  const fixture = await fixtures.create({ subscription: { maxZones: 1, maxDevices: 10000 } });
  await installSession(context, fixture.sessionToken);
  const data = freshZoneData("lv");
  const { idToken } = zoneUrlParams(await createNewZone(page, data));
  const overview = `/manage/vendor?a=${encodeURIComponent(fixture.accountToken)}`;

  await withAdmin(browser, "vendor-invoice-admin", async (ap) => {
    await expectCleanPage(ap, bust(overview));
    await expect(ap.getByRole("heading", { name: "Current plan" })).toBeVisible();
    await expect(ap.getByRole("link", { name: INVOICE_LINK })).toHaveCount(0);
    await expectCleanPage(ap, bust(`/manage/vendor/zone?id=${idToken}&a=${fixture.accountToken}`));
    await expect(ap.getByRole("link", { name: INVOICE_LINK })).toHaveCount(0);

    // A direct GET shows the refusal and no form.
    await expectCleanPage(ap, bust(invoiceUrl(fixture.accountToken, idToken)));
    await expect(ap.locator(".alert-danger")).toContainText(LIVE_SUBSCRIPTION);
    await expect(ap.locator('form[action="/manage/vendor/invoice/preview"]')).toHaveCount(0);

    // A preview posted anyway gets the API's message.
    const post = await ap.request.post("/manage/vendor/invoice/preview", {
      form: {
        a: fixture.accountToken,
        auth_token: await ap.locator('input[name="auth_token"]').first().inputValue(),
        origin_zone: idToken,
        terms: "standard",
        price_id: STUB_PRICE_ID,
        billing_email: "billing@example.com",
        billing_country: "DE",
        days_until_due: "30",
      },
      maxRedirects: 0,
    });
    expect(post.status()).toBe(200);
    const text = await post.text();
    expect(text).toContain(LIVE_SUBSCRIPTION);
    expect(text).toContain("Trace ID");
    expect(text).not.toContain("Review the invoice");
  });
});

// Approving a zone of an invoiced account (lib/NTPPool/Control/Vendor.pm
// render_admin, tpl/vendor/show.html). The fixture seeds a created agreement
// whose first invoice is in a given state, so the API's approval rule and
// billing view run as they do for a real invoice. A negotiated fixture
// covers no zone: "Add to agreement" is how a zone gets covered.

interface InvoicedZone {
  fixture: Fixture;
  zoneName: string;
  token: string;
  invoiceNumber: string;
  invoiceUrl: string;
}

/**
 * The fixture's owner creates a zone and submits it. The subscription covers
 * it, so it goes Pending without an open-source justification.
 */
async function invoicedPendingZone(
  page: Page,
  context: BrowserContext,
  fixtures: Fixtures,
  terms: "standard" | "negotiated",
  firstInvoiceStatus: "draft" | "open" | "paid",
): Promise<InvoicedZone> {
  const fixture = await fixtures.create({
    subscription: { maxZones: 5, maxDevices: 50000, agreement: { terms, firstInvoiceStatus } },
  });
  await installSession(context, fixture.sessionToken);
  const data = freshZoneData("ap");
  const { idToken } = zoneUrlParams(await createNewZone(page, data));
  await Promise.all([
    page.waitForNavigation({ waitUntil: "load" }),
    page.getByRole("button", { name: /^Submit for production/ }).click(),
  ]);
  await expectNoErrorBleed(page, page.url());
  await expectSubmitted(page, data.zoneName);
  const agreement = fixture.subscription!.agreement!;
  return {
    fixture,
    zoneName: data.zoneName,
    token: idToken,
    invoiceNumber: agreement.firstInvoiceNumber,
    invoiceUrl: `https://invoice.example.com/e2e/${fixture.attemptId}`,
  };
}

/** Click Approve on the admin zone page, with a reason when given. */
async function clickApprove(page: Page, reason?: string) {
  const form = page.locator(ADMIN_FORM);
  // A zone that carries an open-source claim has the grant pre-checked, and a
  // grant skips the invoice checks. These tests are about the invoice.
  const grant = form.locator("#opensource_grant");
  if (await grant.count()) await grant.setChecked(false);
  if (reason !== undefined) await form.locator("#approve_before_payment_reason").fill(reason);
  await Promise.all([
    page.waitForNavigation({ waitUntil: "load" }),
    form.locator(APPROVE_BUTTON).click(),
  ]);
  await expectNoErrorBleed(page, page.url());
}

test("approver sees the unpaid first invoice", async ({ page, context, browser, fixtures }) => {
  const zone = await invoicedPendingZone(page, context, fixtures, "standard", "open");

  await withAdmin(browser, "vendor-invoice-admin", async (ap) => {
    await adminOpenZone(ap, zone.token);
    const body = ap.locator("body");
    await expect(body).toContainText("standard terms");
    await expect(body).toContainText(`First invoice ${zone.invoiceNumber}: open`);
    await expect(ap.getByRole("link", { name: zone.invoiceNumber })).toHaveAttribute("href", zone.invoiceUrl);
    await expect(body).toContainText("Due");

    const reason = ap.locator(`${ADMIN_FORM} textarea[name="approve_before_payment_reason"]`);
    await expect(reason).toBeVisible();
    await expect(ap.locator('label[for="approve_before_payment_reason"]')).toHaveText("Approve before payment");
    await expect(body).toContainText(
      "Required to approve before the first invoice is paid. Recorded in this zone's log. Stripe keeps collecting the invoice.",
    );
    await expect(ap.locator(`${ADMIN_FORM} ${APPROVE_BUTTON}`)).toBeVisible();
    await expect(ap.getByRole("button", { name: "Add to agreement" })).toHaveCount(0);
  });

  // The invoice is for staff: the account's own member sees none of it.
  await expectCleanPage(page, bust(`/manage/vendor/zone?id=${zone.token}`));
  await expect(page.locator("body")).not.toContainText("First invoice");
  await expect(page.locator("#approve_before_payment_reason")).toHaveCount(0);
});

test("approve without a reason is refused", async ({ page, context, browser, fixtures }) => {
  const zone = await invoicedPendingZone(page, context, fixtures, "standard", "open");

  await withAdmin(browser, "vendor-invoice-admin", async (ap) => {
    await adminOpenZone(ap, zone.token);
    await clickApprove(ap, "   ");
    const alert = errorAlerts(ap);
    await expect(alert).toContainText(`Invoice ${zone.invoiceNumber} isn't paid yet`);
    await expect(alert).toContainText("Enter a reason to approve before payment.");
    await expect(alert).toContainText("Trace ID");
    await expect(ap.locator("body")).not.toContainText(`${zone.zoneName} approved`);
    // The form is still there to try again.
    await expect(ap.locator("#approve_before_payment_reason")).toBeVisible();
  });
  expect((await getVendorZone(zone.fixture.sessionToken, zone.token)).status).toBe("Pending");
});

test("a draft first invoice needs a reason too", async ({ page, context, browser, fixtures }) => {
  const zone = await invoicedPendingZone(page, context, fixtures, "standard", "draft");

  await withAdmin(browser, "vendor-invoice-admin", async (ap) => {
    await adminOpenZone(ap, zone.token);
    await expect(ap.locator("body")).toContainText("First invoice: draft");
    await clickApprove(ap);
    await expect(errorAlerts(ap)).toContainText(
      "The first invoice is still a draft in Stripe. Enter a reason to approve before payment.",
    );
  });
  expect((await getVendorZone(zone.fixture.sessionToken, zone.token)).status).toBe("Pending");
});

test("approve before payment records the reason", async ({ page, context, browser, fixtures }) => {
  const zone = await invoicedPendingZone(page, context, fixtures, "standard", "open");
  const reason = "Net 30 agreed with the vendor's AP";

  await withAdmin(browser, "vendor-invoice-admin", async (ap) => {
    await adminOpenZone(ap, zone.token);
    await clickApprove(ap, reason);
    await expect(errorAlerts(ap)).toHaveCount(0);
    await expect(ap.locator("body")).toContainText(`${zone.zoneName} approved`);

    // The zone history shows the early approval and why.
    await adminOpenZone(ap, zone.token);
    const history = ap.locator("#logs");
    await expect(history).toContainText(`Vendor zone approved before payment: ${zone.zoneName}`);
    await expect(history).toContainText(reason);
  });
  expect((await getVendorZone(zone.fixture.sessionToken, zone.token)).status).toBe("Approved");
});

test("paid first invoice approves normally", async ({ page, context, browser, fixtures }) => {
  const zone = await invoicedPendingZone(page, context, fixtures, "standard", "paid");

  await withAdmin(browser, "vendor-invoice-admin", async (ap) => {
    await adminOpenZone(ap, zone.token);
    await expect(ap.locator("body")).toContainText(`First invoice ${zone.invoiceNumber}: paid`);
    await expect(ap.locator("#approve_before_payment_reason")).toHaveCount(0);
    await clickApprove(ap);
    await expect(errorAlerts(ap)).toHaveCount(0);
    await expect(ap.locator("body")).toContainText(`${zone.zoneName} approved`);

    await adminOpenZone(ap, zone.token);
    await expect(ap.locator("#logs")).not.toContainText("before payment");
  });
  expect((await getVendorZone(zone.fixture.sessionToken, zone.token)).status).toBe("Approved");
});

test("negotiated zone outside the agreement needs adding first", async ({ page, context, browser, fixtures }) => {
  // Paid, so the zone's coverage is the only thing in the way.
  const zone = await invoicedPendingZone(page, context, fixtures, "negotiated", "paid");

  await withAdmin(browser, "vendor-invoice-admin", async (ap) => {
    await adminOpenZone(ap, zone.token);
    await expect(ap.locator("body")).toContainText("negotiated terms");
    await expect(ap.locator("body")).toContainText("isn't in the negotiated agreement");
    await expect(ap.locator(`${ADMIN_FORM} ${APPROVE_BUTTON}`)).toHaveCount(0);
    await expect(ap.locator(ADMIN_FORM).getByRole("button", { name: "Add to agreement" })).toBeVisible();

    await Promise.all([
      ap.waitForNavigation({ waitUntil: "load" }),
      ap.getByRole("button", { name: "Add to agreement" }).click(),
    ]);
    await expectNoErrorBleed(ap, ap.url());
    await expect(errorAlerts(ap)).toHaveCount(0);
    await expect(ap.locator("body")).toContainText(`${zone.zoneName} added to the agreement`);

    // Covered now: Approve replaces the add button.
    await expect(ap.getByRole("button", { name: "Add to agreement" })).toHaveCount(0);
    await expect(ap.locator("#logs")).toContainText(`Zone added to the negotiated agreement: ${zone.zoneName}`);
    await clickApprove(ap);
    await expect(errorAlerts(ap)).toHaveCount(0);
    await expect(ap.locator("body")).toContainText(`${zone.zoneName} approved`);
  });
  expect((await getVendorZone(zone.fixture.sessionToken, zone.token)).status).toBe("Approved");
});

// "Add to agreement" changes the zone, so render_admin acts on it only for a
// POST, which manage_dispatch checks for the auth_token. A link carrying the
// parameter shows the pending list and leaves the agreement as it was.
test("Add to agreement acts only on a POST", async ({ page, context, browser, fixtures }) => {
  const zone = await invoicedPendingZone(page, context, fixtures, "negotiated", "paid");

  await withAdmin(browser, "vendor-invoice-admin", async (ap) => {
    await expectCleanPage(
      ap,
      bust(`/manage/vendor/admin?id=${encodeURIComponent(zone.token)}&add_agreement_zone=1`),
    );
    await expect(ap.locator('h3:has-text("Pending zones")')).toBeVisible();
    await expect(ap.locator("body")).not.toContainText(`${zone.zoneName} added to the agreement`);

    // Still outside the agreement.
    await adminOpenZone(ap, zone.token);
    await expect(ap.locator("body")).toContainText("isn't in the negotiated agreement");
    await expect(ap.locator("#logs")).not.toContainText("Zone added to the negotiated agreement");

    // The same request as a POST with the form's auth_token adds it.
    const form = ap.locator(ADMIN_FORM);
    const post = await ap.request.post("/manage/vendor/admin", {
      form: {
        id: zone.token,
        auth_token: await form.locator('input[name="auth_token"]').inputValue(),
        a: await form.locator('input[name="a"]').inputValue(),
        add_agreement_zone: "1",
      },
    });
    expect(post.status()).toBe(200);
    expect(await post.text()).toContain(`${zone.zoneName} added to the agreement`);

    await adminOpenZone(ap, zone.token);
    await expect(ap.locator("body")).not.toContainText("isn't in the negotiated agreement");
    await expect(ap.locator(`${ADMIN_FORM} ${APPROVE_BUTTON}`)).toBeVisible();
  });
  expect((await getVendorZone(zone.fixture.sessionToken, zone.token)).status).toBe("Pending");
});

// Real Stripe (E2E_STRIPE=1 e2e/stack/up): invoices for a vendor account
// created, sent, paid and edited in the Stripe test sandbox through the real
// stripe-gw. The spec calls the sandbox itself (lib/stripe.ts) for what only
// Stripe can do or show: a promotion code, the invoice and subscription as
// Stripe holds them, paying, sending and a Dashboard-style customer edit. The
// API learns of those changes only from stripe-gw's webhooks, which the tests
// wait for on the zone page and the vendor overview.
//
// The account is the one the stub tests use: three zones of 5,000, 10,000 and
// 2,500 devices, the first two Approved and the 2,500-device one Pending, the
// zone the agreement is for. Every test cancels the subscription it makes;
// the stack's sweep (e2e/stack/down) covers what a failed test leaves. The
// account's Stripe customer is deleted after a pass and kept after a failure
// (stripeCustomers, lib/fixtures.ts).

test.describe("real Stripe", () => {
  test.skip(!realStripe, "needs the real stripe-gw: start the stack with E2E_STRIPE=1");
  test.describe.configure({ timeout: 360_000 });

  /** An address no one reads, per run. The invoices go to it. */
  const billingEmail = (suffix = "") => `ap+${runId()}${suffix}@example.com`;

  /** Stripe's own formatting of an amount, as the preview page shows it. */
  const usd = (minor: number) =>
    `$${(minor / 100).toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;

  interface ReviewedPreview {
    /** The first invoice, minor units, as the confirm form carries it. */
    amountDue: number;
    amountDueDisplay: string;
    quantity: number;
  }

  /** Fill the form for the Pending zone's agreement and read the preview. */
  async function previewInvoice(ap: Page, account: InvoiceAccount, opts: InvoiceOptions): Promise<ReviewedPreview> {
    await expectCleanPage(ap, bust(invoiceUrl(account.accountToken, account.pending.token)));
    await fillTerms(ap, opts);
    await submitPreview(ap);
    await expect(ap.getByRole("heading", { name: "Review the invoice" })).toBeVisible();

    const create = ap.locator(CREATE_FORM);
    const value = (name: string) => create.locator(`input[name="${name}"]`).inputValue();
    const text = (label: string) =>
      ap.locator("dt", { hasText: label }).first().locator("xpath=following-sibling::dd[1]").innerText();
    return {
      amountDue: Number(await value("reviewed_amount_due")),
      amountDueDisplay: (await text("First invoice")).trim(),
      quantity: Number((await text("Quantity")).replace(/[^0-9]/g, "")),
    };
  }

  /** Press the confirm button on the preview. */
  async function confirmInvoice(ap: Page, draft = false) {
    await Promise.all([
      ap.waitForNavigation({ waitUntil: "load" }),
      ap.getByRole("button", { name: draft ? "Save draft in Stripe" : "Send invoice" }).click(),
    ]);
    await expectNoErrorBleed(ap, ap.url());
    await expect(errorAlerts(ap)).toHaveCount(0);
  }

  async function createInvoice(ap: Page, account: InvoiceAccount, opts: InvoiceOptions): Promise<ReviewedPreview> {
    const preview = await previewInvoice(ap, account, opts);
    await confirmInvoice(ap, opts.draft);
    return preview;
  }

  /** The account's one subscription, as Stripe holds it. */
  async function accountStripeSubscription(account: InvoiceAccount) {
    const subs = await getAccountSubscriptions(account.ownerSessionToken, account.accountToken);
    expect(subs, "one subscription on the account").toHaveLength(1);
    return getSubscription(subs[0].stripeSubscriptionId);
  }


  /**
   * The admin's zone page shows `text` once stripe-gw's webhook has told the
   * API: reload until it does.
   */
  async function expectZoneInvoice(ap: Page, zoneToken: string, text: string, timeout = 90_000) {
    await expect(async () => {
      await adminOpenZone(ap, zoneToken);
      await expect(ap.locator("body")).toContainText(text, { timeout: 2_000 });
    }, `the zone page shows "${text}" (if the webhook never arrived, see the stripe-gw-app and stripe-listen logs)`).toPass({ timeout, intervals: [2_000, 3_000] });
  }

  // The zone page links the invoice number to Stripe's hosted page. Stripe's
  // hosted URL carries a token that differs between reads of the same
  // invoice, so the link is checked for the sandbox account's hosted-invoice
  // path and returned for the caller to open.
  async function expectHostedInvoiceLink(ap: Page, invoice: { number: string; hostedInvoiceUrl: string }): Promise<string> {
    const stripeAccountPath = new URL(invoice.hostedInvoiceUrl).pathname.split("/").slice(0, 3).join("/");
    const link = ap.getByRole("link", { name: invoice.number });
    await expect(link).toHaveAttribute("href", new RegExp(`^https://invoice\\.stripe\\.com${stripeAccountPath}/`));
    const href = await link.getAttribute("href");
    if (!href) throw new Error(`the link to invoice ${invoice.number} has no href`);
    return href;
  }

  async function expectApproved(ap: Page, account: InvoiceAccount) {
    await clickApprove(ap);
    await expect(errorAlerts(ap)).toHaveCount(0);
    await expect(ap.locator("body")).toContainText(`${account.pending.name} approved`);
    expect((await getVendorZone(account.ownerSessionToken, account.pending.token)).status).toBe("Approved");
  }

  test("admin invoice with an external recipient", async ({ page, context, browser, stripeCustomers }) => {
    const account = await accountWithZones(browser, page, context);
    stripeCustomers.add(account.ownerSessionToken, account.accountToken);
    const email = billingEmail();
    const promotion = await createPromotion(TWENTY_PERCENT_FOR_THREE_MONTHS);
    try {
      await withAdmin(browser, "vendor-invoice-admin", async (ap) => {
        const preview = await previewInvoice(ap, account, {
          terms: "standard",
          email,
          days: "30",
          promotionCode: promotion.code,
        });
        await expect(ap.locator("body")).toContainText("20% off for 3 months");
        await expect(ap.locator("body")).toContainText(email);
        await expect(ap.locator("body")).toContainText("Due in 30 days");
        // Standard terms: the approved zones and the zone the agreement is for.
        expect(preview.quantity).toBe(17_500);
        await expect(ap.locator('input[name="confirm_billing_email_change"]')).toHaveCount(0);

        await confirmInvoice(ap);
        expect(new URL(ap.url()).searchParams.get("msg")).toBe("invoice_sent");
        await expect(ap.locator(".alert-success")).toContainText("The invoice was sent.");
        const plan = await currentPlanCard(ap);
        await expect(plan.locator("b")).toContainText("Production");

        const sub = await accountStripeSubscription(account);
        expect(sub.collectionMethod).toBe("send_invoice");
        expect(sub.daysUntilDue).toBe(30);
        expect(sub.discountPromotionCodes).toEqual([promotion.id]);
        expect(sub.quantities).toEqual([preview.quantity]);

        const invoice = await getInvoice(sub.latestInvoiceId);
        expect(invoice.status).toBe("open");
        expect(invoice.customerEmail, "the invoice goes to the external address").toBe(email);
        expect(invoice.amountDue, "the invoice is the amount the preview showed").toBe(preview.amountDue);
        expect(usd(invoice.amountDue)).toBe(preview.amountDueDisplay);
        expect(invoice.discountTotal, "the code took something off").toBeGreaterThan(0);
      });
    } finally {
      await cancelLiveSubscriptions(account.ownerSessionToken, account.accountToken);
    }
  });

  test("double confirm creates one subscription", async ({ page, context, browser, stripeCustomers }) => {
    const account = await accountWithZones(browser, page, context);
    stripeCustomers.add(account.ownerSessionToken, account.accountToken);
    try {
      await withAdmin(browser, "vendor-invoice-admin", async (ap) => {
        await previewInvoice(ap, account, { terms: "standard", email: billingEmail() });

        // What two clicks on Confirm send: the same form, the same request ID.
        const fields = await ap.locator(CREATE_FORM).evaluate((form) => {
          const out: Record<string, string> = {};
          for (const [name, value] of new FormData(form as HTMLFormElement)) {
            if (typeof value === "string") out[name] = value;
          }
          return out;
        });
        const post = () => ap.request.post("/manage/vendor/invoice/create", { form: fields, maxRedirects: 0 });
        const responses = await Promise.all([post(), post()]);

        // Each confirm either created the invoice or (the API's
        // CreateInvoicedSubscription) found the other one still at Stripe
        // and showed the preview again with one of these messages.
        const IN_PROGRESS = [
          "This invoice is already being created.", // the other confirm holds the attempt
          "An invoice for this account is being created.", // its agreement is stored, not finished
          "Another invoice for this account is being created.", // both stored at once
        ];
        let created = 0;
        for (const [i, r] of responses.entries()) {
          const what = `confirm ${i + 1}`;
          if (r.status() === 302) {
            const location = new URL(r.headers().location, "https://manage.ntppool.test");
            expect(location.searchParams.get("msg"), `${what} redirects to invoice_sent`).toBe("invoice_sent");
            created++;
            continue;
          }
          expect(r.status(), `${what}: the invoice_sent redirect or the preview again`).toBe(200);
          const body = await r.text();
          expect(
            IN_PROGRESS.some((message) => body.includes(message)),
            `${what} shows that the other confirm is creating the invoice`,
          ).toBe(true);
        }
        expect(created, "one confirm created the invoice").toBeGreaterThan(0);

        const sub = await accountStripeSubscription(account);
        expect(await listCustomerSubscriptionIds(sub.customerId), "one subscription on the customer").toEqual([sub.id]);
        expect(await listSubscriptionInvoiceIds(sub.id), "one first invoice").toHaveLength(1);
      });
    } finally {
      await cancelLiveSubscriptions(account.ownerSessionToken, account.accountToken);
    }
  });

  test("checkout is refused after an invoice", async ({ page, context, browser, stripeCustomers }) => {
    const account = await accountWithZones(browser, page, context);
    stripeCustomers.add(account.ownerSessionToken, account.accountToken);
    try {
      // The owner's plan picker, before the invoice: its form is the fields
      // of a forced POST afterwards.
      await expectCleanPage(page, bust(`/manage/vendor/plan/existing?a=${encodeURIComponent(account.accountToken)}`));
      const picker = page
        .locator("div.col")
        .filter({ has: page.locator("b", { hasText: /^\s*Production\s*$/ }) })
        .locator('form[action*="create_session"]')
        .filter({ has: page.getByRole("button", { name: /per year/ }) });
      const field = (name: string) => picker.locator(`input[name="${name}"]`).inputValue();
      const forced = {
        a: account.accountToken,
        existing_zones: "1",
        auth_token: await field("auth_token"),
        product_id: await field("product_id"),
        price_id: await field("price_id"),
      };

      await withAdmin(browser, "vendor-invoice-admin", async (ap) => {
        await createInvoice(ap, account, { terms: "standard", email: billingEmail() });
      });

      const overview = `/manage/vendor?a=${encodeURIComponent(account.accountToken)}`;
      await expectCleanPage(page, bust(overview));
      await expect(page.getByRole("link", { name: "Start a subscription" })).toHaveCount(0);

      await expectCleanPage(page, bust(`/manage/vendor/plan/existing?a=${encodeURIComponent(account.accountToken)}`));
      await expect(page.locator("body")).toContainText(LIVE_SUBSCRIPTION);
      await expect(page.locator('form[action*="create_session"]')).toHaveCount(0);

      const response = await page.request.post("/manage/vendor/plan/create_session", { form: forced, maxRedirects: 0 });
      expect(response.status()).toBe(200);
      expect(await response.text()).toContain(LIVE_SUBSCRIPTION);

      const sub = await accountStripeSubscription(account);
      expect(await listCustomerSubscriptionIds(sub.customerId), "still one subscription on the customer").toEqual([sub.id]);
    } finally {
      await cancelLiveSubscriptions(account.ownerSessionToken, account.accountToken);
    }
  });

  test("negotiated invoice with an entered quantity", async ({ page, context, browser, stripeCustomers }) => {
    const account = await accountWithZones(browser, page, context);
    stripeCustomers.add(account.ownerSessionToken, account.accountToken);
    try {
      await withAdmin(browser, "vendor-invoice-admin", async (ap) => {
        // All three zones are checked: 5,000 + 10,000 + 2,500 devices. The
        // agreed quantity is below their total.
        const preview = await createInvoice(ap, account, {
          terms: "negotiated",
          email: billingEmail(),
          days: "14",
          quantity: "10000",
        });
        expect(preview.quantity).toBe(10_000);

        const sub = await accountStripeSubscription(account);
        expect(sub.quantities, "the item quantity is the entered one").toEqual([10_000]);
        expect(sub.daysUntilDue).toBe(14);
        const invoice = await getInvoice(sub.latestInvoiceId);
        expect(invoice.amountDue).toBe(preview.amountDue);
      });
    } finally {
      await cancelLiveSubscriptions(account.ownerSessionToken, account.accountToken);
    }
  });

  test("pay the first invoice, then approve", async ({ page, context, browser, stripeCustomers }) => {
    const account = await accountWithZones(browser, page, context);
    stripeCustomers.add(account.ownerSessionToken, account.accountToken);
    const email = billingEmail();
    try {
      await withAdmin(browser, "vendor-invoice-admin", async (ap) => {
        await createInvoice(ap, account, { terms: "standard", email });
        const sub = await accountStripeSubscription(account);
        const invoice = await getInvoice(sub.latestInvoiceId);
        expect(invoice.status).toBe("open");
        expect(invoice.number).not.toBe("");

        // Unpaid: the approver sees the invoice, linked to Stripe's hosted
        // page, and is asked for a reason.
        await expectZoneInvoice(ap, account.pending.token, `First invoice ${invoice.number}: open`);
        const hostedUrl = await expectHostedInvoiceLink(ap, invoice);
        await expect(ap.locator("#approve_before_payment_reason")).toBeVisible();

        // The recipient follows the link with no Pool session.
        const payer = await browser.newContext();
        try {
          const payerPage = await payer.newPage();
          const response = await payerPage.goto(hostedUrl);
          expect(response?.status(), "Stripe's hosted invoice page").toBe(200);
          await expect(payerPage.locator("body")).toContainText(invoice.number, { timeout: 30_000 });
        } finally {
          await payer.close();
        }

        // Paid through the API: the hosted page's card form is Stripe's, as
        // Checkout's is.
        expect((await payInvoice(invoice.id)).status).toBe("paid");
        await expectZoneInvoice(ap, account.pending.token, `First invoice ${invoice.number}: paid`);
        await expect(ap.locator("#approve_before_payment_reason")).toHaveCount(0);
        await expectApproved(ap, account);
        await adminOpenZone(ap, account.pending.token);
        await expect(ap.locator("#logs")).not.toContainText("before payment");
      });

      // An invoice confers no Pool permissions: the payer isn't a member.
      await expectCleanPage(page, bust(`/manage/account/team?a=${encodeURIComponent(account.accountToken)}`));
      await expect(page.locator("body")).not.toContainText(email);
    } finally {
      await cancelLiveSubscriptions(account.ownerSessionToken, account.accountToken);
    }
  });

  test("zero balance after discount", async ({ page, context, browser, stripeCustomers }) => {
    const account = await accountWithZones(browser, page, context);
    stripeCustomers.add(account.ownerSessionToken, account.accountToken);
    const promotion = await createPromotion(FULL_DISCOUNT_ONCE);
    try {
      await withAdmin(browser, "vendor-invoice-admin", async (ap) => {
        const preview = await createInvoice(ap, account, {
          terms: "standard",
          email: billingEmail(),
          promotionCode: promotion.code,
        });
        expect(preview.amountDue).toBe(0);
        expect(preview.amountDueDisplay).toBe("$0.00");

        const sub = await accountStripeSubscription(account);
        const invoice = await getInvoice(sub.latestInvoiceId);
        expect(invoice.status, "nothing to pay, so paid on finalization").toBe("paid");
        expect(invoice.amountDue).toBe(0);

        // Paid when it was created: no webhook to wait for, no reason to give.
        await adminOpenZone(ap, account.pending.token);
        await expect(ap.locator("body")).toContainText(`First invoice ${invoice.number}: paid`);
        await expect(ap.locator("#approve_before_payment_reason")).toHaveCount(0);
        await expectApproved(ap, account);
      });
    } finally {
      await cancelLiveSubscriptions(account.ownerSessionToken, account.accountToken);
    }
  });

  test("draft for review", async ({ page, context, browser, stripeCustomers }) => {
    const account = await accountWithZones(browser, page, context);
    stripeCustomers.add(account.ownerSessionToken, account.accountToken);
    try {
      await withAdmin(browser, "vendor-invoice-admin", async (ap) => {
        await createInvoice(ap, account, { terms: "standard", email: billingEmail(), draft: true });

        const sub = await accountStripeSubscription(account);
        const draft = await getInvoice(sub.latestInvoiceId);
        // A draft with auto_advance off is neither finalized nor emailed.
        expect(draft.status).toBe("draft");
        expect(draft.autoAdvance).toBe(false);
        expect(draft.number).toBe("");
        const dashboard = `https://dashboard.stripe.com/test/invoices/${draft.id}`;

        // The overview that follows the create says so and links the draft.
        await expect(ap.locator(".alert-success")).toContainText(
          "The invoice is a draft in Stripe. Review and send it from the Stripe Dashboard.",
        );
        await expect(ap.getByRole("link", { name: "Open the draft invoice" })).toHaveAttribute("href", dashboard);

        await adminOpenZone(ap, account.pending.token);
        await expect(ap.locator("body")).toContainText("First invoice: draft");
        await expect(ap.getByRole("link", { name: "Review it in Stripe" })).toHaveAttribute("href", dashboard);

        // Staff finalize it in the Dashboard; Stripe's "Email finalized
        // invoices" setting delivers it.
        const finalized = await finalizeInvoice(draft.id);
        expect(finalized.number).not.toBe("");
        expect(finalized.status).toBe("open");
        await expectZoneInvoice(ap, account.pending.token, `First invoice ${finalized.number}: open`);
        await expectHostedInvoiceLink(ap, finalized);
      });
    } finally {
      await cancelLiveSubscriptions(account.ownerSessionToken, account.accountToken);
    }
  });

  test("dashboard edit updates the billing email", async ({ page, context, browser, stripeCustomers }) => {
    const account = await accountWithZones(browser, page, context);
    stripeCustomers.add(account.ownerSessionToken, account.accountToken);
    const email = billingEmail();
    const edited = billingEmail("-edited");
    try {
      await withAdmin(browser, "vendor-invoice-admin", async (ap) => {
        await createInvoice(ap, account, { terms: "standard", email });
      });
      const sub = await accountStripeSubscription(account);

      const overview = `/manage/vendor?a=${encodeURIComponent(account.accountToken)}`;
      await expectCleanPage(page, bust(overview));
      await expect(billingEmailLine(page)).toHaveText(`Billing email: ${email}`);

      // An edit in the Stripe Dashboard: the page can't see it until
      // customer.updated reaches the API.
      await updateCustomerEmail(sub.customerId, edited);
      await expect(async () => {
        await expectCleanPage(page, bust(overview));
        await expect(billingEmailLine(page)).toHaveText(`Billing email: ${edited}`, { timeout: 2_000 });
      }, "the overview shows the edited billing email (if the webhook never arrived, see the stripe-gw-app and stripe-listen logs)").toPass({ timeout: 90_000, intervals: [2_000, 3_000] });
    } finally {
      await cancelLiveSubscriptions(account.ownerSessionToken, account.accountToken);
    }
  });
});
