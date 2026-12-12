import { randomUUID } from "node:crypto";
import { test as base, expect } from "@playwright/test";
import { runApiCli } from "./apicli";
import { runId } from "./run";
import { deleteStackCustomer } from "./stripe";
import { getAccountStripeCustomerId } from "./subscriptions";
import { boolField, idField, intField, record, stringField, textOrEmpty, type JsonRecord } from "./json";

export { expect };

// Isolated fixtures from `api e2e fixture create|cleanup` (api-dev build only).
// One attempt owns a fresh user (named with the run's tag, so global teardown
// flags it for deletion) and private account, 0 to 4 servers, at most one
// monitor and at most one subscription, and needs at least one of them. Cleanup
// removes the servers, monitors and subscription and leaves the identity
// behind.

export interface ServerSeed {
  ipVersion: 4 | 6;
  verified?: boolean;
  pendingVerification?: boolean;
  scheduledDeletion?: boolean;
  /** Already deleted: deletion date 2020-01-01. Not combinable with scheduledDeletion. */
  deleted?: boolean;
  netspeed?: number;
  /**
   * The weight the netspeed controller published, below `netspeed` (the
   * owner's target). Sent only when seeded, so specs without it keep working
   * against an older api-e2e image.
   */
  publishedNetspeed?: number;
  /** Why the published weight is below the target; needs publishedNetspeed. */
  netspeedLimit?: "ramp" | "prefix" | "phase_in";
  /** Joins this zone and its parents, for example "de". */
  zone?: string;
}

export interface FixtureServer {
  serverId: string;
  ip: string;
  ipVersion: 4 | 6;
  verificationToken: string;
  verified: boolean;
  deletionOn: string;
  netspeed: number;
  /** The seeded zone and its parents, root first, including "."; [] without a zone seed. */
  zones: string[];
}

export const MONITOR_STATUSES = ["pending", "testing", "active", "paused"] as const;
export type MonitorStatus = (typeof MONITOR_STATUSES)[number];

export const MONITOR_FAMILIES = ["ipv4", "ipv6"] as const;
export type MonitorFamilyName = (typeof MONITOR_FAMILIES)[number];

export interface MonitorFamilySeed {
  /** Defaults to "pending". */
  status?: MonitorStatus;
}

/** One logical monitor: an IPv4 row, an IPv6 row, or both sharing a TLS name. */
export type MonitorSeed = Partial<Record<MonitorFamilyName, MonitorFamilySeed>> & {
  /**
   * A pending registration for the family the monitor lacks, as the monitor
   * sends when it starts on a new address. Accepting it on the website adds
   * that address to the monitor (the "Add" case).
   */
  registration?: { ipVersion: 4 | 6 };
};

/**
 * One live subscription on the fixture account (status active unless the seed
 * sets one). quantity and tiered are what the item bought: set both for a synced row, or neither for
 * a row not synced since they were added.
 */
const SUBSCRIPTION_STATUSES = ["active", "trialing", "incomplete", "past_due", "unpaid"] as const;
export type SubscriptionStatus = (typeof SUBSCRIPTION_STATUSES)[number];

export interface SubscriptionSeed {
  maxZones: number;
  maxDevices: number;
  quantity?: number;
  tiered?: boolean;
  /**
   * The row's status. All of them are live, so the subscription still covers
   * zones and the vendor overview lists it. Defaults to active.
   */
  status?: SubscriptionStatus;
  /**
   * Seeds overdue_since as this many days before now, so the vendor overview
   * shows "Overdue · N days" (0 shows "Overdue · today"). An integer of at
   * least 0, and only with a status of past_due or unpaid. Left out, the row
   * has no overdue date and the label is just "Overdue".
   */
  overdueDays?: number;
  /**
   * Makes the subscription an invoiced one: a created agreement whose first
   * invoice is in the given state. A negotiated agreement starts with no
   * covered zones; a test adds them through "Add to agreement".
   */
  agreement?: AgreementSeed;
  /**
   * Links the fixture account to a fake Stripe customer, cus_e2e_<attemptId>,
   * with the given saved billing email. The API only takes a customer
   * together with a subscription. The stack's stripe-gw stub answers a
   * lookup of the customer with refreshed@example.com, or with an error when
   * gatewayDown is set, so the customer's ID is cus_e2e_down_<attemptId>.
   */
  stripeCustomer?: StripeCustomerSeed;
}

