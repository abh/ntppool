import { readFile } from "node:fs/promises";
import { expect, test } from "@playwright/test";
import { realStripe } from "../lib/stripe";

// stripe-gw's /api/v1 routes take only the stack's client key
// (e2e/stack/seed writes it; the API, the Perl app and this suite send it).
// The stub (stripe-stub.caddy) wants any bearer header; the real gateway
// (stripe-gw-start: CLIENT_KEYS_FILE, API_AUTH_MODE=enforce) wants that key.
// If the gateway let a request without the key through, every other spec
// would still pass, so this one asks for the 401 directly.
//
// fetch, not Playwright's request fixture: a trace records request headers,
// and the client key must not end up in one.

const PROTECTED = "/api/v1/products";

async function get(token?: string): Promise<number> {
  const base = process.env.stripe_gw_service;
  if (!base) throw new Error("stripe_gw_service is not set (the stack's test runner sets it)");
  const response = await fetch(new URL(PROTECTED, base), {
    headers: token === undefined ? {} : { Authorization: `Bearer ${token}` },
    redirect: "error",
    signal: AbortSignal.timeout(30_000),
  });
  await response.body?.cancel();
  return response.status;
}

async function stackKey(): Promise<string> {
  const file = process.env.stripe_gw_token_file;
  if (!file) throw new Error("stripe_gw_token_file is not set (the stack's test runner sets it)");
  const key = (await readFile(file, "utf8")).trim();
  if (!key) throw new Error(`${file} is empty`);
  return key;
}

test.describe("stripe-gw client auth", () => {
  // playwright.config.ts resolves E2E_TARGET (default "stack") before this loads.
  test.skip(process.env.E2E_TARGET !== "stack", "needs the stack's stripe-gw and its client key");

  test("a request without a bearer token gets 401", async () => {
    expect(await get(), `GET ${PROTECTED} without Authorization`).toBe(401);
  });

  test("a bearer token that isn't the stack's key gets 401", async () => {
    test.skip(!realStripe, "the stub accepts any bearer token; start the stack with E2E_STRIPE=1");
    expect(await get("e2e-not-the-client-key"), `GET ${PROTECTED} with another key`).toBe(401);
  });

  test("the stack's client key gets through", async () => {
    // The control for the two above: the route answers when the key is sent.
    expect(await get(await stackKey()), `GET ${PROTECTED} with the stack's key`).toBe(200);
  });
});
