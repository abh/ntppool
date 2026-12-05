import { expect, type Locator, type Page, type Response } from "@playwright/test";
import { connectRpc } from "./auth";
import type { Fixture, FixtureServer } from "./fixtures";
import { swapFragment } from "./helpers";
import { boolField, idField, intField, record, stringField } from "./json";

export interface ServerRead {
  id: string;
  ip: string;
  hostname: string;
  netspeed: number;
  /** Set only for support_staff callers, with netspeedLimit. */
  netspeedTarget?: number;
  /** The NetspeedLimit enum name, for support_staff callers. */
  netspeedLimit?: string;
  deletionOn: string;
  verification: { verified: boolean };
  /** Zone names, excluding the root '.' zone. */
  zones: string[];
  account?: {
    idToken: string;
    displayName: string;
    publicUrl: string;
    publicProfile: boolean;
  };
}

export interface AuditLog {
  type: string;
  message: string;
  user?: { userId: string; email: string };
  server?: { serverId: string; ip: string };
  account?: { accountToken: string };
}

export function serverDeleteUrl(server: FixtureServer, accountToken: string): string {
  return `/manage/server/delete?server=${encodeURIComponent(server.ip)}&a=${encodeURIComponent(accountToken)}`;
}

export function serverListUrl(accountToken: string): string {
  return `/manage/servers?a=${encodeURIComponent(accountToken)}`;
}

/** A deletion date as the manage templates show it, e.g. "January 01, 2099". */
export function humanDate(isoDate: string): string {
  return new Intl.DateTimeFormat("en-US", { month: "long", day: "2-digit", year: "numeric", timeZone: "UTC" })
    .format(new Date(`${isoDate}T00:00:00Z`));
}

export const NETSPEED_UPDATE_PATH = "/manage/server/update/netspeed";

// Picks a netspeed in the server block's select and waits until HTMX has
// replaced the block. Returns a locator for the new block.
export async function swapNetspeed(page: Page, server: FixtureServer, netspeed: string): Promise<Locator> {
  const selector = `#server_${server.serverId}`;
  return swapFragment(page, selector, NETSPEED_UPDATE_PATH, "POST", async () => {
    await page.locator(`${selector} select[name="netspeed"]`).selectOption(netspeed);
  });
}

export async function getServer(
  sessionToken: string | undefined,
  accountToken: string | undefined,
  ip: string,
  requireEditPermission = false,
): Promise<ServerRead> {
  const headers: Record<string, string> = {};
  if (sessionToken) headers.Authorization = `Bearer ${sessionToken}`;
  if (accountToken) headers["X-Account"] = accountToken;
  const raw = record(await connectRpc<unknown>(
    "GetServer",
    "ntppool.server.v1.ServerService/GetServer",
    headers,
    { ip, ...(requireEditPermission ? { require_edit_permission: true } : {}) },
    ip,
  ), "GetServer response");
  const server = record(raw.server, "GetServer server");
  const verification = record(server.verification ?? {}, "GetServer verification");
  const zones = server.zones ?? [];
  if (!Array.isArray(zones)) throw new Error("GetServer server.zones is malformed");
  const result: ServerRead = {
    id: idField(server.id, "GetServer server.id"),
    ip: stringField(server.ip, "GetServer server.ip"),
    hostname: stringField(server.hostname ?? "", "GetServer server.hostname", true),
    netspeed: intField(server.netspeed, "GetServer server.netspeed"),
    deletionOn: stringField(server.deletion_on ?? "", "GetServer server.deletion_on", true),
    verification: { verified: boolField(verification.verified, "GetServer verification.verified") },
    zones: zones.map((zone, index) => stringField(record(zone, `GetServer zone ${index}`).name, `GetServer zone ${index} name`)),
  };
  if (server.netspeed_target !== undefined) {
    result.netspeedTarget = intField(server.netspeed_target, "GetServer server.netspeed_target");
  }
  if (server.netspeed_limit !== undefined) {
    result.netspeedLimit = stringField(server.netspeed_limit, "GetServer server.netspeed_limit");
  }
  if (server.account !== undefined) {
    const account = record(server.account, "GetServer account");
    result.account = {
      idToken: stringField(account.id_token, "GetServer account.id_token"),
      displayName: stringField(account.display_name, "GetServer account.display_name"),
      publicUrl: stringField(account.public_url ?? "", "GetServer account.public_url", true),
      publicProfile: boolField(account.public_profile, "GetServer account.public_profile"),
    };
  }
  return result;
}