export interface StripeCustomerSeed {
  /** The saved copy of the customer's email; omitted leaves it unset. */
  billingEmail?: string;
  gatewayDown?: boolean;
}

const AGREEMENT_TERMS = ["standard", "negotiated"] as const;
const INVOICE_STATUSES = ["draft", "open", "paid", "void", "uncollectible"] as const;

export interface AgreementSeed {
  terms: (typeof AGREEMENT_TERMS)[number];
  firstInvoiceStatus: (typeof INVOICE_STATUSES)[number];
}

export interface FixtureAgreement {
  agreementId: string;
  terms: AgreementSeed["terms"];
  /** e2e_in_<attemptId>. */
  firstInvoiceId: string;
  /** Empty for a draft, which has no number yet. */
  firstInvoiceNumber: string;
  firstInvoiceStatus: AgreementSeed["firstInvoiceStatus"];
}

export interface FixtureSeed {
  servers?: ServerSeed[];
  monitors?: MonitorSeed[];
  subscription?: SubscriptionSeed;
}

export interface FixtureMonitorFamily {
  monitorId: string;
  idToken: string;
  ip: string;
  status: MonitorStatus;
}

export interface FixtureRegistration {
  registrationId: string;
  /** The token in the confirm URL, /manage/monitors/confirm/<token>. */
  verificationToken: string;
  /** The address the registration adds. */
  ip: string;
}

export interface FixtureMonitor {
  tlsName: string;
  ipv4?: FixtureMonitorFamily;
  ipv6?: FixtureMonitorFamily;
  /** Only when the seed asked for one. */
  registration?: FixtureRegistration;
}

export interface FixtureSubscription {
  subscriptionId: string;
  /** e2e_<attemptId>, which is how cleanup finds the row. */
  stripeSubscriptionId: string;
  status: SubscriptionStatus;
  /** null unless the seed set overdueDays. */
  overdueDays: number | null;
  /** The stored overdue_since in RFC 3339; null unless the seed set overdueDays. */
  overdueSince: string | null;
  maxZones: number;
  maxDevices: number;
  /** null when the seed left it unset. */
  quantity: number | null;
  /** null when the seed left it unset. */
  tiered: boolean | null;
  /** null unless the seed had an agreement. */
  agreement: FixtureAgreement | null;
  /** null unless the seed had a stripeCustomer. */
  stripeCustomerId: string | null;
  /** null unless the seed had a stripeCustomer with a billingEmail. */
  stripeBillingEmail: string | null;
}

export interface Fixture {
  attemptId: string;
  accountToken: string;
  accountId: string;
  userId: string;
  email: string;
  sessionToken: string;
  servers: FixtureServer[];
  monitors: FixtureMonitor[];
  /** null when the seed had no subscription. */
  subscription: FixtureSubscription | null;
}

export interface Fixtures {
  create(seed: FixtureSeed): Promise<Fixture>;
}

/** A created family of a fixture monitor; throws when it wasn't requested. */
export function monitorFamily(monitor: FixtureMonitor, name: MonitorFamilyName): FixtureMonitorFamily {
  const family = monitor[name];
  if (!family) throw new Error(`fixture monitor ${monitor.tlsName} has no ${name} row`);
  return family;
}

type NormalizedServer = ServerSeed & { netspeed: number };
type NormalizedMonitor = Partial<Record<MonitorFamilyName, MonitorStatus>> & { registration?: 4 | 6 };

