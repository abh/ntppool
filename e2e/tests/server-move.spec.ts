import type { Locator, Page } from "@playwright/test";
import { renameAccount, uniqueAccountName } from "../lib/accounts";
import { installSession, mintSession, uniqueTestEmail } from "../lib/auth";
import { bust, expectNoErrorBleed } from "../lib/helpers";
import { expect, test, type Fixture } from "../lib/fixtures";
import { getServer, serverListUrl, swapNetspeed } from "../lib/servers";

// Moving servers to another account.
//
// Route: lib/NTPPool/Control/Manage/Server.pm handle_move
// (/manage/servers/move), tpl/manage/move.html and move_done.html.
//
// The list of target accounts comes from GetRelatedAccounts. A fixture user
// has only the fixture account, so the list is empty for them, and for staff
// on a fixture account (no other account shares its user). Staff can still
// type an account ID. Fixture cleanup accepts a server that ended up in
// another fixture account of the same run, so the staff tests only move
// servers between fixture accounts.

const MOVE_FORM = 'form[action="/manage/servers/move"]';
const MOVE_LINK = 'a[href*="/manage/servers/move"]';
const ADD_FORM = 'form[action="/manage/server/add#add"]';
const VERIFY_MESSAGE = "Please verify your servers before adding more.";

function movePath(accountToken: string): string {
  return `/manage/servers/move?a=${encodeURIComponent(accountToken)}`;
}

async function openMoveAsStaff(page: Page, accountToken: string): Promise<Locator> {
  const response = await page.goto(bust(movePath(accountToken)));
  expect(response?.status()).toBe(200);
  await expectNoErrorBleed(page);
  const form = page.locator(MOVE_FORM);
  await expect(form).toBeVisible();
  return form;
}

async function submitMove(page: Page, form: Locator): Promise<void> {
  await Promise.all([
    page.waitForNavigation({ waitUntil: "load" }),
    form.getByRole("button", { name: "Move servers" }).click(),
  ]);
  await expectNoErrorBleed(page);
}

async function serverAccountToken(staffSession: string, fixture: Fixture, ip: string): Promise<string | undefined> {
  return (await getServer(staffSession, fixture.accountToken, ip)).account?.idToken;
}

test("a user with no other accounts sees a message instead of the move form", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ servers: [{ ipVersion: 4, verified: true }] });
  await installSession(context, fixture.sessionToken);

  const response = await page.goto(bust(movePath(fixture.accountToken)));
  expect(response?.status()).toBe(200);
  await expectNoErrorBleed(page);

  await expect(page.locator("#move-no-accounts")).toBeVisible();
  await expect(page.locator(MOVE_FORM)).toHaveCount(0);
  await expect(page.locator('select[name="new_account"]')).toHaveCount(0);
});

test("staff move a server to an account typed in by ID", async ({ page, context, fixtures }) => {
  const source = await fixtures.create({ servers: [{ ipVersion: 4, verified: true }] });
  const target = await fixtures.create({ servers: [{ ipVersion: 4, verified: true }] });
  const server = source.servers[0];

  // A known name, so the done page can be checked for the target's label.
  const targetName = uniqueAccountName("e2e-move-target");
  await installSession(context, target.sessionToken);
  await renameAccount(page, target.accountToken, targetName);

  const staffSession = await mintSession(uniqueTestEmail("server-move"), { grantStaff: true });
  await installSession(context, staffSession);

  const form = await openMoveAsStaff(page, source.accountToken);
  await expect(form.locator('select[name="new_account"]')).toHaveCount(0);
  const checkbox = form.locator(`#selected_server_${server.serverId}`);

  // Without a target account, the form shows the error and nothing moves.
  await checkbox.check();
  await submitMove(page, form);
  await expect(page.locator("#move-account-error")).toBeVisible();
  expect(await serverAccountToken(staffSession, source, server.ip)).toBe(source.accountToken);

  await form.locator('input[name="new_account_id"]').fill(target.accountToken);
  await expect(checkbox).toBeChecked();
  await submitMove(page, form);

  await expect(page.getByRole("heading", { name: "Server move completed" })).toBeVisible();
  await expect(page.locator("#move-failures")).toHaveCount(0);
  await expect(page.locator("#move-target-account")).toHaveText(targetName);
  await expect(page.locator("#move-target-account")).toHaveAttribute("href", new RegExp(`a=${target.accountToken}`));
  await expect(page.locator("#moved-servers li")).toHaveText([server.ip]);

  expect(await serverAccountToken(staffSession, target, server.ip)).toBe(target.accountToken);
});

test("staff typing an unknown account ID stay on the form", async ({ page, context, fixtures }) => {
  const source = await fixtures.create({ servers: [{ ipVersion: 4, verified: true }] });
  const server = source.servers[0];
  const staffSession = await mintSession(uniqueTestEmail("server-move-unknown"), { grantStaff: true });
  await installSession(context, staffSession);

  const form = await openMoveAsStaff(page, source.accountToken);
  const unknownToken = `nonexistent-${Date.now()}`;
  await form.locator(`#selected_server_${server.serverId}`).check();
  await form.locator('input[name="new_account_id"]').fill(unknownToken);
  await submitMove(page, form);

  await expect(page.locator("#move-account-error")).toContainText("not found");
  await expect(form.locator('input[name="new_account_id"]')).toHaveValue(unknownToken);
  await expect(form.locator(`#selected_server_${server.serverId}`)).toBeChecked();
  expect(await serverAccountToken(staffSession, source, server.ip)).toBe(source.accountToken);
});

