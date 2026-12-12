import { readFile } from "node:fs/promises";
import type { Frame, Locator, Page } from "@playwright/test";
import { loginAs, uniqueTestEmail } from "../lib/auth";
import { expect, test } from "../lib/fixtures";
import { bust, createAccount, expectCleanPage } from "../lib/helpers";
import { record } from "../lib/json";
import {
  approveZone,
  createAndSubmitPendingZone,
  createNewZone,
  currentPlanCard,
  expectSubmitted,
  freshZoneData,
  getVendorZone,
  upgradeButtonName,
  upgradeOfferText,
  withAdmin,
  zonePath,
  zoneUrlParams,
} from "../lib/vendor";
import {
  cancelLiveSubscriptions,
  cancelSubscription,
  getAccountSubscriptions,
  waitForSubscriptionStatus,
} from "../lib/subscriptions";
import { createPromotion, getSubscription, TWENTY_PERCENT_FOR_THREE_MONTHS } from "../lib/stripe";

// A real Stripe Checkout, against the sandbox stripe-gw is configured for.
// Unlike every other spec this one talks to checkout.stripe.com, so it needs
// outbound internet and is slower.
//
// It checks both halves of the write path. The browser half: Stripe sends the
// vendor back, Perl calls stripe-gw's checkout/complete, and the subscription
// appears with the plan's real name and limits. The webhook half: cancelling
// through `api e2e subscription cancel` writes nothing itself, so the status
// only reaches the database if stripe-gw's webhook works.
//
// Each test registers the account it bills with stripeCustomers, which
// deletes that account's Stripe customer after a pass (lib/fixtures.ts).

type CheckoutFields = {
  cardNumber: Locator;
  cardExpiry: Locator;
  cardCvc: Locator;
  billingName: Locator;
  postalCode: Locator;
  submit: Locator;
  /** The promotion code field; its label is only a placeholder. */
  promotionCodeInput: Locator;
  promotionCodeApply: Locator;
  /** Where the page shows the applied code or its discount. */
  appliedPromotion: (code: string) => Locator;
};

/**
 * Stripe serves two Checkout layouts and, as of November 2026, picks one per
 * session. The older one has the form on the page with stable field ids. The
 * newer one puts the form in an iframe, without those ids; its fields are
 * found by their labels. Waits for either and returns its fields. If Stripe
 * changes a layout again, this is the function to update.
 */
async function checkoutFields(page: Page): Promise<CheckoutFields> {
  const pageCardNumber = page.locator("#cardNumber");
  const framedCardNumber = (f: Frame) => f.getByRole("textbox", { name: "Card number", exact: true });

  let form: Frame | null | undefined;
  await expect
    .poll(
      async () => {
        if (await pageCardNumber.isVisible()) {
          form = null;
          return true;
        }
        // Checkout's helper frames navigate and detach while the page
        // settles, and expect.poll stops at the first throw: a frame that
        // can't answer counts as one without the field.
        for (const f of page.frames()) {
          if (f === page.mainFrame()) continue;
          const visible = await framedCardNumber(f).isVisible().catch(() => false);
          if (visible) {
            form = f;
            return true;
          }
        }
        return false;
      },
      { message: "Stripe Checkout shows a card number field", timeout: 30_000 },
    )
    .toBe(true);

  if (!form) {
    return {
      cardNumber: pageCardNumber,
      cardExpiry: page.locator("#cardExpiry"),
      cardCvc: page.locator("#cardCvc"),
      billingName: page.locator("#billingName"),
      postalCode: page.locator("#billingPostalCode"),
      submit: page.locator(".SubmitButton"),
      ...promotionCodeFields(page),
    };
  }
  return {
    cardNumber: framedCardNumber(form),
    cardExpiry: form.getByRole("textbox", { name: "Expiration (MM/YY)" }),
    cardCvc: form.getByRole("textbox", { name: "Security code" }),
    billingName: form.getByRole("textbox", { name: "Name on card" }),
    postalCode: form.getByRole("textbox", { name: /ZIP|Postal/i }),
    submit: form.getByRole("button", { name: "Subscribe", exact: true }),
    ...promotionCodeFields(page),
  };
}

/**
 * The promotion code controls, in whichever layout `where` is. stripe-gw sets
 * allow_promotion_codes on every Checkout session, so every layout offers the
 * field. The input is on the main page (Checkout's order summary), not in the
 * card form's iframe, so these are looked up on the page. Its Apply button is
 * aria-hidden until a code is typed, so it is found by its test id.
 */