export async function getAccountAuditLogs(staffSession: string, accountToken: string): Promise<AuditLog[]> {
  const raw = record(await connectRpc<unknown>(
    "GetAccountAuditLogs",
    "ntppool.audit.v1.AuditService/GetAccountAuditLogs",
    { Authorization: `Bearer ${staffSession}`, "X-Account": accountToken },
    { limit: 200, sort_by: "created_on", sort_order: "desc" },
    accountToken,
  ), "GetAccountAuditLogs response");
  if (!Array.isArray(raw.logs)) throw new Error("GetAccountAuditLogs logs is missing or malformed");
  return raw.logs.map((value, index) => {
    const log = record(value, `audit log ${index}`);
    const mapped: AuditLog = {
      type: stringField(log.type, `audit log ${index} type`),
      message: stringField(log.message, `audit log ${index} message`, true),
    };
    if (log.user !== undefined) {
      const user = record(log.user, `audit log ${index} user`);
      mapped.user = { userId: idField(user.user_id, `audit log ${index} user_id`), email: stringField(user.email, `audit log ${index} email`) };
    }
    if (log.server !== undefined) {
      const server = record(log.server, `audit log ${index} server`);
      mapped.server = { serverId: idField(server.server_id, `audit log ${index} server_id`), ip: stringField(server.ip, `audit log ${index} ip`) };
    }
    if (log.account !== undefined) {
      const account = record(log.account, `audit log ${index} account`);
      mapped.account = { accountToken: stringField(account.account_token, `audit log ${index} account_token`) };
    }
    return mapped;
  });
}

/**
 * The validation server URL the verify instructions page shows for one
 * address family, from the API's `validation` system setting.
 */
export async function getValidationServer(ipVersion: 4 | 6): Promise<string> {
  const raw = record(await connectRpc<unknown>(
    "GetSettings",
    "ntppool.system.v1.SystemService/GetSettings",
    {},
    {},
  ), "GetSettings response");
  if (!Array.isArray(raw.settings)) throw new Error("GetSettings settings is missing or malformed");
  const setting = raw.settings
    .map((value, index) => record(value, `GetSettings setting ${index}`))
    .find((setting) => setting.key === "validation");
  if (!setting) throw new Error("GetSettings is missing the validation setting");
  const validation = record(
    JSON.parse(stringField(setting.value, "GetSettings validation value")),
    "validation setting",
  );
  return stringField(validation[`server_v${ipVersion}`], `validation setting server_v${ipVersion}`);
}

export const ADD_FORM = 'form[action="/manage/server/add#add"]';

// The precheck answers without querying NTP for a server that is already
// registered and, on devel, for a fixture IP of the same run, so this works
// with fixture IPs that never answer.
export async function submitAdd(page: Page, ip: string): Promise<void> {
  const form = page.locator(ADD_FORM);
  await form.locator('input[name="host"]').fill(ip);
  await Promise.all([
    page.waitForURL((url) => url.pathname === "/manage/server/add"),
    form.locator('[type="submit"]').click(),
  ]);
}

/**
 * Picks the country for ip on the confirm page, optionally adds a comment and
 * submits. Returns the response to the POST to /manage/server/add, whatever
 * the outcome, so callers assert the redirect or the error page themselves.
 */
export async function confirmAdd(page: Page, ip: string, zone: string, comment?: string): Promise<Response> {
  await page.locator(`select[name="explicit_zone_${ip}"]`).selectOption(zone);
  if (comment !== undefined) {
    // The comment field is collapsed until its summary is clicked.
    await page.locator("details", { has: page.locator('textarea[name="comment"]') }).locator("summary").click();
    await page.locator('textarea[name="comment"]').fill(comment);
  }
  const [response] = await Promise.all([
    page.waitForResponse((response) => new URL(response.url()).pathname === "/manage/server/add" && response.request().method() === "POST"),
    page.locator('input[name="yes"]').click(),
  ]);
  return response;
}

export async function assertDeletionOn(fixture: Fixture, index: number, value: string): Promise<void> {
  const server = fixture.servers[index];
  const deletionOn = (await getServer(fixture.sessionToken, fixture.accountToken, server.ip)).deletionOn;
  expect(deletionOn).toBe(value);
}
