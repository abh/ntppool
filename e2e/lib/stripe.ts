import { randomBytes } from "node:crypto";
import { intField, record, stringField, textOrEmpty, type JsonRecord } from "./json";
import { runId } from "./run";

// Direct calls to the Stripe test sandbox, for what the real-Stripe specs set
// up (promotion codes, paying an invoice, a Dashboard-style edit of
// a customer) and for checking what stripe-gw created. The key is the e2e
// restricted key; e2e/README.md lists its permissions. e2e/stack/test passes
// it to the Playwright container only for a stack started with E2E_STRIPE=1.
//
// These calls use fetch, not Playwright's request fixture: Playwright records
// a request's headers in a trace, and an Authorization header must not end up
// in one. Errors name the request and Stripe's message, never a header.

/** True when the stack runs the real stripe-gw (E2E_STRIPE=1 e2e/stack/up). */
export const realStripe = !!process.env.E2E_STRIPE;

const STRIPE_API = "https://api.stripe.com/v1";

/** The API version stripe-gw's stripe-go v87.2.0 pins; the shapes below are this version's. */
const STRIPE_VERSION = "2026-11-18.endive";

type Param = string | number | boolean | undefined | Param[] | { [key: string]: Param };
type Params = { [key: string]: Param };

function secretKey(): string {
  const key = process.env.STRIPE_SECRET_KEY;
  if (!key) {
    throw new Error(
      "STRIPE_SECRET_KEY is not set: e2e/stack/test passes the e2e key to a stack started with E2E_STRIPE=1",
    );
  }
  return key;
}

function encode(params: Params, prefix = "", out = new URLSearchParams()): URLSearchParams {
  for (const [key, value] of Object.entries(params)) {
    if (value === undefined) continue;
    const name = prefix ? `${prefix}[${key}]` : key;
    if (Array.isArray(value)) {
      value.forEach((item, i) => {
        if (typeof item === "object" && !Array.isArray(item)) {
          encode(item, `${name}[${i}]`, out);
        } else if (item !== undefined) {
          out.append(`${name}[]`, String(item));
        }
      });
    } else if (typeof value === "object") {
      encode(value, name, out);
    } else {
      out.append(name, String(value));
    }
  }
  return out;
}

/**
 * One call to the Stripe API. GET and DELETE send `params` as the query,
 * the rest as a form body. A non-2xx answer throws with Stripe's message.
 */
async function stripeApi(
  method: "GET" | "POST" | "DELETE",
  path: string,
  params: Params = {},
): Promise<JsonRecord> {
  const body = encode(params).toString();
  const query = method === "POST" || body === "" ? "" : `?${body}`;
  const response = await fetch(`${STRIPE_API}${path}${query}`, {
    method,
    headers: {
      Authorization: `Basic ${Buffer.from(`${secretKey()}:`).toString("base64")}`,
      "Stripe-Version": STRIPE_VERSION,
      ...(method === "POST" ? { "Content-Type": "application/x-www-form-urlencoded" } : {}),
    },
    body: method === "POST" ? body : undefined,
    signal: AbortSignal.timeout(30_000),
  });
  const text = await response.text();
  let data: unknown;
  try {
    data = JSON.parse(text);
  } catch {
    throw new Error(`Stripe ${method} ${path}: HTTP ${response.status}, not JSON`);
  }
  if (!response.ok) {
    const error = record(record(data, `Stripe ${method} ${path} error`).error, `Stripe ${method} ${path} error`);
    const message = typeof error.message === "string" ? error.message : "no message";
    const permission = response.status === 403 || /permission/i.test(message)
      ? " (the e2e key may lack a permission: see e2e/README.md)"
      : "";
    throw new Error(`Stripe ${method} ${path}: HTTP ${response.status}: ${message}${permission}`);
  }
  return record(data, `Stripe ${method} ${path}`);
}

/** The id of an expandable field, which is a string or an object with an id. */
function idOf(value: unknown, label: string): string {
  if (typeof value === "string") return value;
  return stringField(record(value, label).id, `${label} id`);
}

function listData(data: JsonRecord, label: string): JsonRecord[] {
  if (!Array.isArray(data.data)) throw new Error(`${label} data is missing or malformed`);
  return data.data.map((item, i) => record(item, `${label}[${i}]`));
}