function normalizeServers(seeds: ServerSeed[]): NormalizedServer[] {
  if (seeds.length > 4) throw new Error("fixture allows at most 4 servers");
  return seeds.map((seed, index) => {
    if (seed.ipVersion !== 4 && seed.ipVersion !== 6) {
      throw new Error(`server seed ${index} has unsupported ipVersion`);
    }
    if (seed.verified && seed.pendingVerification) {
      throw new Error(`server seed ${index} cannot be verified and pending`);
    }
    if (seed.deleted && seed.scheduledDeletion) {
      throw new Error(`server seed ${index} cannot be deleted and scheduled for deletion`);
    }
    if (seed.zone === "") {
      throw new Error(`server seed ${index} has an empty zone`);
    }
    const netspeed = seed.netspeed ?? 512;
    if (!Number.isInteger(netspeed) || netspeed < 0) {
      throw new Error(`server seed ${index} has invalid netspeed`);
    }
    if (seed.publishedNetspeed !== undefined
      && (!Number.isInteger(seed.publishedNetspeed) || seed.publishedNetspeed < 0 || seed.publishedNetspeed >= netspeed)) {
      throw new Error(`server seed ${index} has a publishedNetspeed that is not below its netspeed`);
    }
    if (seed.netspeedLimit && seed.publishedNetspeed === undefined) {
      throw new Error(`server seed ${index} has a netspeedLimit without a publishedNetspeed`);
    }
    return { ...seed, netspeed };
  });
}

function normalizeMonitors(seeds: MonitorSeed[]): NormalizedMonitor[] {
  if (seeds.length > 1) throw new Error("fixture allows at most 1 monitor");
  return seeds.map((seed, index) => {
    const normalized: NormalizedMonitor = {};
    for (const name of MONITOR_FAMILIES) {
      const family = seed[name];
      if (!family) continue;
      const status = family.status ?? "pending";
      if (!(MONITOR_STATUSES as readonly string[]).includes(status)) {
        throw new Error(`monitor seed ${index} ${name} has unsupported status`);
      }
      normalized[name] = status;
    }
    if (!normalized.ipv4 && !normalized.ipv6) {
      throw new Error(`monitor seed ${index} needs ipv4 and/or ipv6`);
    }
    if (seed.registration) {
      const version = seed.registration.ipVersion;
      if (version !== 4 && version !== 6) {
        throw new Error(`monitor seed ${index} registration has unsupported ipVersion`);
      }
      if (normalized[version === 4 ? "ipv4" : "ipv6"]) {
        throw new Error(`monitor seed ${index} registration is for a family the monitor already has`);
      }
      normalized.registration = version;
    }
    return normalized;
  });
}

function normalizeSubscription(seed: SubscriptionSeed | undefined): SubscriptionSeed | undefined {
  if (seed === undefined) return undefined;
  for (const [name, value] of [["maxZones", seed.maxZones], ["maxDevices", seed.maxDevices]] as const) {
    if (!Number.isInteger(value) || value < 1) {
      throw new Error(`subscription seed ${name} must be an integer of at least 1`);
    }
  }
  if ((seed.quantity === undefined) !== (seed.tiered === undefined)) {
    throw new Error("subscription seed quantity and tiered go together");
  }
  if (seed.quantity !== undefined && (!Number.isInteger(seed.quantity) || seed.quantity < 1)) {
    throw new Error("subscription seed quantity must be an integer of at least 1");
  }
  if (seed.status !== undefined && !(SUBSCRIPTION_STATUSES as readonly string[]).includes(seed.status)) {
    throw new Error("subscription seed has unsupported status");
  }
  if (seed.overdueDays !== undefined) {
    if (!Number.isInteger(seed.overdueDays) || seed.overdueDays < 0) {
      throw new Error("subscription seed overdueDays must be an integer of at least 0");
    }
    if (seed.status !== "past_due" && seed.status !== "unpaid") {
      throw new Error("subscription seed overdueDays needs a status of past_due or unpaid");
    }
  }
  const agreement = seed.agreement;
  if (agreement !== undefined) {
    if (!(AGREEMENT_TERMS as readonly string[]).includes(agreement.terms)) {
      throw new Error("subscription seed agreement has unsupported terms");
    }
    if (!(INVOICE_STATUSES as readonly string[]).includes(agreement.firstInvoiceStatus)) {
      throw new Error("subscription seed agreement has unsupported firstInvoiceStatus");
    }
  }
  const customer = seed.stripeCustomer;
  if (customer !== undefined && customer.billingEmail !== undefined && customer.billingEmail.trim() === "") {
    throw new Error("subscription seed stripeCustomer billingEmail must not be blank");
  }
  return {
    maxZones: seed.maxZones,
    maxDevices: seed.maxDevices,
    quantity: seed.quantity,
    tiered: seed.tiered,
    status: seed.status,
    overdueDays: seed.overdueDays,
    agreement,
    stripeCustomer: customer,
  };
}

