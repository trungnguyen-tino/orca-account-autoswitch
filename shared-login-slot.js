'use strict';
// Orca 1.4.237+ gives every Claude account its own config folder (claude-profiles/<id>/home) and pins
// each Claude process to the folder it started in, so picking another account in Orca only reaches
// sessions started afterwards. Claude Code re-reads its login from the macOS Keychain item of its own
// config folder before each request (30 s cache), so a running session follows an account change only
// when that item changes.
//
// This module keeps ONE shared login every Orca pane uses — the System default item
// "Claude Code-credentials" (~/.claude) — and moves the chosen account's login into it. Each account's
// own profile item stays the home of its login: the shared copy is synced back (newest token wins)
// every run and before switching away, so a token refreshed by a session is never lost.
// Only `claudeAiOauth` moves; other fields of an item (MCP logins) stay where they are.
// Token values are never logged: only short fingerprints.
const { execFileSync } = require('node:child_process');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const PROFILES_DIR = path.join(os.homedir(), 'Library/Application Support/orca/claude-profiles');
const SHARED_SERVICE = 'Claude Code-credentials';
const BACKUP_SERVICE = 'orca-account-autoswitch saved System default login';
const PARK_SERVICE_PREFIX = 'orca-account-autoswitch parked login ';
// A running Claude Code notices a login change by the mtime of <config dir>/.credentials.json when that
// file exists (~/.claude keeps a plaintext copy); while it is unchanged the session keeps its old token
// in memory and never re-reads the Keychain. Touching it (content untouched) makes every session on the
// shared login re-read the Keychain at its next request.
const SHARED_CHANGE_MARKER = path.join(os.homedir(), '.claude', '.credentials.json');
const STATE_PATH = path.join(__dirname, 'shared-slot.json');
const PROFILE_URL = 'https://api.anthropic.com/api/oauth/profile';
const SECURITY_STDIN_LIMIT = 4032; // `security -i` drops longer lines (same limit Claude Code uses)

/** Keychain account Claude Code and Orca use for these items. */
function keychainAccount() {
  let name;
  try {
    name = process.env.USER || os.userInfo().username;
  } catch {
    return 'claude-code-user';
  }
  return /^[a-zA-Z0-9._-]+$/.test(name) ? name : 'claude-code-user';
}

function profileHome(accountId) {
  return path.join(PROFILES_DIR, accountId, 'home');
}

/** Keychain service Claude Code uses for a CLAUDE_CONFIG_DIR. */
function serviceFor(configDir) {
  return `Claude Code-credentials-${crypto.createHash('sha256').update(configDir.normalize('NFC')).digest('hex').slice(0, 8)}`;
}

function ownService(accountId) {
  return serviceFor(profileHome(accountId));
}

/** Parsed JSON of a Keychain item, or null when it does not exist. */
function readItem(service) {
  let out;
  try {
    out = execFileSync('security', ['find-generic-password', '-a', keychainAccount(), '-s', service, '-w'], {
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'ignore']
    }).trim();
  } catch (err) {
    if (err.status === 44) return null; // errSecItemNotFound
    throw new Error(`không đọc được Keychain "${service}" (exit ${err.status})`);
  }
  // `security -w` prints data it considers binary as hex.
  return JSON.parse(out.startsWith('{') ? out : Buffer.from(out, 'hex').toString('utf8'));
}

/** Writes a Keychain item the way Claude Code does, then reads it back to confirm. */
function writeItem(service, data) {
  const hex = Buffer.from(JSON.stringify(data), 'utf8').toString('hex');
  const account = keychainAccount();
  const line = `add-generic-password -U -a "${account}" -s "${service}" -X "${hex}"\n`;
  if (line.length <= SECURITY_STDIN_LIMIT) {
    execFileSync('security', ['-i'], { input: line, stdio: ['pipe', 'ignore', 'ignore'] });
  } else {
    execFileSync('security', ['add-generic-password', '-U', '-a', account, '-s', service, '-X', hex], { stdio: 'ignore' });
  }
  if (readItem(service)?.claudeAiOauth?.accessToken !== data.claudeAiOauth?.accessToken) {
    throw new Error(`ghi Keychain "${service}" xong nhưng đọc lại không khớp`);
  }
}

