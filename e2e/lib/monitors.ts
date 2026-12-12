import { expect, type Page } from "@playwright/test";
import { runApiCli } from "./apicli";
import { connectRpc } from "./auth";
import { swapFragment } from "./helpers";
import { boolField, idField, intField, record, stringField } from "./json";

// Monitor list and account monitor-config helpers.
//
// Routes: lib/NTPPool/Control/Manage/Monitor.pm render_monitors
// (/manage/monitors?a=<token>), rendering tpl/monitors/list.html, and
// render_admin_list (/manage/monitors/admin), rendering
// tpl/monitors/admin_list.html, which PROCESSes list.html with
// admin_list = 1; lib/NTPPool/Control/Manage/Account.pm
// render_monitor_config_form / render_monitor_config_update
// (/manage/account/monitor-config?a=<token>), HTMX fragments swapped into
// #monitor-config-display. The monitor-config routes answer 403 unless the
// viewer is a monitor admin. render_monitor_defaults
// (/manage/monitors/admin/defaults, GET and POST) and
// render_monitor_config_update (POST /manage/monitors/monitor/config) are the
// monitor-admin forms for the OTLP log level and the default base checks;
// tests/monitor-config-editor.spec.ts drives them.

export const MONITOR_LIST_PATH = "/manage/monitors";
export const ADMIN_MONITOR_LIST_PATH = "/manage/monitors/admin";
export const MONITOR_CONFIG_PATH = "/manage/account/monitor-config";
export const MONITOR_DEFAULTS_PATH = "/manage/monitors/admin/defaults";
export const MONITOR_LEVEL_PATH = "/manage/monitors/monitor/config";

/** The per-account monitor list for an explicit account context. */
export function monitorListUrl(accountToken: string): string {
  return `${MONITOR_LIST_PATH}?a=${encodeURIComponent(accountToken)}`;
}

export function monitorUrl(accountToken: string, tlsName: string): string {
  return `/manage/monitors/monitor?a=${encodeURIComponent(accountToken)}&name=${encodeURIComponent(tlsName)}`;
}

export function monitorConfigUrl(accountToken: string): string {
  return `${MONITOR_CONFIG_PATH}?a=${encodeURIComponent(accountToken)}`;
}

export interface MonitorAccountFlags {
  monitorEnabled: boolean;
  monitorLimitOverride: boolean;
  monitorsPerServerLimitOverride: boolean;
  registrationDisabled: boolean;
}

export interface ListedMonitor {
  tlsName: string;
  accountToken: string;
  /** Undefined when the response has no `flags` key (non-monitor-admin callers). */
  flags?: MonitorAccountFlags;
}

/**
 * MonitorService.ListMonitors for one account (X-Account). Proto JSON omits
 * false booleans and empty lists, so those read as false / empty; a present
 * `account.flags` object, even `{}`, means the API disclosed the flags.
 */
export async function listMonitors(sessionToken: string, accountToken: string): Promise<ListedMonitor[]> {
  const raw = record(await connectRpc<unknown>(
    "ListMonitors",
    "ntppool.monitor.v1.MonitorService/ListMonitors",
    { Authorization: `Bearer ${sessionToken}`, "X-Account": accountToken },
    {},
    accountToken,
  ), "ListMonitors response");
  const monitors = raw.monitors ?? [];
  if (!Array.isArray(monitors)) throw new Error("ListMonitors monitors is malformed");
  return monitors.map((value, index) => {
    const label = `ListMonitors monitor ${index}`;
    const monitor = record(value, label);
    const account = record(monitor.account, `${label} account`);
    const listed: ListedMonitor = {
      tlsName: stringField(monitor.tls_name, `${label} tls_name`),
      accountToken: stringField(account.id_token, `${label} account.id_token`),
    };
    if (account.flags !== undefined) {
      const flags = record(account.flags, `${label} account.flags`);
      listed.flags = {
        monitorEnabled: boolField(flags.monitor_enabled, `${label} flags.monitor_enabled`),
        monitorLimitOverride: boolField(flags.monitor_limit_override, `${label} flags.monitor_limit_override`),
        monitorsPerServerLimitOverride: boolField(flags.monitors_per_server_limit_override, `${label} flags.monitors_per_server_limit_override`),
        registrationDisabled: boolField(flags.registration_disabled, `${label} flags.registration_disabled`),
      };
    }
    return listed;
  });
}

