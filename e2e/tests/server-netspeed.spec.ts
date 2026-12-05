import type { BrowserContext, Page } from "@playwright/test";
import { installSession, loginAs, uniqueTestEmail } from "../lib/auth";
import { bust } from "../lib/helpers";
import { expect, test, type Fixture } from "../lib/fixtures";
import { NETSPEED_UPDATE_PATH, getServer, humanDate, serverListUrl, swapNetspeed } from "../lib/servers";

async function openServer(page: Page, fixture: Fixture) {
  await page.goto(bust(serverListUrl(fixture.accountToken)));
  return page.locator(`#server_${fixture.servers[0].serverId}`);
}

async function currentSpeed(fixture: Fixture): Promise<number> {
  return (await getServer(fixture.sessionToken, fixture.accountToken, fixture.servers[0].ip)).netspeed;
}

test("verified netspeed updates replace the HTMX fragment without navigation", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ servers: [{ ipVersion: 4, verified: true }] });
  await installSession(context, fixture.sessionToken);
  const fragment = await openServer(page, fixture);
  const oldElement = await fragment.elementHandle();
  let navigations = 0;
  page.on("framenavigated", (frame) => { if (frame === page.mainFrame()) navigations += 1; });
  const responsePromise = page.waitForResponse((response) => new URL(response.url()).pathname === NETSPEED_UPDATE_PATH && response.request().method() === "POST");
  await fragment.locator('select[name="netspeed"]').selectOption("1500");
  const response = await responsePromise;
  expect(response.request().headers()["hx-request"]).toBe("true");
  expect(response.status()).toBe(200);
  expect(oldElement).not.toBeNull();
  await expect.poll(() => oldElement!.evaluate((node) => node.isConnected)).toBe(false);
  await expect(page.locator(`#netspeed_${fixture.servers[0].serverId}`)).toHaveText("1.5 Mbit");
  expect(navigations).toBe(0);
  const swapped = page.locator(`#server_${fixture.servers[0].serverId} select[name="netspeed"]`);
  await expect(swapped.locator("option", { hasText: /^1\.5 Gbit$/ })).toBeEnabled();
  expect(await currentSpeed(fixture)).toBe(1500);
  await openServer(page, fixture);
  await expect(page.locator(`#netspeed_${fixture.servers[0].serverId}`)).toHaveText("1.5 Mbit");
});

test("unverified server lists what it can set and locks the rest", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ servers: [{ ipVersion: 4 }] });
  await installSession(context, fixture.sessionToken);
  const fragment = await openServer(page, fixture);
  const select = fragment.locator('select[name="netspeed"]');
  await expect(select.locator("option:not([disabled])")).toHaveText(["disabled, monitoring only", "512 Kbit"]);
  const locked = select.locator("option", { hasText: "1.5 Gbit (verify required)" });
  await expect(locked).toBeDisabled();
});

test("verified server offers every netspeed", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ servers: [{ ipVersion: 4, verified: true }] });
  await installSession(context, fixture.sessionToken);
  const fragment = await openServer(page, fixture);
  const select = fragment.locator('select[name="netspeed"]');
  await expect(select.locator("option", { hasText: /^1\.5 Mbit$/ })).toBeEnabled();
  await expect(select.locator("option", { hasText: /^1\.5 Gbit$/ })).toBeEnabled();
  await expect(select.locator("option[disabled]")).toHaveCount(1);
});