/** Writes the shared login and tells running sessions to re-read it (see SHARED_CHANGE_MARKER). */
function writeShared(data) {
  writeItem(SHARED_SERVICE, data);
  const now = new Date();
  try {
    fs.utimesSync(SHARED_CHANGE_MARKER, now, now);
  } catch (err) {
    if (err.code !== 'ENOENT') throw err; // no marker: sessions re-read the Keychain within 30 s anyway
  }
}

/** Short, non-reversible id of a login, for logs and state. */
function fingerprint(oauth) {
  return oauth?.accessToken ? crypto.createHash('sha256').update(oauth.accessToken).digest('hex').slice(0, 16) : null;
}

function readState() {
  try {
    return JSON.parse(fs.readFileSync(STATE_PATH, 'utf8'));
  } catch {
    return { liveAccountId: null, movedAt: 0, sharedFingerprint: null };
  }
}

function writeState(state) {
  fs.writeFileSync(`${STATE_PATH}.tmp`, JSON.stringify(state, null, 2));
  fs.renameSync(`${STATE_PATH}.tmp`, STATE_PATH);
}

/** Who a login belongs to, from Anthropic's profile endpoint; null when it cannot be told. */
async function loginOwner(oauth) {
  try {
    const res = await fetch(PROFILE_URL, {
      headers: { Authorization: `Bearer ${oauth.accessToken}`, 'anthropic-beta': 'oauth-2025-04-20' },
      signal: AbortSignal.timeout(10_000)
    });
    if (!res.ok) return null;
    const body = await res.json();
    return { email: body.account?.email ?? null, organizationUuid: body.organization?.uuid ?? null };
  } catch {
    return null;
  }
}

/** A refreshed login is the one that expires later; an emptied refresh token means a dead login. */
function newerLogin(a, b) {
  if (!a?.accessToken || a.refreshToken === '') return false;
  if (!b?.accessToken || b.refreshToken === '') return true;
  return (a.expiresAt ?? 0) > (b.expiresAt ?? 0);
}

/**
 * Keeps a hosting item (the shared login, or an old profile folder hosting another account) and the
 * hosted account's own item on the same, newest token. A hosted token this tool did not put there is
 * only copied home after Anthropic confirms it is that account's (someone may have run /login there).
 *
 * @returns {Promise<{note: string|null, fingerprint?: string}>} what happened, for the log, and the
 *          fingerprint now in the hosting item; note is null when both already match
 */
async function syncHost(hostService, writeHost, knownFingerprint, liveAccount) {
  const hostItem = readItem(hostService) ?? {};
  const ownItem = readItem(ownService(liveAccount.id)) ?? {};
  const hosted = hostItem.claudeAiOauth;
  const own = ownItem.claudeAiOauth;
  if (hosted?.accessToken && hosted.accessToken === own?.accessToken) return { note: null };

  if (newerLogin(hosted, own)) {
    if (fingerprint(hosted) !== knownFingerprint) {
      const owner = await loginOwner(hosted);
      const matches = owner && owner.email === liveAccount.email
        && (!liveAccount.organizationUuid || owner.organizationUuid === liveAccount.organizationUuid);
      if (!matches) return { note: `khe đang chứa login lạ (${owner?.email ?? 'không xác định'}), không chép về khe riêng` };
    }
    writeItem(ownService(liveAccount.id), { ...ownItem, claudeAiOauth: hosted });
    return { note: 'token mới ở khe đang dùng → chép về khe riêng', fingerprint: fingerprint(hosted) };
  }
  if (!own?.accessToken) return { note: 'khe riêng không có token, giữ nguyên' };
  writeHost({ ...hostItem, claudeAiOauth: own });
  return { note: 'token mới ở khe riêng → chép vào khe đang dùng', fingerprint: fingerprint(own) };
}