function fixtureCustomerId(attemptId: string, customer: StripeCustomerSeed): string {
  return `cus_e2e_${customer.gatewayDown ? "down_" : ""}${attemptId}`;
}

// An older api-dev image omits zones, which is only acceptable when the seed
// asked for none.
function parseZones(value: unknown, label: string, want: string | undefined): string[] {
  if (value === undefined && want === undefined) return [];
  if (!Array.isArray(value)) throw new Error(`${label} zones must be an array`);
  const zones = value.map((zone, index) => stringField(zone, `${label} zones[${index}]`));
  if (want === undefined ? zones.length !== 0 : !zones.includes(want)) {
    throw new Error(`${label} zones mismatched`);
  }
  return zones;
}

function parseServer(value: unknown, index: number, want: NormalizedServer): FixtureServer {
  const label = `fixture server ${index}`;
  const item = record(value, label);
  const ipVersion = intField(item.ip_version, `${label} ip_version`);
  if (ipVersion !== want.ipVersion) throw new Error(`${label} did not preserve request order`);
  const verified = boolField(item.verified, `${label} verified`);
  if (verified !== (want.verified ?? false)) throw new Error(`${label} verified state mismatched`);
  const verificationToken = stringField(item.verification_token ?? "", `${label} verification_token`, true);
  if (Boolean(verificationToken) !== Boolean(want.pendingVerification)) {
    throw new Error(`${label} verification token state mismatched`);
  }
  const deletionOn = stringField(item.deletion_on ?? "", `${label} deletion_on`, true);
  const wantDeletionOn = want.deleted ? "2020-01-01" : want.scheduledDeletion ? "2099-01-01" : "";
  if (deletionOn !== wantDeletionOn) {
    throw new Error(`${label} deletion state mismatched`);
  }
  const netspeed = intField(item.netspeed, `${label} netspeed`);
  if (netspeed !== want.netspeed) throw new Error(`${label} netspeed mismatched`);
  return {
    serverId: idField(item.server_id, `${label} server_id`),
    ip: stringField(item.ip, `${label} ip`),
    ipVersion: ipVersion as 4 | 6,
    verificationToken,
    verified,
    deletionOn,
    netspeed,
    zones: parseZones(item.zones, label, want.zone),
  };
}

function parseMonitor(value: unknown, index: number, want: NormalizedMonitor): FixtureMonitor {
  const item = record(value, `fixture monitor ${index}`);
  const monitor: FixtureMonitor = { tlsName: stringField(item.tls_name, `fixture monitor ${index} tls_name`) };
  for (const name of MONITOR_FAMILIES) {
    const label = `fixture monitor ${index} ${name}`;
    const expected = want[name];
    if (expected === undefined) {
      if (item[name] !== undefined) throw new Error(`${label} was returned but not requested`);
      continue;
    }
    const family = record(item[name], label);
    if (family.status !== expected) throw new Error(`${label} status mismatched`);
    monitor[name] = {
      monitorId: idField(family.monitor_id, `${label} monitor_id`),
      idToken: stringField(family.id_token, `${label} id_token`),
      ip: stringField(family.ip, `${label} ip`),
      status: expected,
    };
  }
  const label = `fixture monitor ${index} registration`;
  if (want.registration === undefined) {
    if (item.registration !== undefined) throw new Error(`${label} was returned but not requested`);
  } else {
    const registration = record(item.registration, label);
    monitor.registration = {
      registrationId: idField(registration.id, `${label} id`),
      verificationToken: stringField(registration.verification_token, `${label} verification_token`),
      ip: stringField(registration.ip, `${label} ip`),
    };
  }
  return monitor;
}

