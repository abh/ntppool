import { installSession, mintSession, uniqueTestEmail } from "../lib/auth";
import { bust, expectNoErrorBleed } from "../lib/helpers";
import { expect, test } from "../lib/fixtures";
import { getServer } from "../lib/servers";

// Moving servers to another account.
//
// Route: lib/NTPPool/Control/Manage/Server.pm handle_move
// (/manage/servers/move), tpl/manage/move.html and move_done.html.
//
// The list of target accounts comes from GetRelatedAccounts. A fixture user
// has only the fixture account, so the list is empty for them, and for staff
// on a fixture account (no other account shares its user). Staff can still
// type an account ID. Fixture cleanup accepts a server that ended up in
// another fixture account of the same run, so the staff test moves a server
// between two fixture accounts.

function movePath(accountToken: string): string {
  return `/manage/servers/move?a=${encodeURIComponent(accountToken)}`;
}

test("a user with no other accounts sees a message instead of the move form", async ({ page, context, fixtures }) => {
  const fixture = await fixtures.create({ servers: [{ ipVersion: 4, verified: true }] });
  await installSession(context, fixture.sessionToken);

  const response = await page.goto(bust(movePath(fixture.accountToken)));
  expect(response?.status()).toBe(200);
  await expectNoErrorBleed(page);

  await expect(page.locator("#move-no-accounts")).toBeVisible();
  await expect(page.locator('form[action="/manage/servers/move"]')).toHaveCount(0);
  await expect(page.locator('select[name="new_account"]')).toHaveCount(0);
});

test("staff move a server to an account typed in by ID", async ({ page, context, fixtures }) => {
  const source = await fixtures.create({ servers: [{ ipVersion: 4, verified: true }] });
  const target = await fixtures.create({ servers: [{ ipVersion: 4, verified: true }] });
  const server = source.servers[0];

  const staffSession = await mintSession(uniqueTestEmail("server-move"), { grantStaff: true });
  await installSession(context, staffSession);

  const response = await page.goto(bust(movePath(source.accountToken)));
  expect(response?.status()).toBe(200);
  await expectNoErrorBleed(page);

  const form = page.locator('form[action="/manage/servers/move"]');
  await expect(form).toBeVisible();
  await expect(form.locator('select[name="new_account"]')).toHaveCount(0);

  // Submitting without a target account shows the error on the form.
  await form.locator(`#selected_server_${server.serverId}`).check();
  await Promise.all([
    page.waitForNavigation({ waitUntil: "load" }),
    form.getByRole("button", { name: "Move servers" }).click(),
  ]);
  await expect(page.locator("#move-account-error")).toBeVisible();
  expect((await getServer(staffSession, source.accountToken, server.ip)).account?.idToken)
    .toBe(source.accountToken);

  await form.locator('input[name="new_account_id"]').fill(target.accountToken);
  await expect(form.locator(`#selected_server_${server.serverId}`)).toBeChecked();
  await Promise.all([
    page.waitForNavigation({ waitUntil: "load" }),
    form.getByRole("button", { name: "Move servers" }).click(),
  ]);
  await expectNoErrorBleed(page);

  await expect(page.getByRole("heading", { name: "Server move completed" })).toBeVisible();
  const targetLink = page.locator(`a[href*="a=${target.accountToken}"]`);
  await expect(targetLink).toHaveCount(1);
  await expect(targetLink).not.toHaveText(/^\s*$/);
  await expect(page.locator("li", { hasText: server.ip })).toBeVisible();

  expect((await getServer(staffSession, target.accountToken, server.ip)).account?.idToken)
    .toBe(target.accountToken);
});