/** syncHost for the shared login. */
async function syncLiveLogin(state, liveAccount) {
  const { note, fingerprint: fp } = await syncHost(SHARED_SERVICE, writeShared, state.sharedFingerprint, liveAccount);
  if (fp) state.sharedFingerprint = fp;
  return note;
}

/**
 * Puts `target`'s login into the shared item. The outgoing account's newest token goes home first;
 * on the very first move the System default login is saved to its own Keychain item for restoreSystemDefault().
 */
async function moveIntoShared(state, accounts, targetId) {
  const target = readItem(ownService(targetId))?.claudeAiOauth;
  if (!target?.accessToken) throw new Error('khe riêng của acc đích không có token Claude');
  const live = accounts.find((a) => a.id === state.liveAccountId);
  if (live) {
    await syncLiveLogin(state, live);
  } else {
    const original = readItem(SHARED_SERVICE);
    if (original?.claudeAiOauth && !readItem(BACKUP_SERVICE)) writeItem(BACKUP_SERVICE, original);
  }
  const sharedItem = readItem(SHARED_SERVICE) ?? {};
  writeShared({ ...sharedItem, claudeAiOauth: target });
  Object.assign(state, { liveAccountId: targetId, movedAt: Date.now(), sharedFingerprint: fingerprint(target) });
  writeState(state);
}

/** Gives ~/.claude its own login back (the one saved before the first move) and forgets the live account. */
async function restoreSystemDefault(state, accounts) {
  const backup = readItem(BACKUP_SERVICE);
  if (!backup?.claudeAiOauth) throw new Error('không có login System default đã cất');
  const live = accounts.find((a) => a.id === state.liveAccountId);
  if (live) await syncLiveLogin(state, live);
  writeShared({ ...(readItem(SHARED_SERVICE) ?? {}), claudeAiOauth: backup.claudeAiOauth });
  writeState({ liveAccountId: null, movedAt: Date.now(), sharedFingerprint: fingerprint(backup.claudeAiOauth) });
}

/**
 * Old profile folders: sessions opened before the shared login (or while an account was picked in Orca)
 * stay pinned to their account's own profile folder and never see the shared login. Unlike ~/.claude
 * these folders have no .credentials.json, so their sessions re-read the folder's Keychain item at
 * every request (30 s cache). When such sessions hit a limit, another account is hosted in that item:
 * the owner's own login is parked in a separate Keychain item and comes back once the last session
 * in the folder has exited. state.hosted = { ownerId: { liveAccountId, movedAt, fingerprint } }.
 */
const parkService = (ownerId) => `${PARK_SERVICE_PREFIX}${ownerId}`;

function deleteItem(service) {
  try {
    execFileSync('security', ['delete-generic-password', '-a', keychainAccount(), '-s', service], { stdio: 'ignore' });
  } catch {
    // already gone
  }
}

function writeOwn(ownerId) {
  return (data) => writeItem(ownService(ownerId), data);
}

/** syncHost for an old profile folder hosting another account. */
async function syncHosted(state, accounts, ownerId) {
  const hosted = state.hosted?.[ownerId];
  const live = hosted && accounts.find((a) => a.id === hosted.liveAccountId);
  if (!live) return null;
  const { note, fingerprint: fp } = await syncHost(ownService(ownerId), writeOwn(ownerId), hosted.fingerprint, live);
  if (fp) hosted.fingerprint = fp;
  return note;
}