function parseSubscription(value: unknown, attemptId: string, want: SubscriptionSeed | undefined): FixtureSubscription | null {
  const label = "fixture subscription";
  if (!want) {
    if (value !== undefined && value !== null) throw new Error(`${label} was returned but not requested`);
    return null;
  }
  const item = record(value, label);
  const status = want.status ?? "active";
  if (item.status !== status) throw new Error(`${label} status is not ${status}`);
  const stripeSubscriptionId = stringField(item.stripe_subscription_id, `${label} stripe_subscription_id`);
  if (stripeSubscriptionId !== `e2e_${attemptId}`) {
    throw new Error(`${label} stripe_subscription_id did not match the attempt`);
  }
  const overdueDays = item.overdue_days == null ? null : intField(item.overdue_days, `${label} overdue_days`);
  if (overdueDays !== (want.overdueDays ?? null)) {
    throw new Error(`${label} overdue_days mismatched`);
  }
  const overdueSince = item.overdue_since == null ? null : stringField(item.overdue_since, `${label} overdue_since`);
  if ((overdueSince === null) !== (overdueDays === null)) {
    throw new Error(`${label} overdue_since and overdue_days go together`);
  }
  const maxZones = intField(item.max_zones, `${label} max_zones`);
  const maxDevices = intField(item.max_devices, `${label} max_devices`);
  if (maxZones !== want.maxZones || maxDevices !== want.maxDevices) {
    throw new Error(`${label} limits mismatched`);
  }
  // An api-dev image from before the tiered seed omits both; treat that as null.
  const quantity = item.quantity == null ? null : intField(item.quantity, `${label} quantity`);
  const tiered = item.tiered == null ? null : boolField(item.tiered, `${label} tiered`);
  if (quantity !== (want.quantity ?? null) || tiered !== (want.tiered ?? null)) {
    throw new Error(`${label} quantity or tiered mismatched`);
  }
  return {
    subscriptionId: idField(item.subscription_id, `${label} subscription_id`),
    stripeSubscriptionId,
    status,
    overdueDays,
    overdueSince,
    maxZones,
    maxDevices,
    quantity,
    tiered,
    agreement: parseAgreement(item.agreement, attemptId, want.agreement),
    ...parseStripeCustomer(item, attemptId, want.stripeCustomer),
  };
}

function parseStripeCustomer(
  item: JsonRecord,
  attemptId: string,
  want: StripeCustomerSeed | undefined,
): Pick<FixtureSubscription, "stripeCustomerId" | "stripeBillingEmail"> {
  const label = "fixture subscription";
  // The API sends an empty string for what the seed left unset.
  const id = textOrEmpty(item.stripe_customer_id, `${label} stripe_customer_id`);
  const email = textOrEmpty(item.stripe_billing_email, `${label} stripe_billing_email`);
  if (!want) {
    if (id !== "" || email !== "") throw new Error(`${label} customer was returned but not requested`);
    return { stripeCustomerId: null, stripeBillingEmail: null };
  }
  if (id !== fixtureCustomerId(attemptId, want)) throw new Error(`${label} stripe_customer_id did not match the attempt`);
  if (email !== (want.billingEmail?.trim() ?? "")) throw new Error(`${label} stripe_billing_email mismatched`);
  return { stripeCustomerId: id, stripeBillingEmail: email === "" ? null : email };
}

function parseAgreement(value: unknown, attemptId: string, want: AgreementSeed | undefined): FixtureAgreement | null {
  const label = "fixture agreement";
  if (!want) {
    if (value !== undefined && value !== null) throw new Error(`${label} was returned but not requested`);
    return null;
  }
  const item = record(value, label);
  if (item.terms !== want.terms) throw new Error(`${label} terms mismatched`);
  if (item.first_invoice_status !== want.firstInvoiceStatus) {
    throw new Error(`${label} first_invoice_status mismatched`);
  }
  const firstInvoiceId = stringField(item.first_invoice_id, `${label} first_invoice_id`);
  if (firstInvoiceId !== `e2e_in_${attemptId}`) throw new Error(`${label} first_invoice_id did not match the attempt`);
  const firstInvoiceNumber = textOrEmpty(item.first_invoice_number, `${label} first_invoice_number`);
  if ((firstInvoiceNumber === "") !== (want.firstInvoiceStatus === "draft")) {
    throw new Error(`${label} first_invoice_number is set only for an invoice that is not a draft`);
  }
  return {
    agreementId: idField(item.agreement_id, `${label} agreement_id`),
    terms: want.terms,
    firstInvoiceId,
    firstInvoiceNumber,
    firstInvoiceStatus: want.firstInvoiceStatus,
  };
}

