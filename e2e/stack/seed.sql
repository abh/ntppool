-- Reference data for the e2e stack.
-- Rule: only data production also has. Per-test data goes through
-- `api e2e fixture`, never here. Runs after `api setup`, which has already
-- created the DNS root and the zones.
BEGIN;

INSERT INTO system_settings (key, value, created_on) VALUES
    ('environment', '"devel"', now()),
    ('features', '{"user-deletion": 1, "user-download": 1}', now()),
    ('validation', '{"server_v4": "https://validate4.ntppool.dev/d/", "server_v6": "https://validate6.ntppool.dev/d/"}', now()),
    ('monitor_server_verification_months', '18', now()),
    ('monitor_global_max', '0', now()),
    ('dns_settings', '{"ttl": 30}', now()),
    ('monitors', '{"interval_all": "30s", "interval_active": "5m", "interval_testing": "40m", "interval_candidate": "4h", "candidate_pool": 30, "trial_every": "12h", "candidate_window": "72h", "new_monitor_servers": 100}', now()),
    ('scorer', '{}', now()),
    ('vendors', '1', now())
ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value;

-- Server for tests/scores.spec.ts (NTP_SCORES_TEST_IP, default 216.239.35.4).
-- The public /scores/<ip> page 404s for an unknown IP.
INSERT INTO accounts (id_token, name, public_profile, created_on)
VALUES ('2zrqgk7', 'Test Servers 1', false, now());

-- The Compose Auth0 fixture signs in as this staff user.
INSERT INTO users (id_token, email, name, username)
VALUES ('auth0-e2e-staff', 'auth0-staff@ntppool.test', 'E2E Auth0 Staff', 'auth0-e2e-staff');

INSERT INTO user_identities (profile_id, user_id, provider, email, created_on)
SELECT 'auth0|ntppool-e2e-staff', id, 'auth0', email, now()
FROM users WHERE email = 'auth0-staff@ntppool.test';

INSERT INTO user_privileges (user_id, support_staff)
SELECT id, true FROM users WHERE email = 'auth0-staff@ntppool.test';

INSERT INTO account_users (account_id, user_id)
SELECT a.id, u.id
FROM accounts a CROSS JOIN users u
WHERE a.id_token = '2zrqgk7' AND u.email = 'auth0-staff@ntppool.test';

INSERT INTO servers (ip, ip_version, account_id, hostname, stratum, in_pool,
                     netspeed, netspeed_target, created_on, score_raw)
SELECT '216.239.35.4', 'v4', a.id, 'time.google.com', 1, 1,
       10000, 10000, now(), 20
FROM accounts a
WHERE a.id_token = '2zrqgk7';

INSERT INTO server_zones (server_id, zone_id)
SELECT s.id, z.id
FROM servers s
JOIN zones z ON z.name IN ('@', 'north-america', 'us')
WHERE s.ip = '216.239.35.4';

-- The default monitor config: one settings pseudo-monitor row per address
-- family, which monitor-api merges each monitor's own config over. The two
-- rows carry different levels, as hand-edited data can, so the defaults page
-- starts at "Mixed" (tests/monitor-config-editor.spec.ts). Neither has an
-- address or an account.
INSERT INTO monitors (type, ip, ip_version, tls_name, status, config, created_on)
SELECT 'monitor', NULL, 'v4', 'settings-v4.system', 'active',
       '{"samples": 3, "otlp_log_level": "debug", "base_checks": ["v4-a.example.com", "192.0.2.53"]}', now()
WHERE NOT EXISTS (SELECT 1 FROM monitors WHERE tls_name = 'settings-v4.system');

INSERT INTO monitors (type, ip, ip_version, tls_name, status, config, created_on)
SELECT 'monitor', NULL, 'v6', 'settings-v6.system', 'active',
       '{"samples": 5, "base_checks": ["v6-a.example.com", "2001:db8::53"]}', now()
WHERE NOT EXISTS (SELECT 1 FROM monitors WHERE tls_name = 'settings-v6.system');

-- Dual-stack monitors whose two rows carry different log levels (IPv4 debug,
-- IPv6 unset), as hand-edited data can. The monitor form shows "Mixed" for
-- them; no RPC can create the state. Each belongs to one test, because saving
-- a level makes the rows uniform. They are paused, so they get no score rows.
INSERT INTO monitors (id_token, type, user_id, account_id, hostname, location, ip, ip_version,
                      tls_name, status, config, is_current, created_on)
SELECT v.id_token, 'monitor', u.id, a.id, '', '', v.ip, v.ip_version::monitors_ip_version,
       v.tls_name, 'paused', v.config::jsonb, true, now()
FROM (VALUES
    ('mon-e2emix-r4', '198.51.100.241', 'v4', 'mixed-read.devel.mon.ntppool.dev', '{"otlp_log_level": "debug"}'),
    ('mon-e2emix-r6', '2001:db8:ffff:ffff::241', 'v6', 'mixed-read.devel.mon.ntppool.dev', '{}'),
    ('mon-e2emix-n4', '198.51.100.242', 'v4', 'mixed-normalize.devel.mon.ntppool.dev', '{"otlp_log_level": "debug"}'),
    ('mon-e2emix-n6', '2001:db8:ffff:ffff::242', 'v6', 'mixed-normalize.devel.mon.ntppool.dev', '{}'),
    ('mon-e2emix-c4', '198.51.100.243', 'v4', 'mixed-clear.devel.mon.ntppool.dev', '{"otlp_log_level": "debug"}'),
    ('mon-e2emix-c6', '2001:db8:ffff:ffff::243', 'v6', 'mixed-clear.devel.mon.ntppool.dev', '{}')
) AS v (id_token, ip, ip_version, tls_name, config)
CROSS JOIN accounts a
CROSS JOIN users u
WHERE a.id_token = '2zrqgk7' AND u.email = 'auth0-staff@ntppool.test';

COMMIT;
