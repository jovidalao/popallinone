// Plugin directory rules and storage: who may publish what, what a reviewer sees, and what ends up listed.
import { DatabaseSync } from 'node:sqlite'
import { createHash, randomBytes } from 'node:crypto'
import { diffLines } from './html.js'

const DAY = 86_400_000
const MAX_PENDING = 5
const MAX_PER_DAY = 20
export const RESERVED = new Set(['admin', 'api', 'feed', 'guide', 'index', 'mine', 'new', 'official', 'popallinone', 'review', 'search', 'submit'])

/** Shown to the person as is. */
export class StoreError extends Error {
  constructor(en, zh) { super(en); this.text = { en, zh } }
}
const say = (en, zh) => ({ en, zh })
export const sha256 = s => createHash('sha256').update(s).digest('hex')
const squash = s => s.normalize('NFKC').toLowerCase().replace(/[^\p{L}\p{N}]/gu, '')

export function compareVersions(a, b) {
  const x = a.split('.').map(Number), y = b.split('.').map(Number)
  return x[0] - y[0] || x[1] - y[1] || x[2] - y[2]
}

/** Decides review order only. Every submission is still read by a person. */
export function riskOf(report) {
  const { action, permissions, command, app } = report.plugin
  if (permissions.length || report.cautions.length) return 'high'
  if (command || app) return 'medium'
  return action === 'open' || action === 'ai' ? 'low' : 'medium'
}