/** Hosts `targetId`'s login in the old profile folder of `ownerId`; the owner's own login is parked first. */
async function hostInOldProfile(state, accounts, ownerId, targetId) {
  const target = readItem(ownService(targetId))?.claudeAiOauth;
  if (!target?.accessToken) throw new Error('khe riêng của acc đích không có token Claude');
  if (state.hosted?.[ownerId]) {
    await syncHosted(state, accounts, ownerId); // the outgoing account's newest token goes home first
  } else {
    const ownerItem = readItem(ownService(ownerId));
    if (ownerItem?.claudeAiOauth && !readItem(parkService(ownerId))) writeItem(parkService(ownerId), ownerItem);
  }
  writeItem(ownService(ownerId), { ...(readItem(ownService(ownerId)) ?? {}), claudeAiOauth: target });
  state.hosted = { ...state.hosted, [ownerId]: { liveAccountId: targetId, movedAt: Date.now(), fingerprint: fingerprint(target) } };
  writeState(state);
}

/** The last session of an old profile folder exited: the owner gets its own login back. */
async function releaseOldProfile(state, accounts, ownerId) {
  await syncHosted(state, accounts, ownerId);
  const parked = readItem(parkService(ownerId));
  if (parked?.claudeAiOauth) {
    writeItem(ownService(ownerId), { ...(readItem(ownService(ownerId)) ?? {}), claudeAiOauth: parked.claudeAiOauth });
    deleteItem(parkService(ownerId));
  }
  delete state.hosted[ownerId];
  writeState(state);
}

/** When the login in an account's own profile folder runs out (epoch ms); null when there is none or it is dead. */
function ownLoginExpiresAt(accountId) {
  const oauth = readItem(ownService(accountId))?.claudeAiOauth;
  return oauth?.accessToken && oauth.refreshToken !== '' ? oauth.expiresAt ?? null : null;
}

/**
 * The plan a login was issued for, named as Orca names it (`planType`): pro, max_5x, max_20x, team,
 * enterprise…; null when there is no login. Max carries its multiplier from `rateLimitTier`.
 */
function planName(oauth) {
  const type = typeof oauth?.subscriptionType === 'string' ? oauth.subscriptionType.trim().toLowerCase() : '';
  if (!type) return null;
  const multiplier = /(?:^|_)max_(\d+x)$/i.exec(String(oauth.rateLimitTier ?? '').trim())?.[1];
  return type === 'max' && multiplier ? `max_${multiplier.toLowerCase()}` : type;
}

/**
 * An account's plan, read from its own login. An owner lending its old profile folder (`hosted`) has
 * another account's login there; its own is parked meanwhile. null when unreadable this time.
 */
function ownPlan(accountId, lent = false) {
  try {
    return planName(readItem(lent ? parkService(accountId) : ownService(accountId))?.claudeAiOauth);
  } catch {
    return null;
  }
}

/**
 * Accounts that still have a running Claude session pinned to their own profile folder (started before
 * the shared login, or launched while another account was picked in Orca). Moving such an account into
 * the shared login would put the same token in two Keychain items in use at once; both sides then
 * refresh it near expiry and one copy dies, so these accounts are not chosen while the session lives.
 */
function busyAccountIds(accountIds) {
  const busy = new Set();
  for (const id of accountIds) {
    let files = [];
    try {
      files = fs.readdirSync(path.join(profileHome(id), 'sessions')).filter((f) => /^\d+\.json$/.test(f));
    } catch {
      continue;
    }
    for (const file of files) {
      try {
        process.kill(Number.parseInt(file, 10), 0);
        busy.add(id);
        break;
      } catch {
        // pid gone: a leftover session file
      }
    }
  }
  return busy;
}

module.exports = {
  profileHome,
  readState,
  writeState,
  syncLiveLogin,
  moveIntoShared,
  syncHosted,
  hostInOldProfile,
  releaseOldProfile,
  ownLoginExpiresAt,
  ownPlan,
  planName,
  restoreSystemDefault,
  busyAccountIds,
  newerLogin,
  fingerprint
};