async function createFixture(attemptId: string, seed: FixtureSeed): Promise<Fixture> {
  const servers = normalizeServers(seed.servers ?? []);
  const monitors = normalizeMonitors(seed.monitors ?? []);
  const subscription = normalizeSubscription(seed.subscription);
  if (servers.length === 0 && monitors.length === 0 && !subscription) {
    throw new Error("fixture needs at least one server, monitor or subscription");
  }

  const request: Record<string, unknown> = {
    attempt_id: attemptId,
    run_id: runId(),
    // zone is sent only when seeded, for the same reason as subscription below.
    servers: servers.map((server) => ({
      ip_version: server.ipVersion,
      verified: server.verified ?? false,
      pending_verification: server.pendingVerification ?? false,
      scheduled_deletion: server.scheduledDeletion ?? false,
      deleted: server.deleted ?? false,
      netspeed: server.netspeed,
      ...(server.publishedNetspeed !== undefined ? { published_netspeed: server.publishedNetspeed } : {}),
      ...(server.netspeedLimit ? { netspeed_limit: server.netspeedLimit } : {}),
      ...(server.zone ? { zone: server.zone } : {}),
    })),
    // registration is sent only when seeded, for the same reason as zone.
    monitors: monitors.map((monitor) => ({
      ...Object.fromEntries(
        MONITOR_FAMILIES.filter((name) => monitor[name]).map((name) => [name, { status: monitor[name] }]),
      ),
      ...(monitor.registration ? { registration: { ip_version: monitor.registration } } : {}),
    })),
  };
  // Only a seed with a subscription sends the key, and only a tiered seed
  // sends quantity and tiered. The CLI rejects unknown fields, so specs
  // without them keep working against an older api-dev image.
  if (subscription) {
    const seeded: Record<string, unknown> = {
      max_zones: subscription.maxZones,
      max_devices: subscription.maxDevices,
    };
    if (subscription.quantity !== undefined) {
      seeded.quantity = subscription.quantity;
      seeded.tiered = subscription.tiered;
    }
    // Only a non-default status is sent, for the same reason.
    if (subscription.status !== undefined && subscription.status !== "active") {
      seeded.status = subscription.status;
    }
    if (subscription.overdueDays !== undefined) {
      seeded.overdue_days = subscription.overdueDays;
    }
    if (subscription.agreement) {
      seeded.agreement = {
        terms: subscription.agreement.terms,
        first_invoice_status: subscription.agreement.firstInvoiceStatus,
      };
    }
    if (subscription.stripeCustomer) {
      seeded.stripe_customer_id = fixtureCustomerId(attemptId, subscription.stripeCustomer);
      if (subscription.stripeCustomer.billingEmail !== undefined) {
        seeded.stripe_billing_email = subscription.stripeCustomer.billingEmail;
      }
    }
    request.subscription = seeded;
  }

  const raw = record(await runApiCli<unknown>(
    "e2e fixture create",
    ["e2e", "fixture", "create"],
    request,
    attemptId,
  ), "e2e fixture create response");

  if (stringField(raw.attempt_id, "fixture attempt_id") !== attemptId) {
    throw new Error("fixture response attempt_id did not match request");
  }
  if (!Array.isArray(raw.servers) || raw.servers.length !== servers.length) {
    throw new Error("fixture response servers did not preserve request count");
  }
  if (!Array.isArray(raw.monitors) || raw.monitors.length !== monitors.length) {
    throw new Error("fixture response monitors did not preserve request count");
  }
  return {
    attemptId,
    accountToken: stringField(raw.account_token, "fixture account_token"),
    accountId: idField(raw.account_id, "fixture account_id"),
    userId: idField(raw.user_id, "fixture user_id"),
    email: stringField(raw.email, "fixture email"),
    sessionToken: stringField(raw.session_token, "fixture session_token"),
    servers: raw.servers.map((value, index) => parseServer(value, index, servers[index])),
    monitors: raw.monitors.map((value, index) => parseMonitor(value, index, monitors[index])),
    subscription: parseSubscription(raw.subscription, attemptId, subscription),
  };
}