test("netspeed placeholder is disabled and cannot post an empty speed", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ servers: [{ ipVersion: 4, verified: true }] });
  await installSession(context, fixture.sessionToken);
  const fragment = await openServer(page, fixture);
  const select = fragment.locator('select[name="netspeed"]');
  const placeholder = select.locator("option").first();
  await expect(placeholder).toHaveText("Set connection speed");
  await expect(placeholder).toHaveAttribute("value", "");
  await expect(placeholder).toBeDisabled();
  await expect(placeholder).toHaveJSProperty("selected", true);
  const posted: string[] = [];
  page.on("request", (request) => {
    if (new URL(request.url()).pathname === NETSPEED_UPDATE_PATH && request.method() === "POST") posted.push(request.postData() ?? "");
  });
  // Playwright 1.60 doesn't throw on a disabled option: it logs "option being
  // selected is not enabled" and retries until the action timeout, never
  // selecting it or firing change. The short timeout only bounds that retry.
  await expect(select.selectOption("", { timeout: 1_000 })).rejects.toThrow(/option being selected is not enabled/);
  await expect(placeholder).toHaveJSProperty("selected", true);
  expect(await currentSpeed(fixture)).toBe(512);
  // A real pick replaces a sleep for the "no POST" check: a POST from the
  // rejected attempt would have gone out before this one.
  const responsePromise = page.waitForResponse((response) => new URL(response.url()).pathname === NETSPEED_UPDATE_PATH && response.request().method() === "POST");
  await select.selectOption("1500");
  expect((await responsePromise).status()).toBe(200);
  expect(posted).toEqual([expect.stringMatching(/(?:^|&)netspeed=1500(?:&|$)/)]);
});

test("unverified netspeed increase shows the verification error and preserves speed", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ servers: [{ ipVersion: 4 }] });
  await installSession(context, fixture.sessionToken);
  const fragment = await openServer(page, fixture);
  const csrf = await fragment.locator('input[name="auth_token"]').inputValue();
  const response = await page.request.post(NETSPEED_UPDATE_PATH, {
    form: { auth_token: csrf, server: fixture.servers[0].serverId, a: fixture.accountToken, netspeed: "1500" },
    headers: { "HX-Request": "true" }, maxRedirects: 0,
  });
  expect(response.status()).toBe(200);
  const body = await response.text();
  const disposable = await context.newPage();
  try {
    await disposable.setContent(body);
    const responseFragment = disposable.locator(
      `#server_${fixture.servers[0].serverId}`,
    );
    await expect(responseFragment.locator(`#netspeed_${fixture.servers[0].serverId}`)).toHaveText("512 Kbit");
    const alert = responseFragment.locator('.alert.alert-danger[role="alert"]');
    await expect(alert).toContainText(/please verify your server before increasing the netspeed/i);
    await expect(alert).toContainText(/Trace ID: [0-9a-f]{32}/i);
  } finally {
    await disposable.close();
  }
  expect(await currentSpeed(fixture)).toBe(512);
});

test("nonnumeric netspeed is rejected without mutation", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ servers: [{ ipVersion: 4, verified: true }] });
  await installSession(context, fixture.sessionToken);
  const fragment = await openServer(page, fixture);
  const csrf = await fragment.locator('input[name="auth_token"]').inputValue();
  const response = await page.request.post(NETSPEED_UPDATE_PATH, {
    form: { auth_token: csrf, server: fixture.servers[0].serverId, a: fixture.accountToken, netspeed: "fast" },
    headers: { "HX-Request": "true" }, maxRedirects: 0,
  });
  expect(response.status()).toBe(400);
  expect(await currentSpeed(fixture)).toBe(512);
});

test("netspeed without CSRF is rejected without mutation", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ servers: [{ ipVersion: 4, verified: true }] });
  await installSession(context, fixture.sessionToken);
  await openServer(page, fixture);
  const response = await page.request.post(NETSPEED_UPDATE_PATH, {
    form: { server: fixture.servers[0].serverId, a: fixture.accountToken, netspeed: "1500" },
    headers: { "HX-Request": "true" }, maxRedirects: 0,
  });
  expect(response.status()).toBe(403);
  expect(await currentSpeed(fixture)).toBe(512);
});

test("non-HTMX netspeed update redirects and persists", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ servers: [{ ipVersion: 4, verified: true }] });
  await installSession(context, fixture.sessionToken);
  const fragment = await openServer(page, fixture);
  const csrf = await fragment.locator('input[name="auth_token"]').inputValue();
  const response = await page.request.post(NETSPEED_UPDATE_PATH, {
    form: { auth_token: csrf, server: fixture.servers[0].serverId, a: fixture.accountToken, netspeed: "1500" }, maxRedirects: 0,
  });
  expect(response.status()).toBe(302);
  expect(new URL(response.headers()["location"], response.url()).pathname).toBe("/manage/servers");
  expect(await currentSpeed(fixture)).toBe(1500);
  await openServer(page, fixture);
  await expect(page.locator(`#netspeed_${fixture.servers[0].serverId}`)).toHaveText("1.5 Mbit");
});