export interface MonitorConfigUpdate {
  monitorEnabled?: boolean;
  /** 0 clears the override; -1 disables registration. */
  monitorLimit?: number;
  /** 0 clears the override. */
  monitorsPerServerLimit?: number;
}

/** AccountService.UpdateAccountMonitorConfig as a monitor admin; sends only the given fields. */
export async function updateAccountMonitorConfig(
  sessionToken: string,
  accountToken: string,
  update: MonitorConfigUpdate,
): Promise<void> {
  const body: Record<string, unknown> = {};
  if (update.monitorEnabled !== undefined) body.monitor_enabled = update.monitorEnabled;
  if (update.monitorLimit !== undefined) body.monitor_limit = update.monitorLimit;
  if (update.monitorsPerServerLimit !== undefined) body.monitors_per_server_limit = update.monitorsPerServerLimit;
  if (Object.keys(body).length === 0) throw new Error("updateAccountMonitorConfig needs at least one field");
  record(await connectRpc<unknown>(
    "UpdateAccountMonitorConfig",
    "ntppool.account.v1.AccountService/UpdateAccountMonitorConfig",
    { Authorization: `Bearer ${sessionToken}`, "X-Account": accountToken },
    body,
    accountToken,
  ), "UpdateAccountMonitorConfig response");
}

/**
 * Click a button that swaps #monitor-config-display and wait until htmx has
 * wired up the new fragment; see swapFragment.
 */
export async function swapMonitorConfig(
  page: Page,
  buttonName: string,
  method: "GET" | "POST",
) {
  await swapFragment(page, "#monitor-config-display", MONITOR_CONFIG_PATH, method, () =>
    page.getByRole("button", { name: buttonName }).click(),
  );
}

/** Replace the display card with the edit form. */
export async function openMonitorConfigEditor(page: Page) {
  await swapMonitorConfig(page, "Edit Configuration", "GET");
}

/** Save the open edit form and wait for the "Updated" display card. */
export async function saveMonitorConfig(page: Page) {
  await swapMonitorConfig(page, "Save Changes", "POST");
  await expect(page.locator("#monitor-config-display .badge-success")).toHaveText(/Updated/);
}

export interface FamilyDefaults {
  rowId: string;
  /** As stored; empty when unset. */
  level: string;
  /** The stored base_checks JSON text; empty when the key is absent. */
  checksJson: string;
  samples: number;
}

export interface MonitorDefaults {
  ipv4: FamilyDefaults;
  ipv6: FamilyDefaults;
}

function familyDefaults(value: unknown, label: string): FamilyDefaults {
  const family = record(value, label);
  return {
    rowId: idField(family.row_id, `${label} row_id`),
    level: family.otlp_log_level === undefined ? "" : stringField(family.otlp_log_level, `${label} otlp_log_level`, true),
    checksJson: family.base_checks_json === undefined ? "" : stringField(family.base_checks_json, `${label} base_checks_json`, true),
    samples: family.samples === undefined ? 0 : intField(family.samples, `${label} samples`),
  };
}

/** MonitorService.GetMonitorDefaults as a monitor admin. */
export async function getMonitorDefaults(sessionToken: string): Promise<MonitorDefaults> {
  const raw = record(await connectRpc<unknown>(
    "GetMonitorDefaults",
    "ntppool.monitor.v1.MonitorService/GetMonitorDefaults",
    { Authorization: `Bearer ${sessionToken}` },
    {},
  ), "GetMonitorDefaults response");
  return {
    ipv4: familyDefaults(raw.ipv4, "GetMonitorDefaults ipv4"),
    ipv6: familyDefaults(raw.ipv6, "GetMonitorDefaults ipv6"),
  };
}

export interface MonitorDefaultsWanted {
  /** debug, info, warn, error, or "" to remove the key. */
  level?: string;
  ipv4Checks?: string[];
  ipv6Checks?: string[];
}