function promotionCodeFields(where: Page) {
  return {
    promotionCodeInput: where.locator("#promotionCode"),
    promotionCodeApply: where.locator('[data-testid="promotion-code-apply-button"]'),
    appliedPromotion: (code: string) => where.getByText(code).first(),
  };
}

/**
 * Pay on Stripe's hosted Checkout page with the always-approved test card
 * and wait to land back on the appropriate vendor page.
 */
async function payWithTestCard(page: Page, returned = (url: URL) => url.pathname === "/manage/vendor/plan"): Promise<string> {
  const f = await checkoutFields(page);
  await f.cardNumber.fill("4242424242424242");
  await f.cardExpiry.fill("12/34");
  await f.cardCvc.fill("123");
  await f.billingName.fill("E2E Test");
  // Asked for only in some countries; the runner's location picks one. The
  // field can show up a moment after the card fields.
  const postalCodeShown = await f.postalCode
    .waitFor({ state: "visible", timeout: 3_000 })
    .then(() => true, () => false);
  if (postalCodeShown) {
    await f.postalCode.fill("94107");
  }
  const [callback] = await Promise.all([
    page.waitForRequest((request) => {
      const url = new URL(request.url());
      return request.isNavigationRequest() && url.pathname === "/manage/vendor/plan" && url.searchParams.has("session_id");
    }, { timeout: 60_000 }),
    page.waitForURL(returned, { timeout: 60_000 }),
    f.submit.click(),
  ]);
  return new URL(callback.url()).searchParams.get("session_id")!;
}

// The account API exposes the saved subscription and its limits. The sandbox
// gateway exposes the exact Stripe item that produced that subscription.
async function checkoutItem(sessionId: string, subscriptionId: string) {
  const url = new URL("/api/v1/checkout/session_data", process.env.stripe_gw_service);
  url.searchParams.set("session_id", sessionId);
  const tokenFile = process.env.stripe_gw_token_file;
  if (!tokenFile) throw new Error("stripe_gw_token_file is required to fetch Stripe session details");
  const token = (await readFile(tokenFile, "utf8")).trim();
  if (!token) throw new Error("stripe_gw_token_file is empty");
  const response = await fetch(url, {
    headers: { Authorization: `Bearer ${token}` },
    redirect: "error",
    signal: AbortSignal.timeout(30_000),
  });
  expect(response.status, "Stripe session details").toBe(200);
  const data = record(await response.json(), "Stripe session details");
  const session = record(data.debug, "Stripe session");
  const subscription = record(session.subscription, "Stripe subscription");
  expect(subscription.id).toBe(subscriptionId);
  const items = record(subscription.items, "Stripe subscription items");
  expect(items.data).toHaveLength(1);
  return record((items.data as unknown[])[0], "Stripe subscription item");
}

async function priceFields(form: Locator) {
  return {
    product_id: await form.locator('input[name="product_id"]').inputValue(),
    price_id: await form.locator('input[name="price_id"]').inputValue(),
  };
}