/** `check(source)` resolves to a `paio check --json` report; `sign(source)` to the signed file. */
export function openStore(path, { check, sign, adminId, now = Date.now }) {
  const db = new DatabaseSync(path)
  db.exec(`
    PRAGMA journal_mode = WAL;
    PRAGMA foreign_keys = ON;
    PRAGMA busy_timeout = 3000;
    CREATE TABLE IF NOT EXISTS users (
      id INTEGER PRIMARY KEY, login TEXT NOT NULL, name TEXT, created_at INTEGER NOT NULL, seen_at INTEGER NOT NULL,
      banned_at INTEGER, ban_reason TEXT) STRICT;
    CREATE TABLE IF NOT EXISTS sessions (
      token TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users, created_at INTEGER NOT NULL, expires_at INTEGER NOT NULL) STRICT;
    CREATE TABLE IF NOT EXISTS submissions (
      id INTEGER PRIMARY KEY, plugin_id TEXT NOT NULL, version TEXT NOT NULL, user_id INTEGER NOT NULL REFERENCES users,
      source TEXT NOT NULL, report TEXT NOT NULL, risk TEXT NOT NULL, cautions TEXT NOT NULL, author_note TEXT NOT NULL DEFAULT '',
      status TEXT NOT NULL CHECK (status IN ('pending', 'approved', 'changes', 'rejected', 'withdrawn')),
      review_note TEXT NOT NULL DEFAULT '', created_at INTEGER NOT NULL, reviewed_at INTEGER,
      reviewer_id INTEGER REFERENCES users, signed TEXT) STRICT;
    CREATE UNIQUE INDEX IF NOT EXISTS one_pending_per_plugin ON submissions (plugin_id) WHERE status = 'pending';
    CREATE INDEX IF NOT EXISTS submissions_by_user ON submissions (user_id, created_at);
    CREATE TABLE IF NOT EXISTS plugins (
      id TEXT PRIMARY KEY, owner_id INTEGER NOT NULL REFERENCES users, current_id INTEGER NOT NULL REFERENCES submissions,
      featured INTEGER NOT NULL DEFAULT 0, downloads INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL,
      delisted_at INTEGER, delist_reason TEXT) STRICT;
    CREATE TABLE IF NOT EXISTS audit (
      id INTEGER PRIMARY KEY, at INTEGER NOT NULL, actor_id INTEGER NOT NULL, action TEXT NOT NULL, target TEXT NOT NULL, detail TEXT NOT NULL) STRICT;
  `)
  const statements = new Map()
  const q = sql => statements.get(sql) ?? (statements.set(sql, db.prepare(sql)), statements.get(sql))
  const one = (sql, ...args) => q(sql).get(...args)
  const all = (sql, ...args) => q(sql).all(...args)
  const run = (sql, ...args) => q(sql).run(...args)
  function transaction(body) {
    db.exec('BEGIN IMMEDIATE')
    try { const result = body(); db.exec('COMMIT'); return result } catch (e) { db.exec('ROLLBACK'); throw e }
  }
  const log = (actor, action, target, detail = '') =>
    run('INSERT INTO audit (at, actor_id, action, target, detail) VALUES (?, ?, ?, ?, ?)', now(), actor.id, action, String(target), detail)
  const isAdmin = user => user?.id === adminId
  const requireAdmin = user => { if (!isAdmin(user)) throw new StoreError('Only the maintainer can do this.', '只有维护者可以执行此操作') }

  const listedSQL = `
    SELECT p.id, p.owner_id, p.featured, p.downloads, p.created_at, p.delisted_at, p.delist_reason, s.id AS submission_id, s.version,
      s.source, s.signed, s.report, s.reviewed_at AS updated_at, u.login AS owner
    FROM plugins p JOIN submissions s ON s.id = p.current_id JOIN users u ON u.id = p.owner_id`
  const toPlugin = row => row && {
    ...row, report: JSON.parse(row.report), info: JSON.parse(row.report).plugin, official: row.owner_id === adminId
  }
  const toSubmission = row => row && {
    ...row, report: JSON.parse(row.report), info: JSON.parse(row.report).plugin, cautions: JSON.parse(row.cautions)
  }

  /** Directory rules on top of `paio check`: ownership, versions, names. Returns what blocks and what a reviewer should see. */
  function assess(report, user) {
    const errors = [], cautions = []
    const { id, version, name, author, permissions, hosts } = report.plugin
    const listed = toPlugin(one(`${listedSQL} WHERE p.id = ?`, id))
    if (RESERVED.has(id)) errors.push(say(`The id "${id}" is reserved. Choose another one.`, `id「${id}」是保留名称，请换一个`))
    if (listed && user && listed.owner_id !== user.id) {
      errors.push(say(`The id "${id}" already belongs to @${listed.owner}. Choose another one.`, `id「${id}」已属于 @${listed.owner}，请换一个`))
    }
    const pending = one(`SELECT user_id FROM submissions WHERE plugin_id = ? AND status = 'pending'`, id)
    if (pending && user && pending.user_id !== user.id && !listed) {
      errors.push(say(`Another author has already submitted "${id}". Choose another id.`, `已有其他作者提交了「${id}」，请换一个 id`))
    }
    const newest = all(`SELECT version FROM submissions WHERE plugin_id = ? AND status = 'approved'`, id).map(r => r.version).sort(compareVersions).at(-1)
    if (newest && version && compareVersions(version, newest) <= 0) { // a missing version is in the report already
      errors.push(say(`Version ${version} must be higher than the published ${newest}.`, `版本号 ${version} 需要高于已发布的 ${newest}`))
    }
    if (user && !isAdmin(user) && [name, author ?? ''].some(s => squash(s).includes('popallinone'))) {
      errors.push(say('"PopAllInOne" is reserved for official plugins. Use your own name.', '「PopAllInOne」仅供官方插件使用，请改用你自己的名称'))
    }
    const twin = all(`${listedSQL} WHERE p.id != ? AND p.delisted_at IS NULL`, id).map(toPlugin).find(p => squash(p.info.name) === squash(name))
    if (twin) cautions.push(say(`Same name as the published plugin ${twin.id} by @${twin.owner}`, `与 @${twin.owner} 已发布的插件 ${twin.id} 同名`))
    if (listed) {
      const added = (now_, was) => now_.filter(x => !was.includes(x))
      const newPermissions = added(permissions, listed.info.permissions), newHosts = added(hosts, listed.info.hosts)
      if (newPermissions.length) cautions.push(say(`This update adds permissions: ${newPermissions.join(', ')}`, `本次更新新增权限：${newPermissions.join('、')}`))
      if (newHosts.length) cautions.push(say(`This update connects to new hosts: ${newHosts.join(', ')}`, `本次更新新增访问域名：${newHosts.join('、')}`))
      for (const key of ['command', 'app']) {
        const before = listed.info[key] ?? '', after = report.plugin[key] ?? ''
        if (before !== after) cautions.push(say(`This update changes \`${key}\` from "${before}" to "${after}"`, `本次更新把 \`${key}\` 从「${before}」改为「${after}」`))
      }
      if (listed.info.action !== report.plugin.action) cautions.push(say(`This update changes the action from ${listed.info.action} to ${report.plugin.action}`, `本次更新把动作从 ${listed.info.action} 改为 ${report.plugin.action}`))
    }
    return { errors, cautions, listed }
  }

  const store = {
    db, isAdmin,

    // Accounts

    signIn(profile) {
      run(`INSERT INTO users (id, login, name, created_at, seen_at) VALUES (?, ?, ?, ?, ?)
        ON CONFLICT (id) DO UPDATE SET login = excluded.login, name = excluded.name, seen_at = excluded.seen_at`,
        profile.id, profile.login, profile.name ?? null, now(), now())
      const token = randomBytes(32).toString('base64url')
      run('DELETE FROM sessions WHERE expires_at < ?', now())
      run('INSERT INTO sessions (token, user_id, created_at, expires_at) VALUES (?, ?, ?, ?)', sha256(token), profile.id, now(), now() + 30 * DAY)
      return token
    },
    session(token) {
      if (!token) return null
      const row = one(`SELECT u.*, s.created_at AS session_at FROM sessions s JOIN users u ON u.id = s.user_id WHERE s.token = ? AND s.expires_at > ?`, sha256(token), now())
      return row ? { ...row, admin: isAdmin(row) } : null
    },
    signOut(token) { if (token) run('DELETE FROM sessions WHERE token = ?', sha256(token)) },

    // Directory

    list: () => all(`${listedSQL} WHERE p.delisted_at IS NULL ORDER BY p.featured DESC, p.downloads DESC, s.reviewed_at DESC`).map(toPlugin),
    listAll: () => all(`${listedSQL} ORDER BY s.reviewed_at DESC`).map(toPlugin),
    plugin: id => toPlugin(one(`${listedSQL} WHERE p.id = ?`, id)),
    history: id => all(`SELECT version, reviewed_at, author_note FROM submissions WHERE plugin_id = ? AND status = 'approved' ORDER BY id DESC`, id),
    download(id) {
      const row = one(`${listedSQL} WHERE p.id = ? AND p.delisted_at IS NULL`, id)
      if (row) run('UPDATE plugins SET downloads = downloads + 1 WHERE id = ?', id)
      return row?.signed ?? null
    },

    // Authors

    /** Everything the uploader sees before sending: the same checks `submit` enforces. */
    async preview(source, user) {
      const report = await check(source)
      if (!report.plugin) return { ...report, ok: false }
      const { errors, cautions, listed } = assess(report, user)
      return {
        ...report, ok: report.ok && !errors.length, errors: [...report.errors, ...errors], cautions: [...report.cautions, ...cautions],
        risk: riskOf(report), updates: listed?.version ?? null
      }
    },
    async submit(user, source, note = '') {
      if (user.banned_at) throw new StoreError('This account can no longer submit plugins.', '该账号已被停用，无法提交插件')
      const report = await store.preview(source, user)
      if (!report.ok) return { report }
      return transaction(() => {
        // The check above ran outside the transaction, so ownership and version are checked again here.
        const { errors } = assess(report, user)
        if (errors.length) return { report: { ...report, ok: false, errors } }
        const { id, version } = report.plugin
        run(`UPDATE submissions SET status = 'withdrawn', review_note = 'Replaced by a newer upload' WHERE plugin_id = ? AND user_id = ? AND status = 'pending'`, id, user.id)
        if (!isAdmin(user)) {
          const { pending } = one(`SELECT count(*) AS pending FROM submissions WHERE user_id = ? AND status = 'pending'`, user.id)
          if (pending >= MAX_PENDING) throw new StoreError(`You already have ${MAX_PENDING} plugins waiting for review. Please wait until they are reviewed.`, `你已有 ${MAX_PENDING} 个插件在等待审核，请等审核完成后再提交`)
          const { today } = one('SELECT count(*) AS today FROM submissions WHERE user_id = ? AND created_at > ?', user.id, now() - DAY)
          if (today >= MAX_PER_DAY) throw new StoreError('Daily submission limit reached. Please try again tomorrow.', '今天的提交次数已达上限，请明天再试')
        }
        const { lastInsertRowid } = run(
          `INSERT INTO submissions (plugin_id, version, user_id, source, report, risk, cautions, author_note, status, created_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'pending', ?)`,
          id, version, user.id, report.source, JSON.stringify(report), riskOf(report), JSON.stringify(report.cautions), note.slice(0, 1000), now())
        log(user, 'submit', `${id} ${version}`)
        return { report, submission: Number(lastInsertRowid) }
      })
    },
    submissionsBy: user => all('SELECT * FROM submissions WHERE user_id = ? ORDER BY id DESC LIMIT 100', user.id).map(toSubmission),
    withdraw(user, id) {
      const { changes } = run(`UPDATE submissions SET status = 'withdrawn' WHERE id = ? AND user_id = ? AND status = 'pending'`, id, user.id)
      if (!changes) throw new StoreError('This submission is no longer waiting for review.', '这次提交已不再等待审核')
      log(user, 'withdraw', id)
    },
    /** Authors can take their own plugin down; the maintainer can take down any. */
    delist(user, id, reason) {
      const plugin = store.plugin(id)
      if (!plugin || !(isAdmin(user) || plugin.owner_id === user.id)) throw new StoreError('Plugin not found.', '找不到这个插件')
      run('UPDATE plugins SET delisted_at = ?, delist_reason = ?, featured = 0 WHERE id = ?', now(), reason.slice(0, 500) || 'Removed by its author', id)
      log(user, 'delist', id, reason)
    },

    // Review

    pendingCount: () => one(`SELECT count(*) AS n FROM submissions WHERE status = 'pending'`).n,
    queue: () => all(`SELECT s.*, u.login FROM submissions s JOIN users u ON u.id = s.user_id WHERE s.status = 'pending'
      ORDER BY CASE s.risk WHEN 'low' THEN 0 WHEN 'medium' THEN 1 ELSE 2 END, s.id`).map(toSubmission),
    recent: () => all(`SELECT s.*, u.login FROM submissions s JOIN users u ON u.id = s.user_id WHERE s.status IN ('approved', 'changes', 'rejected') ORDER BY s.reviewed_at DESC LIMIT 30`).map(toSubmission),
    submission(id) {
      const found = toSubmission(one('SELECT s.*, u.login, u.created_at AS joined_at, u.banned_at FROM submissions s JOIN users u ON u.id = s.user_id WHERE s.id = ?', id))
      if (!found) return null
      const previous = one(`SELECT version, source FROM submissions WHERE plugin_id = ? AND status = 'approved' AND id < ? ORDER BY id DESC LIMIT 1`, found.plugin_id, id)
      const track = one(`SELECT count(*) FILTER (WHERE status = 'approved') AS approved, count(*) FILTER (WHERE status = 'rejected') AS rejected FROM submissions WHERE user_id = ?`, found.user_id)
      return { ...found, previous, diff: previous ? diffLines(previous.source, found.source) : null, track }
    },
    async approve(admin, id) {
      requireAdmin(admin)
      const found = one(`SELECT * FROM submissions WHERE id = ? AND status = 'pending'`, id)
      if (!found) throw new StoreError('This submission is no longer waiting for review.', '这次提交已不再等待审核')
      const signed = await sign(found.source)
      const result = await check(signed)
      if (result.signature !== 'reviewed' || result.source !== found.source) throw new StoreError('Signing failed: the signed file could not be verified.', '签名失败：签名后的文件未通过校验')
      transaction(() => {
        const { errors } = assess(JSON.parse(found.report), { id: found.user_id })
        if (errors.length) throw new StoreError(errors[0].en, errors[0].zh)
        const { changes } = run(`UPDATE submissions SET status = 'approved', signed = ?, reviewed_at = ?, reviewer_id = ? WHERE id = ? AND status = 'pending'`, signed, now(), admin.id, id)
        if (!changes) throw new StoreError('This submission is no longer waiting for review.', '这次提交已不再等待审核')
        run(`INSERT INTO plugins (id, owner_id, current_id, created_at) VALUES (?, ?, ?, ?)
          ON CONFLICT (id) DO UPDATE SET current_id = excluded.current_id, delisted_at = NULL, delist_reason = NULL`, found.plugin_id, found.user_id, id, now())
        log(admin, 'approve', `${found.plugin_id} ${found.version}`, sha256(signed))
      })
    },
    decline(admin, id, status, note) {
      requireAdmin(admin)
      if (!['changes', 'rejected'].includes(status)) throw new StoreError('Unknown decision.', '未知的审核结果')
      if (!note.trim()) throw new StoreError('Tell the author why.', '请写明原因，作者会看到')
      const { changes } = run(`UPDATE submissions SET status = ?, review_note = ?, reviewed_at = ?, reviewer_id = ? WHERE id = ? AND status = 'pending'`, status, note.trim().slice(0, 2000), now(), admin.id, id)
      if (!changes) throw new StoreError('This submission is no longer waiting for review.', '这次提交已不再等待审核')
      log(admin, status, id, note)
    },
    relist(admin, id) {
      requireAdmin(admin)
      run('UPDATE plugins SET delisted_at = NULL, delist_reason = NULL WHERE id = ?', id)
      log(admin, 'relist', id)
    },
    feature(admin, id, on) {
      requireAdmin(admin)
      run('UPDATE plugins SET featured = ? WHERE id = ?', on ? 1 : 0, id)
      log(admin, on ? 'feature' : 'unfeature', id)
    },
    setBanned(admin, userId, reason) {
      requireAdmin(admin)
      if (userId === adminId) throw new StoreError('You cannot ban yourself.', '不能停用自己的账号')
      transaction(() => {
        run('UPDATE users SET banned_at = ?, ban_reason = ? WHERE id = ?', reason === null ? null : now(), reason, userId)
        if (reason !== null) {
          run(`UPDATE submissions SET status = 'rejected', review_note = 'Account suspended', reviewed_at = ?, reviewer_id = ? WHERE user_id = ? AND status = 'pending'`, now(), admin.id, userId)
          run('DELETE FROM sessions WHERE user_id = ?', userId)
        }
        log(admin, reason === null ? 'unban' : 'ban', userId, reason ?? '')
      })
    },
    auditLog: () => all(`SELECT a.*, u.login FROM audit a LEFT JOIN users u ON u.id = a.actor_id ORDER BY a.id DESC LIMIT 200`)
  }
  return store
}