/**
 * What cleanup must report for an attempt's subscription: "none" when the seed
 * had none, "created" when create returned the row, and "unconfirmed" when one
 * was requested but create's response was lost or failed to parse.
 */
type SubscriptionCleanup = "none" | "created" | "unconfirmed";

async function cleanupFixture(attemptId: string, subscription: SubscriptionCleanup): Promise<void> {
  const raw = record(await runApiCli<unknown>(
    "e2e fixture cleanup",
    ["e2e", "fixture", "cleanup"],
    { attempt_id: attemptId },
    attemptId,
  ), "e2e fixture cleanup response");
  if (stringField(raw.attempt_id, "cleanup attempt_id") !== attemptId) {
    throw new Error("cleanup response attempt_id did not match request");
  }
  intField(raw.deleted_servers, "cleanup deleted_servers");
  intField(raw.deleted_monitors, "cleanup deleted_monitors");
  const label = "cleanup deleted_subscriptions";
  if (subscription === "none") {
    // Older api-dev images don't send deleted_subscriptions, so it may be absent.
    if (raw.deleted_subscriptions !== undefined && intField(raw.deleted_subscriptions, label) !== 0) {
      throw new Error(`${label} is not 0 for an attempt that seeded no subscription`);
    }
    return;
  }
  const deleted = intField(raw.deleted_subscriptions, label);
  if (subscription === "created" && deleted !== 1) {
    throw new Error(`${label} is ${deleted}; the subscription create returned must be deleted exactly once`);
  }
  if (subscription === "unconfirmed" && deleted !== 0 && deleted !== 1) {
    throw new Error(`${label} is ${deleted}; expected 0 or 1 for a seed whose create response was lost`);
  }
}

interface AttemptMetadata {
  attemptId: string;
  seededSubscription: boolean;
  accountId?: string;
  serverIds?: string[];
  monitorIds?: string[];
  subscriptionId?: string;
  cleanupError?: string;
}

function subscriptionCleanup(attempt: AttemptMetadata): SubscriptionCleanup {
  if (!attempt.seededSubscription) return "none";
  return attempt.subscriptionId === undefined ? "unconfirmed" : "created";
}

/**
 * The Stripe customers a real-Stripe test makes, named by the accounts they
 * bill. When the test passes, teardown deletes each account's customer
 * (deleteStackCustomer checks its e2e_stack metadata first). A test that
 * fails, times out or skips partway keeps them for the Dashboard, and the
 * test's annotations name them.
 */
export interface StripeCustomers {
  /**
   * The account whose Stripe customer this test creates. Call it once the
   * account exists; teardown reads the customer from the API.
   */
  add(sessionToken: string, accountToken: string): void;
}

interface BilledAccount {
  sessionToken: string;
  accountToken: string;
}