function stackId(): string {
  const id = process.env.E2E_STACK_ID;
  if (!id) {
    throw new Error("E2E_STACK_ID is not set: e2e/stack/test passes it to a stack started with E2E_STRIPE=1");
  }
  return id;
}

export interface Promotion {
  /** What staff type in the form or a customer types at Checkout. */
  code: string;
  /** The promo_ ID. */
  id: string;
  couponId: string;
}

export interface PromotionSpec {
  percentOff: number;
  /** Months for "repeating"; ignored for "once". */
  months?: number;
  duration: "once" | "repeating";
}

/** 20% off for 3 months. */
export const TWENTY_PERCENT_FOR_THREE_MONTHS: PromotionSpec = { percentOff: 20, duration: "repeating", months: 3 };

/** 100% off the first invoice, which leaves nothing to pay. */
export const FULL_DISCOUNT_ONCE: PromotionSpec = { percentOff: 100, duration: "once" };

/**
 * Create a coupon and a promotion code in the sandbox, with the stack's
 * e2e_stack metadata. `e2e/stack/down` (stripe-sweep) deletes the coupon, which
 * ends the code: Stripe can't delete a promotion code. The code is unique per
 * call, so a leftover can't clash with the next run's.
 */
export async function createPromotion(spec: PromotionSpec): Promise<Promotion> {
  const tag = randomBytes(4).toString("hex");
  const metadata = { e2e_stack: stackId(), e2e_run: runId() };
  const couponId = `e2e-${stackId()}-${tag}`;
  const coupon = await stripeApi("POST", "/coupons", {
    id: couponId,
    name: `e2e ${spec.percentOff}% ${spec.duration}`,
    percent_off: spec.percentOff,
    duration: spec.duration,
    duration_in_months: spec.duration === "repeating" ? spec.months : undefined,
    metadata,
  });

  const code = `E2E${spec.percentOff}-${tag.toUpperCase()}`;
  const promotion = await stripeApi("POST", "/promotion_codes", {
    code,
    promotion: { type: "coupon", coupon: stringField(coupon.id, "coupon id") },
    metadata,
  });
  return { code, id: stringField(promotion.id, "promotion code id"), couponId };
}

export interface StripeSubscription {
  id: string;
  status: string;
  customerId: string;
  collectionMethod: string;
  /** null for a subscription that charges automatically. */
  daysUntilDue: number | null;
  /** The quantity of each item. */
  quantities: number[];
  /** The promo_ IDs of the subscription's discounts; "" for a discount without a code. */
  discountPromotionCodes: string[];
  latestInvoiceId: string;
}

export async function getSubscription(id: string): Promise<StripeSubscription> {
  const label = `Stripe subscription ${id}`;
  const sub = await stripeApi("GET", `/subscriptions/${id}`, { expand: ["discounts"] });
  const items = listData(record(sub.items, `${label} items`), `${label} items`);
  if (!Array.isArray(sub.discounts)) throw new Error(`${label} discounts is missing or malformed`);
  return {
    id: stringField(sub.id, `${label} id`),
    status: stringField(sub.status, `${label} status`),
    customerId: idOf(sub.customer, `${label} customer`),
    collectionMethod: stringField(sub.collection_method, `${label} collection_method`),
    daysUntilDue: sub.days_until_due === null || sub.days_until_due === undefined
      ? null
      : intField(sub.days_until_due, `${label} days_until_due`),
    quantities: items.map((item, i) => intField(item.quantity, `${label} item ${i} quantity`)),
    discountPromotionCodes: sub.discounts.map((d, i) => {
      const discount = record(d, `${label} discount ${i}`);
      return discount.promotion_code == null
        ? ""
        : idOf(discount.promotion_code, `${label} discount ${i} promotion_code`);
    }),
    latestInvoiceId: idOf(sub.latest_invoice, `${label} latest_invoice`),
  };
}

/** The IDs of all of a customer's subscriptions, whatever their status. */
export async function listCustomerSubscriptionIds(customerId: string): Promise<string[]> {
  const data = await stripeApi("GET", "/subscriptions", { customer: customerId, status: "all", limit: 100 });
  return listData(data, `Stripe subscriptions of ${customerId}`).map((s, i) =>
    stringField(s.id, `Stripe subscription ${i} id`));
}