/**
 * UpdateMonitorDefaults as a monitor admin, sending each wanted field with
 * the expectation GetMonitorDefaults returns now. A level edit carries the
 * expectation of both rows, as the API requires. A value that is already
 * stored is not changed or logged by the API.
 */
export async function setMonitorDefaults(sessionToken: string, wanted: MonitorDefaultsWanted): Promise<void> {
  const current = await getMonitorDefaults(sessionToken);
  const body: Record<string, unknown> = {};
  const expected = (family: FamilyDefaults) => ({ row_id: family.rowId, level: family.level });
  if (wanted.level !== undefined) {
    body.otlp_log_level = {
      expected_v4: expected(current.ipv4),
      expected_v6: expected(current.ipv6),
      value: wanted.level,
    };
  }
  for (const [key, family, list] of [
    ["base_checks_v4_json", current.ipv4, wanted.ipv4Checks],
    ["base_checks_v6_json", current.ipv6, wanted.ipv6Checks],
  ] as const) {
    if (list === undefined) continue;
    body[key] = { expected_json: family.checksJson, value: JSON.stringify(list) };
  }
  if (Object.keys(body).length > 0) {
    record(await connectRpc<unknown>(
      "UpdateMonitorDefaults",
      "ntppool.monitor.v1.MonitorService/UpdateMonitorDefaults",
      { Authorization: `Bearer ${sessionToken}` },
      body,
    ), "UpdateMonitorDefaults response");
  }
}

export interface MonitorConfigRow {
  tlsName: string;
  ipVersion: 4 | 6;
  /** The row's whole config; keys left out are removed. */
  config: Record<string, unknown>;
}

/**
 * Replace the config of existing monitors rows through `api e2e
 * monitor-config set`, in one transaction. The command takes only the two
 * settings rows (settings-v4.system, settings-v6.system) and the mixed-read,
 * mixed-normalize and mixed-clear monitors stack/seed.sql creates, and never
 * creates a row. It is the only way to give a monitor's two rows different
 * log levels.
 */
export async function setMonitorConfigs(rows: MonitorConfigRow[]): Promise<void> {
  const raw = record(await runApiCli<unknown>(
    "e2e monitor-config set",
    ["e2e", "monitor-config", "set"],
    { rows: rows.map((row) => ({ tls_name: row.tlsName, ip_version: row.ipVersion, config: row.config })) },
  ), "e2e monitor-config set response");
  if (!Array.isArray(raw.rows) || raw.rows.length !== rows.length) {
    throw new Error("e2e monitor-config set rows did not preserve request count");
  }
  raw.rows.forEach((value, index) => {
    const label = `e2e monitor-config set row ${index}`;
    const row = record(value, label);
    if (row.tls_name !== rows[index].tlsName || row.ip_version !== rows[index].ipVersion) {
      throw new Error(`${label} did not preserve request order`);
    }
    idField(row.monitor_id, `${label} monitor_id`);
  });
}

export interface StoredLevels {
  /** Undefined when the row is absent or the API did not disclose it. */
  ipv4?: string;
  ipv6?: string;
}

/** The otlp_log_level stored on each address row, from MonitorService.GetMonitor as a monitor admin. */
export async function getMonitorLevels(sessionToken: string, accountToken: string, tlsName: string): Promise<StoredLevels> {
  const raw = record(await connectRpc<unknown>(
    "GetMonitor",
    "ntppool.monitor.v1.MonitorService/GetMonitor",
    { Authorization: `Bearer ${sessionToken}`, "X-Account": accountToken },
    { name: tlsName },
    tlsName,
  ), "GetMonitor response");
  const monitor = record(raw.monitor, "GetMonitor monitor");
  const levels: StoredLevels = {};
  for (const family of ["ipv4", "ipv6"] as const) {
    if (monitor[family] === undefined) continue;
    const addr = record(monitor[family], `GetMonitor ${family}`);
    if (addr.otlp_log_level !== undefined) {
      levels[family] = stringField(addr.otlp_log_level, `GetMonitor ${family} otlp_log_level`, true);
    }
  }
  return levels;
}