test.describe("Stripe checkout", () => {
  test.skip(
    !!process.env.NTP_SKIP_STRIPE_CHECKOUT,
    "NTP_SKIP_STRIPE_CHECKOUT is set",
  );

  test("a vendor buys a plan and the webhook reports its cancellation", async ({ page, context, browser, stripeCustomers }) => {
    // Must exceed the waits this test grants itself — 60s back from Stripe, 15s
    // for the cancel CLI, 60s for the webhook — or the outer timeout fires first
    // and waitForSubscriptionStatus's "check stripe-gw's logs" hint never prints.
    test.setTimeout(180_000);

    const { sessionToken } = await loginAs(context, uniqueTestEmail("stripe-checkout"));

    const zone = freshZoneData("sc"); // 5,000 devices
    const { idToken, accountToken } = zoneUrlParams(await createNewZone(page, zone));
    stripeCustomers.add(sessionToken, accountToken);
    let cancelled = false;
    try {
      // 1. Pick a plan that covers 5,000 devices in one zone. The product list
      // is on the zone's show page: show.html PROCESSes products.html when the
      // zone is New and uncovered. /manage/vendor/plan only renders a chosen
      // product (subscription.html is one `[% IF pr %]` block) and is otherwise
      // the checkout return URL.
      await expectCleanPage(page, bust(zonePath(idToken)));
      // products.html renders one <div class="col"> per product, each with a form
      // per available price posting straight to create_session.
      const product = page.locator("div.col").filter({ hasText: "Prototyping & Development" });
      await expect(product, "the sandbox sells a plan for 5,000 devices").toBeVisible();
      const buy = product.locator('form[action*="create_session"] input[type="submit"]').first();
      await Promise.all([page.waitForURL(/checkout\.stripe\.com/), buy.click()]);

      // 2. Stripe's own hosted page.
      const checkoutSession = await payWithTestCard(page);
      await expectSubmitted(page, zone.zoneName);

      // 3. The browser path wrote the subscription: /manage/vendor's billing block
      // shows what the API stored.
      await expectCleanPage(page, bust("/manage/vendor"));
      const plan = await currentPlanCard(page);
      await expect(plan.locator("b")).toContainText("Prototyping & Development");

      const subs = await getAccountSubscriptions(sessionToken, accountToken);
      expect(subs, "one subscription on the account").toHaveLength(1);
      const sub = subs[0];
      expect(sub.stripeSubscriptionId).toMatch(/^sub_/);
      expect(sub.status).toBe("active");
      expect(sub.live).toBe(true);
      expect(sub.name).toContain("Prototyping & Development");
      expect(sub.maxDevices, "the plan covers the zone's 5,000 devices").toBeGreaterThanOrEqual(5000);
      expect((await checkoutItem(checkoutSession, sub.stripeSubscriptionId)).quantity).toBe(1);

      // The page and the API report the same limits — billing.html reads what the
      // API stored, so this is the one assertion that can catch them disagreeing.
      const limits = plan.locator(".product-details li");
      await expect(limits.nth(0)).toHaveText(`Up to ${sub.maxZones} DNS zones`);
      await expect(limits.nth(1)).toHaveText(
        `Up to ${sub.maxDevices.toLocaleString("en-US")} client devices`,
      );

      await withAdmin(browser, "stripe-flat-admin", async (admin) => {
        await approveZone(admin, idToken, zone.zoneName, { grant: false });
      });
      await expectCleanPage(page, bust(`/manage/vendor?a=${accountToken}`));
      await expect(page.getByRole("link", { name: "Start a subscription" })).toHaveCount(0);

      // 4. The webhook path: only stripe-gw's webhook can write this.
      const status = await cancelSubscription(sub.stripeSubscriptionId);
      expect(status).toBe("canceled");
      cancelled = true;

      const canceled = await waitForSubscriptionStatus(
        sessionToken,
        accountToken,
        sub.stripeSubscriptionId,
        "canceled",
      );
      expect(canceled.endedOn, "the webhook set ended_on").toBeTruthy();
      expect(canceled.live).toBe(false);
      await expectCleanPage(page, bust(`/manage/vendor?a=${accountToken}`));
      await expect(page.getByRole("link", { name: "Start a subscription" })).toBeVisible();
    } finally {
      // The body cancels it; a failed step before that leaves it live.
      if (!cancelled) await cancelLiveSubscriptions(sessionToken, accountToken);
    }
  });

  test("an existing vendor buys coverage and returns to the selected account", async ({ page, context, browser, stripeCustomers }) => {
    test.setTimeout(240_000);

    const { sessionToken } = await loginAs(context, uniqueTestEmail("stripe-existing"));
    const accountToken = await createAccount(page);
    stripeCustomers.add(sessionToken, accountToken);
    const overview = `/manage/vendor?a=${accountToken}`;
    const first = { ...freshZoneData("sea"), deviceCount: "2500" };
    const second = { ...freshZoneData("seb"), deviceCount: "500" };
    const pending = freshZoneData("sec");
    const firstToken = await createAndSubmitPendingZone(page, first, accountToken);
    const secondToken = await createAndSubmitPendingZone(page, second, accountToken);
    const pendingToken = await createAndSubmitPendingZone(page, pending, accountToken);
    // Both flat prices are available for a new 500-device zone before approval.
    const { idToken: newToken } = zoneUrlParams(
      await createNewZone(page, { ...freshZoneData("sed"), deviceCount: "500" }, accountToken),
    );
    const productForms = (label: RegExp) => page.locator("div.col")
      .filter({ has: page.locator("b", { hasText: label }) })
      .locator('form[action*="create_session"]');
    const personal = await priceFields(productForms(/Personal.*DNS Zone/).first());
    const prototype = await priceFields(productForms(/Prototyping & Development/).first());
    const form = productForms(/^\s*Production\s*$/).filter({
      has: page.getByRole("button", { name: /per year/ }),
    });
    const openPicker = async () => {
      await expectCleanPage(page, bust(overview));
      await page.getByRole("link", { name: "Start a subscription" }).click();
    };
    const postCheckout = (fields: Record<string, string>) =>
      page.request.post("/manage/vendor/plan/create_session", { form: fields, maxRedirects: 0 });
    const purchaseFields = async () => ({
      a: accountToken,
      existing_zones: "1",
      auth_token: await form.locator('input[name="auth_token"]').inputValue(),
      ...await priceFields(form),
    });
    const expectUnavailable = async (fields: Record<string, string>) => {
      const response = await postCheckout(fields);
      expect(response.status()).toBe(200);
      expect(await response.text()).toContain("That plan is unavailable.");
    };

    await withAdmin(browser, "stripe-existing-admin", async (admin) => {
      await approveZone(admin, firstToken, first.zoneName, { grant: true });
      await openPicker();
      // Personal covers one zone but only 500 devices.
      await expectUnavailable({ ...await purchaseFields(), ...personal });
      await approveZone(admin, secondToken, second.zoneName, { grant: false });
    });

    await openPicker();
    await expect(page.getByText(/This subscription covers 3,000 devices/)).toBeVisible();
    const checkout = await purchaseFields();
    // Prototyping covers 5,000 devices but only one zone.
    await expectUnavailable({ ...checkout, ...prototype });

    const conflict = await postCheckout({ ...checkout, id: pendingToken });
    expect(conflict.status()).toBe(400);
    expect((await postCheckout({ ...checkout, auth_token: "" })).status()).toBe(403);
    const get = await page.request.get("/manage/vendor/plan/create_session", {
      params: { a: accountToken, existing_zones: "1" },
      maxRedirects: 0,
    });
    expect(get.status()).toBe(302);
    const getRedirect = new URL(get.headers().location);
    expect(getRedirect.pathname).toBe("/manage/vendor");
    expect(getRedirect.searchParams.get("a")).toBe(accountToken);

    const { existing_zones: _existing, ...zoneCheckout } = checkout;
    for (const fields of [zoneCheckout, { ...zoneCheckout, id: "invalid" }, { ...zoneCheckout, id: "999999999" }]) {
      expect((await postCheckout(fields)).status()).toBe(400);
    }

    await Promise.all([
      page.waitForURL(/checkout\.stripe\.com/),
      form.getByRole("button", { name: /per year/ }).click(),
    ]);
    const returned = (url: URL) => url.pathname === "/manage/vendor" && url.searchParams.get("a") === accountToken;
    const checkoutSession = await payWithTestCard(page, returned);
    await expect(page).toHaveURL(returned);
    const plan = await currentPlanCard(page);
    await expect(plan.locator("b")).toContainText("Production");

    const subscriptions = await getAccountSubscriptions(sessionToken, accountToken);
    expect(subscriptions).toHaveLength(1);
    const [subscription] = subscriptions;
    try {
      expect(subscription.live).toBe(true);
      expect((await checkoutItem(checkoutSession, subscription.stripeSubscriptionId)).quantity).toBe(3000);
      for (const [token, status] of [[firstToken, "Approved"], [secondToken, "Approved"], [pendingToken, "Pending"]]) {
        expect((await getVendorZone(sessionToken, token)).status).toBe(status);
      }
      const replay = await page.request.get("/manage/vendor/plan", {
        params: { a: accountToken, session_id: checkoutSession, id: newToken },
        maxRedirects: 0,
      });
      expect((await getVendorZone(sessionToken, newToken)).status).toBe("New");
      expect(replay.status()).toBe(302);
      expect(returned(new URL(replay.headers().location))).toBe(true);
      await expect(page.getByRole("link", { name: "Start a subscription" })).toHaveCount(0);
      const nowLive = await postCheckout(checkout);
      expect(nowLive.status()).toBe(200);
      expect(await nowLive.text()).toContain("This account already has a live subscription.");
    } finally {
      expect(await cancelSubscription(subscription.stripeSubscriptionId)).toBe("canceled");
    }
  });

  test("checkout accepts a promotion code", async ({ page, context, stripeCustomers }) => {
    test.setTimeout(240_000);

    const { sessionToken } = await loginAs(context, uniqueTestEmail("stripe-promo"));
    const promotion = await createPromotion(TWENTY_PERCENT_FOR_THREE_MONTHS);

    const zone = freshZoneData("sp"); // 5,000 devices
    const { idToken, accountToken } = zoneUrlParams(await createNewZone(page, zone));
    stripeCustomers.add(sessionToken, accountToken);
    await expectCleanPage(page, bust(zonePath(idToken)));
    const product = page.locator("div.col").filter({ hasText: "Prototyping & Development" });
    await expect(product, "the sandbox sells a plan for 5,000 devices").toBeVisible();
    const buy = product.locator('form[action*="create_session"] input[type="submit"]').first();
    await Promise.all([page.waitForURL(/checkout\.stripe\.com/), buy.click()]);

    // The page offers the promotion code field, and takes the sandbox's code.
    const f = await checkoutFields(page);
    await expect(f.promotionCodeInput, "Checkout offers a promotion code").toBeVisible();
    await f.promotionCodeInput.fill(promotion.code);
    await f.promotionCodeApply.click();
    await expect(f.appliedPromotion(promotion.code), "Checkout shows the applied code").toBeVisible();

    await payWithTestCard(page);
    await expectSubmitted(page, zone.zoneName);

    const subs = await getAccountSubscriptions(sessionToken, accountToken);
    expect(subs, "one subscription on the account").toHaveLength(1);
    try {
      const sub = await getSubscription(subs[0].stripeSubscriptionId);
      expect(sub.discountPromotionCodes, "the subscription carries the code's discount").toEqual([promotion.id]);
    } finally {
      expect(await cancelSubscription(subs[0].stripeSubscriptionId)).toBe("canceled");
    }
  });

  test("a vendor upgrades a tiered plan through the billing portal", async ({ page, context, stripeCustomers }) => {
    // Two Stripe round trips (Checkout, then the portal) and many page loads.
    test.setTimeout(240_000);

    const { sessionToken } = await loginAs(context, uniqueTestEmail("stripe-upgrade"));

    // 1. Buy Production for zone A's 5,000 devices. Its first tier tops out
    // at 5,000, so the stored limit is exactly 5,000. The return submits
    // zone A, which stays Pending; only Approved zones count toward limits.
    const first = freshZoneData("su"); // 5,000 devices
    const { idToken: firstToken, accountToken } = zoneUrlParams(await createNewZone(page, first));
    stripeCustomers.add(sessionToken, accountToken);
    try {
      await expectCleanPage(page, bust(zonePath(firstToken)));
      const production = page
        .locator("div.col")
        .filter({ has: page.locator("b", { hasText: /^\s*Production\s*$/ }) });
      await expect(production, "the sandbox sells Production for 5,000 devices").toBeVisible();
      const buy = production.locator('form[action*="create_session"] input[type="submit"][value*="per year"]');
      await Promise.all([page.waitForURL(/checkout\.stripe\.com/), buy.click()]);
      await payWithTestCard(page);

      const boughtSubs = await getAccountSubscriptions(sessionToken, accountToken);
      expect(boughtSubs, "one subscription on the account").toHaveLength(1);
      const bought = boughtSubs[0];
      expect(bought.name).toContain("Production");
      expect(bought.maxDevices, "Production's 5,000 tier").toBe(5000);

      // 2. Zone B brings the account to 10,000 devices: a device overage on
      // one tiered subscription, so the page offers the upgrade.
      const second = { ...freshZoneData("sv"), deviceCount: "10000" };
      const { idToken: secondToken } = zoneUrlParams(await createNewZone(page, second));
      await expectCleanPage(page, bust(zonePath(secondToken)));
      await expect(page.getByText(upgradeOfferText(5000, 10000))).toBeVisible();

      // 3. Our offer button opens Stripe's billing portal, preset to 10,000.
      await Promise.all([
        page.waitForURL(/billing\.stripe\.com/),
        page.getByRole("button", { name: upgradeButtonName(10000) }).click(),
      ]);
      // Confirming is on Stripe's page; if it renames that button, this is the
      // line to update.
      await Promise.all([
        page.waitForURL(/\/manage\/vendor\/zone\?/, { timeout: 60_000 }),
        page.getByRole("button", { name: /^Confirm/ }).click(),
      ]);

      // 4. The return synced the subscription, so zone B is covered without
      // waiting for the webhook.
      const upgradedSubs = await getAccountSubscriptions(sessionToken, accountToken);
      expect(upgradedSubs, "still one subscription on the account").toHaveLength(1);
      const upgraded = upgradedSubs[0];
      expect(upgraded.stripeSubscriptionId).toBe(bought.stripeSubscriptionId);
      expect(upgraded.maxDevices, "Production's 10,000 tier").toBe(10000);

      await expectCleanPage(page, bust(zonePath(secondToken)));
      await Promise.all([
        page.waitForNavigation({ waitUntil: "load" }),
        page.getByRole("button", { name: /^Submit for production/ }).click(),
      ]);
      await expectSubmitted(page, second.zoneName);
    } finally {
      await cancelLiveSubscriptions(sessionToken, accountToken);
    }
  });
});