export const test = base.extend<{ fixtures: Fixtures; stripeCustomers: StripeCustomers }>({
  // Teardown runs after the test body, so after its assertions and its
  // subscription cancels. Deleting a customer sends customer.deleted, which
  // clears the billing email of the account that owns it; each test bills an
  // account of its own, so no other test reads that.
  stripeCustomers: [async ({}, use, testInfo) => {
    const accounts: BilledAccount[] = [];
    await use({
      add(sessionToken, accountToken) {
        if (!accounts.some((a) => a.accountToken === accountToken)) accounts.push({ sessionToken, accountToken });
      },
    });

    // A test.skip() in the body sets both statuses to "skipped".
    const passed = testInfo.status === testInfo.expectedStatus && testInfo.status !== "skipped";
    // Every account and customer is tried before anything throws, so one
    // failure neither strands the rest nor drops the annotations that say
    // which customers are still in the sandbox.
    const errors: string[] = [];
    const customers: string[] = [];
    for (const { sessionToken, accountToken } of accounts) {
      try {
        const id = await getAccountStripeCustomerId(sessionToken, accountToken);
        if (id) {
          customers.push(id);
        } else if (passed) {
          errors.push(`account ${accountToken} has no Stripe customer, but the test passed and registered it`);
        }
      } catch (error) {
        errors.push(`account ${accountToken}: ${error instanceof Error ? error.message : String(error)}`);
      }
    }

    const deleted: string[] = [];
    const kept: string[] = [];
    for (const id of customers) {
      if (!passed) {
        kept.push(id);
        continue;
      }
      try {
        await deleteStackCustomer(id);
        deleted.push(id);
      } catch (error) {
        kept.push(id);
        errors.push(error instanceof Error ? error.message : String(error));
      }
    }
    if (deleted.length) {
      testInfo.annotations.push({ type: "stripe customers deleted", description: deleted.join(", ") });
    }
    if (kept.length) {
      testInfo.annotations.push({ type: "stripe customers kept", description: kept.join(", ") });
    }
    if (errors.length) {
      throw new Error(`Stripe customer teardown failed:\n${errors.join("\n")}`);
    }
  }, { timeout: 60_000 }],


  fixtures: [async ({}, use, testInfo) => {
    const attempts: AttemptMetadata[] = [];
    const fixtures: Fixtures = {
      async create(seed) {
        const attemptId = randomUUID();
        const metadata: AttemptMetadata = { attemptId, seededSubscription: seed.subscription !== undefined };
        attempts.push(metadata);
        const fixture = await createFixture(attemptId, seed);
        metadata.accountId = fixture.accountId;
        metadata.serverIds = fixture.servers.map((server) => server.serverId);
        metadata.monitorIds = fixture.monitors.flatMap((monitor) =>
          MONITOR_FAMILIES.flatMap((name) => {
            const family = monitor[name];
            return family ? [family.monitorId] : [];
          }));
        metadata.subscriptionId = fixture.subscription?.subscriptionId;
        return fixture;
      },
    };

    await use(fixtures);

    const failures: AttemptMetadata[] = [];
    const results = [];
    for (const attempt of [...attempts].reverse()) {
      let cleanupStatus = "succeeded";
      try {
        await cleanupFixture(attempt.attemptId, subscriptionCleanup(attempt));
      } catch (err) {
        cleanupStatus = "failed";
        attempt.cleanupError = err instanceof Error ? err.message : String(err);
        failures.push(attempt);
      }
      results.push({
        attemptId: attempt.attemptId,
        accountId: attempt.accountId ?? null,
        serverIds: attempt.serverIds ?? null,
        monitorIds: attempt.monitorIds ?? null,
        subscriptionId: attempt.subscriptionId ?? null,
        cleanupStatus,
        cleanupError: attempt.cleanupError ?? null,
      });
    }
    if (results.length) {
      await testInfo.attach("fixture-cleanup-results", {
        body: Buffer.from(JSON.stringify(results)),
        contentType: "application/json",
      });
    }
    if (failures.length) {
      const diagnostics = failures.map((failure) =>
        `attempt=${failure.attemptId} account=${failure.accountId ?? "unknown"} servers=${failure.serverIds?.join(",") ?? "unknown"} monitors=${failure.monitorIds?.join(",") ?? "unknown"} subscription=${failure.seededSubscription ? failure.subscriptionId ?? "unknown" : "none"} error=${failure.cleanupError ?? "unknown"}`,
      ).join("\n");
      await testInfo.attach("fixture-cleanup-failures", {
        body: Buffer.from(diagnostics),
        contentType: "text/plain",
      });
      if (testInfo.status === testInfo.expectedStatus) {
        throw new Error(`Fixture cleanup failed: ${diagnostics}`);
      }
    }
  }, { timeout: 60_000 }],
});