test("staff typing the source account ID move nothing", async ({ page, context, fixtures }) => {
  const source = await fixtures.create({ servers: [{ ipVersion: 4, verified: true }] });
  const server = source.servers[0];
  const staffSession = await mintSession(uniqueTestEmail("server-move-same"), { grantStaff: true });
  await installSession(context, staffSession);

  const form = await openMoveAsStaff(page, source.accountToken);
  await form.locator(`#selected_server_${server.serverId}`).check();
  await form.locator('input[name="new_account_id"]').fill(source.accountToken);
  await submitMove(page, form);

  // MoveServer refuses the whole move (failed_precondition), so the form
  // shows it at the account field and keeps the input.
  await expect(page.locator("#move-account-error")).toContainText("the servers are already in this account");
  await expect(form.locator('input[name="new_account_id"]')).toHaveValue(source.accountToken);
  await expect(form.locator(`#selected_server_${server.serverId}`)).toBeChecked();
  expect(await serverAccountToken(staffSession, source, server.ip)).toBe(source.accountToken);
});

test("a selected server that isn't in the account stops the move", async ({ page, context, fixtures }) => {
  const source = await fixtures.create({ servers: [{ ipVersion: 4, verified: true }, { ipVersion: 4, verified: true }] });
  const target = await fixtures.create({ servers: [{ ipVersion: 4, verified: true }] });
  const [kept, stale] = source.servers;
  const staffSession = await mintSession(uniqueTestEmail("server-move-stale"), { grantStaff: true });
  await installSession(context, staffSession);

  const form = await openMoveAsStaff(page, source.accountToken);
  await form.locator(`#selected_server_${kept.serverId}`).check();
  // Stands in for a server that left the account after the form was shown.
  const staleBox = form.locator(`#selected_server_${stale.serverId}`);
  await staleBox.check();
  await staleBox.evaluate((box) => { (box as HTMLInputElement).value = "999999999"; });
  // A real target, so a move that got through would show in the
  // ownership check below. Both are fixture accounts of this run, which
  // cleanup accepts if it did.
  await form.locator('input[name="new_account_id"]').fill(target.accountToken);
  await submitMove(page, form);

  await expect(page.locator("#move-servers-error")).toContainText("no longer in this account");
  await expect(form.locator(`#selected_server_${kept.serverId}`)).toBeChecked();
  await expect(form.locator(`#selected_server_${stale.serverId}`)).not.toBeChecked();
  expect(await serverAccountToken(staffSession, source, kept.ip)).toBe(source.accountToken);
});

test("staff roles that can't change an account's servers don't get the move page", async ({ page, context, fixtures }) => {
  const source = await fixtures.create({ servers: [{ ipVersion: 4, verified: true }] });
  const vendorSession = await mintSession(uniqueTestEmail("server-move-vendor"), { grantVendorAdmin: true });
  await installSession(context, vendorSession);

  // The account and its server list are open to this session, so the 403
  // below comes from the move page's own check.
  const list = await page.goto(bust(serverListUrl(source.accountToken)));
  expect(list?.status()).toBe(200);
  await expectNoErrorBleed(page);
  await expect(page.getByText(source.servers[0].ip).first()).toBeVisible();

  // GetAccountServers' can_edit is false for this session, so the list has
  // none of the controls for changing the account's servers.
  await expect(page.locator(MOVE_LINK)).toHaveCount(0);
  await expect(page.locator(ADD_FORM)).toHaveCount(0);
  await expect(page.getByText(VERIFY_MESSAGE)).toHaveCount(0);
  const server = page.locator(`#server_${source.servers[0].serverId}`);
  await expect(server).toBeVisible();
  await expect(server.locator('select[name="netspeed"]')).toHaveCount(0);
  await expect(server.locator('input[name="Delete"]')).toHaveCount(0);

  const response = await page.goto(bust(movePath(source.accountToken)));
  expect(response?.status()).toBe(403);
  await expect(page.locator(MOVE_FORM)).toHaveCount(0);
});

test("an owner gets the move link, the add form and the server controls", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ servers: [{ ipVersion: 4, verified: true }] });
  await installSession(context, fixture.sessionToken);

  const list = await page.goto(bust(serverListUrl(fixture.accountToken)));
  expect(list?.status()).toBe(200);
  await expectNoErrorBleed(page);
  await expect(page.locator(MOVE_LINK)).toBeVisible();
  await expect(page.locator(ADD_FORM)).toBeVisible();
  await expect(page.getByText(VERIFY_MESSAGE)).toHaveCount(0);

  // The HTMX netspeed update renders the server fragment on its own
  // (handle_update_netspeed); it keeps the controls.
  const server = await swapNetspeed(page, fixture.servers[0], "1500");
  await expect(server.locator('select[name="netspeed"]')).toBeVisible();
  await expect(server.locator('input[name="Delete"]')).toBeAttached();
  await expect(server.locator('form[action="/manage/server/update/server"]')).toBeAttached();
});