export interface StripeInvoice {
  id: string;
  /** "" while a draft. */
  number: string;
  status: string;
  amountDue: number;
  customerEmail: string;
  collectionMethod: string;
  autoAdvance: boolean;
  /** "" until the invoice is finalized. */
  hostedInvoiceUrl: string;
  /** What the discounts took off, in minor units. */
  discountTotal: number;
}

export async function getInvoice(id: string): Promise<StripeInvoice> {
  const label = `Stripe invoice ${id}`;
  const inv = await stripeApi("GET", `/invoices/${id}`);
  const discounts = inv.total_discount_amounts;
  if (!Array.isArray(discounts)) throw new Error(`${label} total_discount_amounts is missing or malformed`);
  if (typeof inv.auto_advance !== "boolean") throw new Error(`${label} auto_advance is missing or malformed`);
  return {
    id: stringField(inv.id, `${label} id`),
    number: textOrEmpty(inv.number, `${label} number`),
    status: stringField(inv.status, `${label} status`),
    amountDue: intField(inv.amount_due, `${label} amount_due`),
    customerEmail: textOrEmpty(inv.customer_email, `${label} customer_email`),
    collectionMethod: stringField(inv.collection_method, `${label} collection_method`),
    autoAdvance: inv.auto_advance,
    hostedInvoiceUrl: textOrEmpty(inv.hosted_invoice_url, `${label} hosted_invoice_url`),
    discountTotal: discounts.reduce<number>(
      (sum, d, i) => sum + intField(record(d, `${label} discount ${i}`).amount, `${label} discount ${i} amount`),
      0,
    ),
  };
}

/** The IDs of the invoices a subscription has made. */
export async function listSubscriptionInvoiceIds(subscriptionId: string): Promise<string[]> {
  const data = await stripeApi("GET", "/invoices", { subscription: subscriptionId, limit: 100 });
  return listData(data, `Stripe invoices of ${subscriptionId}`).map((inv, i) =>
    stringField(inv.id, `Stripe invoice ${i} id`));
}

/** Finalize a draft invoice, as the Dashboard's "Finalize" does. */
export async function finalizeInvoice(id: string): Promise<StripeInvoice> {
  await stripeApi("POST", `/invoices/${id}/finalize`);
  return getInvoice(id);
}

/**
 * Pay an open invoice with Stripe's always-approved test card. The invoice
 * only accepts a payment method its customer has, so the test card is
 * attached to the customer first. If Stripe refuses with a permissions
 * error, the e2e key also needs "PaymentIntents: Write" or
 * "PaymentMethods: Write".
 */
export async function payInvoice(id: string): Promise<StripeInvoice> {
  const customer = idOf(record(await stripeApi("GET", `/invoices/${id}`), `Stripe invoice ${id}`).customer, `Stripe invoice ${id} customer`);
  const attached = await stripeApi("POST", "/payment_methods/pm_card_visa/attach", { customer });
  await stripeApi("POST", `/invoices/${id}/pay`, { payment_method: stringField(attached.id, "Stripe payment method id") });
  return getInvoice(id);
}

/** Change a customer's email, as an edit in the Stripe Dashboard does. */
export async function updateCustomerEmail(customerId: string, email: string): Promise<void> {
  await stripeApi("POST", `/customers/${customerId}`, { email });
}

/**
 * Delete a customer this stack created. The customer is retrieved first and
 * must carry e2e_stack metadata equal to this stack's id: the sandbox is
 * shared with the askntp devel environment, whose customers carry none. A
 * mismatch, a customer Stripe already deleted, or a refused delete throws.
 */
export async function deleteStackCustomer(customerId: string): Promise<void> {
  const label = `Stripe customer ${customerId}`;
  const customer = await stripeApi("GET", `/customers/${customerId}`);
  if (customer.deleted === true) throw new Error(`${label} is already deleted`);
  const metadata = record(customer.metadata, `${label} metadata`);
  const stack = metadata.e2e_stack;
  if (stack !== stackId()) {
    throw new Error(
      `${label} has e2e_stack ${JSON.stringify(stack ?? null)}, not this stack's ${JSON.stringify(stackId())}: not deleting it`,
    );
  }
  const deleted = await stripeApi("DELETE", `/customers/${customerId}`);
  if (deleted.deleted !== true) throw new Error(`Stripe DELETE /customers/${customerId} did not report it deleted`);
}