function longDeletion(fixture: Fixture): string {
  return `scheduled for deletion on ${humanDate(fixture.servers[0].deletionOn)}.`;
}

test("scheduled deletion date reads as a long date on the server list", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ servers: [{ ipVersion: 4, verified: true, scheduledDeletion: true }] });
  await installSession(context, fixture.sessionToken);
  const fragment = await openServer(page, fixture);
  await expect(fragment).toContainText(longDeletion(fixture));
  await expect(fragment).not.toContainText("T00");
});

test("scheduled deletion date stays a long date after an HTMX netspeed swap", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ servers: [{ ipVersion: 4, verified: true, scheduledDeletion: true }] });
  await installSession(context, fixture.sessionToken);
  await openServer(page, fixture);
  const fragment = await swapNetspeed(page, fixture.servers[0], "1500");
  await expect(fragment).toContainText(longDeletion(fixture));
  await expect(fragment).not.toContainText("T00");
});

// A server whose owner set 3 Gbit and which the netspeed controller holds at
// 1.2 Gbit because of the prefix budget.
const HELD = {
  ipVersion: 4,
  verified: true,
  netspeed: 3_000_000,
  publishedNetspeed: 1_200_000,
  netspeedLimit: "prefix",
} as const;

// The netspeed line of the HTMX fragment the netspeed route returns for the
// server, the response a swap would insert. Without a netspeed parameter the
// route re-renders the server block from a fresh read.
async function rerenderedNetspeed(page: Page, context: BrowserContext, fixture: Fixture): Promise<string> {
  const server = fixture.servers[0];
  const csrf = await page.locator(`#server_${server.serverId} input[name="auth_token"]`).inputValue();
  const response = await page.request.post(NETSPEED_UPDATE_PATH, {
    form: { auth_token: csrf, server: server.serverId, a: fixture.accountToken },
    headers: { "HX-Request": "true" }, maxRedirects: 0,
  });
  expect(response.status()).toBe(200);
  const body = await response.text();
  const disposable = await context.newPage();
  try {
    await disposable.setContent(body);
    return (await disposable.locator(`#netspeed_${server.serverId}`).innerText()).replace(/\s+/g, " ").trim();
  } finally {
    await disposable.close();
  }
}

test("support staff see the published weight, the target and the limit", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ servers: [HELD] });
  const staff = await loginAs(context, uniqueTestEmail("netspeed-staff"), { grantStaff: true });
  await openServer(page, fixture);
  const line = page.locator(`#netspeed_${fixture.servers[0].serverId}`);
  await expect(line).toHaveText("1.2 Gbit (target 3 Gbit, limited by prefix budget)");

  expect(await rerenderedNetspeed(page, context, fixture)).toBe("1.2 Gbit (target 3 Gbit, limited by prefix budget)");

  const read = await getServer(staff.sessionToken, fixture.accountToken, fixture.servers[0].ip);
  expect(read.netspeed).toBe(1_200_000);
  expect(read.netspeedTarget).toBe(3_000_000);
  expect(read.netspeedLimit).toBe("NETSPEED_LIMIT_PREFIX_BUDGET");
});

test("a member sees the target and no limit", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ servers: [HELD] });
  await installSession(context, fixture.sessionToken);
  await openServer(page, fixture);
  const line = page.locator(`#netspeed_${fixture.servers[0].serverId}`);
  await expect(line).toHaveText("3 Gbit");
  await expect(line).not.toContainText("target");
  await expect(line).not.toContainText("limited");

  expect(await rerenderedNetspeed(page, context, fixture)).toBe("3 Gbit");

  const read = await getServer(fixture.sessionToken, fixture.accountToken, fixture.servers[0].ip);
  expect(read.netspeed).toBe(3_000_000);
  expect(read.netspeedTarget).toBeUndefined();
  expect(read.netspeedLimit).toBeUndefined();
});
