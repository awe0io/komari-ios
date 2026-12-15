// Komari App 扫码绑定
//
// 后台页面向插件要一个一次性的绑定码（5 分钟有效），做成二维码；
// App 扫码后带着绑定码来领取：插件给这台手机新建一个面板登录会话，返回会话令牌。
// 之后 App 就像账号密码登录后一样用这个会话访问面板。面板的密码和 API Key 都不经过这里。
//
// 每台手机一个会话（登录方式记为“Komari App”），在绑定页面或面板的会话管理里都能单独解绑。

const server = require("server");
const crypto = require("node:crypto");

const PREFIX = "/api/komari-app";
const LOGIN_METHOD = "Komari App";
const CODE_TTL_MS = 5 * 60 * 1000;
/// 领取成功后绑定码再留 2 分钟，让后台页面看到“已绑定”
const CLAIMED_KEEP_MS = 2 * 60 * 1000;
const MAX_PENDING = 20;
/// 同一个 IP 每分钟最多 10 次错误的领取，防止乱试。按 IP 算：别人乱试不会把管理员自己锁在外面
const MAX_FAILED_PER_IP = 10;
/// 所有 IP 加起来的兜底上限（绑定码 24 字节随机数，猜不中，这只是挡住刷接口）
const MAX_FAILED_PER_MINUTE = 300;

/**
 * 绑定码 → { id, userUUID, expires, state, claimed: { device, at } | null }
 * state：pending 等扫码 → claiming 正在写库 → claimed 已绑定（写库失败退回 pending）。
 * id 是给后台页面轮询用的另一个随机数：轮询地址里不放能兑换的绑定码，免得进访问日志。
 */
const pending = new Map();
/** IP → 最近一分钟里失败的时间 */
let failedClaims = new Map();

function load() {
  server.route("GET", PREFIX + "/info", handle(info));
  server.route("POST", PREFIX + "/pair", handle(adminOnly(createPair)));
  server.route("GET", PREFIX + "/pair", handle(adminOnly(pairStatus)));
  server.route("POST", PREFIX + "/pair/cancel", handle(adminOnly(cancelPair)));
  server.route("POST", PREFIX + "/claim", handle(claim));
  server.route("GET", PREFIX + "/devices", handle(adminOnly(listDevices)));
  server.route("POST", PREFIX + "/devices/revoke", handle(adminOnly(revokeDevice)));
}

function unload() {
  pending.clear();
  failedClaims = new Map();
}

// MARK: - 路由

/** 公开：App 用来确认插件装好了。 */
async function info() {
  return { plugin: "komari-app", version: 1 };
}

async function createPair(req) {
  // 点“换一个”时带上旧的轮询 ID，旧二维码立刻作废
  const replace = String(jsonBody(req).replace || "");
  if (replace) dropPending(replace, userUUID(req));
  cleanPending();
  if (pending.size >= MAX_PENDING) {
    throw failure(429, "too_many_codes", "绑定码太多了，稍后再试");
  }
  const code = crypto.randomBytes(24).toString("base64url");
  const id = crypto.randomBytes(16).toString("base64url");
  const expires = Date.now() + CODE_TTL_MS;
  pending.set(code, { id, userUUID: userUUID(req), expires, state: "pending", claimed: null });
  return {
    code,
    id,
    expires_at: new Date(expires).toISOString(),
    ttl_seconds: Math.round(CODE_TTL_MS / 1000),
    sitename: await sitename(),
  };
}

async function pairStatus(req) {
  const id = String((req.query && req.query.id) || "");
  const found = findPending(id, userUUID(req));
  const entry = found && found[1];
  if (!entry) return { status: "expired" };
  if (entry.state === "claimed") return { status: "claimed", device: entry.claimed.device };
  if (entry.expires < Date.now()) return { status: "expired" };
  // 正在写库：后台页面接着等，写成功才算绑定
  if (entry.state === "claiming") return { status: "claiming", expires_at: new Date(entry.expires).toISOString() };
  return { status: "pending", expires_at: new Date(entry.expires).toISOString() };
}

/** 后台页面换码或关掉时作废旧码。已绑定的不受影响。 */
async function cancelPair(req) {
  dropPending(String(jsonBody(req).id || ""), userUUID(req));
  return {};
}

async function claim(req) {
  const ip = remoteIP(req);
  rateLimit(ip);
  const body = jsonBody(req);
  const code = String(body.code || "");
  const entry = pending.get(code);
  if (!entry || entry.expires < Date.now()) {
    recordFailure(ip);
    throw failure(404, "invalid_code", "二维码已失效，请在面板后台刷新后重新扫码");
  }
  if (entry.state !== "pending") {
    recordFailure(ip);
    throw failure(409, "already_claimed", "这个二维码已经用过了，请在面板后台刷新后重新扫码");
  }
  const device = cleanDevice(body.device);
  // 先占住，避免同一个码被同时领取两次；写库成功才算绑定，失败时放回去，二维码还能再扫
  entry.state = "claiming";

  const token = crypto.randomBytes(32).toString("hex");
  const days = await sessionDays();
  const now = new Date();
  const expires = new Date(now.getTime() + days * 86400 * 1000);
  try {
    await server.call("admin:dbExec", {
      database: "main",
      sql:
        "INSERT INTO sessions (uuid, session, user_agent, ip, login_method, latest_online, latest_user_agent, latest_ip, expires, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
      args: [
        entry.userUUID,
        token,
        "Komari App (" + device + ")",
        ip,
        LOGIN_METHOD,
        now.toISOString(),
        "",
        "",
        expires.toISOString(),
        now.toISOString(),
      ],
    });
  } catch (error) {
    entry.state = "pending";
    throw error;
  }
  entry.state = "claimed";
  entry.claimed = { device, at: Date.now() };
  entry.expires = Date.now() + CLAIMED_KEEP_MS;
  notifyBound(device, ip);
  return {
    session_token: token,
    expires_at: expires.toISOString(),
    sitename: await sitename(),
  };
}

async function listDevices(req) {
  const rows = await query(
    "SELECT session, user_agent, ip, latest_online, latest_ip, expires, created_at FROM sessions WHERE login_method = ? AND uuid = ? ORDER BY created_at DESC",
    [LOGIN_METHOD, userUUID(req)],
    1000,
  );
  const now = Date.now();
  const devices = rows
    .map((row) => ({
      id: deviceID(String(row[0])),
      name: deviceName(String(row[1] || "")),
      ip: String(row[4] || row[2] || ""),
      last_seen: dateString(row[3]) || dateString(row[6]),
      expires_at: dateString(row[5]),
      created_at: dateString(row[6]),
    }))
    .filter((device) => !device.expires_at || Date.parse(device.expires_at) > now);
  return { devices };
}

async function revokeDevice(req) {
  const id = String(jsonBody(req).id || "");
  if (!id) throw failure(400, "invalid_request", "缺少设备");
  // 新的在前、查到上限（列表页最多显示 1000 台），过期没清掉的旧记录再多也挤不掉现在的设备
  const rows = await query(
    "SELECT session, expires FROM sessions WHERE login_method = ? AND uuid = ? ORDER BY created_at DESC",
    [LOGIN_METHOD, userUUID(req)],
    10000,
  );
  const now = Date.now();
  const match = rows.find((row) => {
    if (deviceID(String(row[0])) !== id) return false;
    const expires = dateString(row[1]);
    return !expires || Date.parse(expires) > now;
  });
  if (!match) throw failure(404, "not_found", "这台设备已经解绑了");
  await server.call("admin:deleteSession", { session: String(match[0]) });
  return {};
}

// MARK: - 工具

function handle(fn) {
  return async (req, res) => {
    res.setHeader("Content-Type", "application/json; charset=utf-8");
    res.setHeader("Cache-Control", "no-store");
    try {
      const result = await fn(req);
      res.statusCode = 200;
      res.end(JSON.stringify(Object.assign({ ok: true }, result)));
    } catch (error) {
      const status = (error && error.status) || 500;
      if (status >= 500) console.error("[komari-app]", error && error.message ? error.message : error);
      res.statusCode = status;
      res.end(
        JSON.stringify({
          ok: false,
          code: (error && error.code) || "internal_error",
          message: (error && error.publicMessage) || "插件出错了，请查看插件日志",
        }),
      );
    }
  };
}

function adminOnly(fn) {
  return async (req) => {
    const principal = (req.context && req.context.principal) || {};
    const roles = Array.isArray(principal.roles) ? principal.roles : [];
    const isAdmin = req.context && (req.context.role === "admin" || roles.indexOf("admin") >= 0);
    if (principal.type !== "user" || !principal.user_uuid || !isAdmin) {
      throw failure(401, "authentication_required", "请先登录面板后台");
    }
    return fn(req);
  };
}

function userUUID(req) {
  return String(req.context.principal.user_uuid);
}

function remoteIP(req) {
  return String((req && req.context && req.context.remote_ip) || "").trim();
}

function failure(status, code, message) {
  const error = new Error(code);
  error.status = status;
  error.code = code;
  error.publicMessage = message;
  return error;
}

function jsonBody(req) {
  try {
    const value = JSON.parse(req.body || "{}");
    return value && typeof value === "object" ? value : {};
  } catch (_) {
    throw failure(400, "invalid_request", "请求格式不对");
  }
}

function rateLimit(ip) {
  const minuteAgo = Date.now() - 60 * 1000;
  let total = 0;
  for (const [key, times] of failedClaims) {
    const recent = times.filter((time) => time > minuteAgo);
    if (recent.length) failedClaims.set(key, recent);
    else failedClaims.delete(key);
    total += recent.length;
  }
  // 拿不到 IP（代理没传）时不按 IP 算：大家落进同一个空 IP 的桶，乱试 10 次就把所有人锁住；只靠总上限兜底
  const mine = (ip && failedClaims.get(ip)) || [];
  if (mine.length >= MAX_FAILED_PER_IP || total >= MAX_FAILED_PER_MINUTE) {
    throw failure(429, "rate_limited", "尝试太频繁，请一分钟后再试");
  }
}

function recordFailure(ip) {
  const times = failedClaims.get(ip) || [];
  times.push(Date.now());
  failedClaims.set(ip, times);
}

function findPending(id, owner) {
  if (!id) return null;
  for (const item of pending) {
    if (item[1].id === id && item[1].userUUID === owner) return item;
  }
  return null;
}

/** 作废还没用掉的码；正在写库或已绑定的留着。 */
function dropPending(id, owner) {
  const found = findPending(id, owner);
  if (found && found[1].state === "pending") pending.delete(found[0]);
}

function cleanPending() {
  const now = Date.now();
  for (const [code, entry] of pending) {
    if (entry.expires < now) pending.delete(code);
  }
}

/** 设备名只留可见字符，最长 60 个字。 */
function cleanDevice(value) {
  const text = String(value || "")
    .replace(/[\u0000-\u001f\u007f()]/g, " ")
    .replace(/\s+/g, " ")
    .trim();
  return Array.from(text || "iPhone").slice(0, 60).join("");
}

function deviceName(userAgent) {
  const match = /^Komari App \((.*)\)$/.exec(userAgent);
  return match ? match[1] : userAgent || "未知设备";
}

/** 给前端用的设备 ID：会话令牌的哈希，不暴露令牌本身。 */
function deviceID(token) {
  return crypto.createHash("sha256").update(token).digest("hex").slice(0, 24);
}

/**
 * 数据库里的时间转成 ISO 字符串，认不出就返回空。
 * 能认：RFC 3339（面板接口的格式）、SQLite 里“2026-12-15 10:00:00.123+00:00”、
 * Go 默认的“2026-12-15 10:00:00 +0000 UTC”。没写时区的按 UTC，不按服务器本地时区。
 */
function dateString(value) {
  if (!value) return "";
  const match = /^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?\s*(Z|[+-]\d{2}:?\d{2})?(?:\s+[A-Za-z]{1,6})?$/i.exec(
    String(value).trim(),
  );
  if (!match) return "";
  const ms = match[7] ? Number((match[7] + "00").slice(0, 3)) : 0;
  let time = Date.UTC(+match[1], +match[2] - 1, +match[3], +match[4], +match[5], +match[6], ms);
  const zone = match[8];
  if (zone && zone.toUpperCase() !== "Z") {
    const digits = zone.slice(1).replace(":", "");
    const offset = Number(digits.slice(0, 2)) * 60 + Number(digits.slice(2, 4));
    time -= (zone[0] === "-" ? -1 : 1) * offset * 60 * 1000;
  }
  if (!isFinite(time) || time <= 0) return "";
  return new Date(time).toISOString();
}

/**
 * 查库，每行按 SELECT 里的列顺序返回数组。
 * 面板返回的是数组行；万一是对象行，按 columns 的列名取，不靠 Object.values 的键序（Go 的 map 按字母序）。
 */
async function query(sql, args, limit) {
  const result = await server.call("admin:dbQuery", { database: "main", sql, args, limit });
  const columns = result && Array.isArray(result.columns) ? result.columns.map(String) : [];
  const wanted = selectedColumns(sql);
  return (result && Array.isArray(result.rows) ? result.rows : []).map((row) => {
    if (Array.isArray(row)) return row;
    const record = row || {};
    const names = wanted.length ? wanted : columns;
    return names.map((name) => record[name]);
  });
}

/** “SELECT a, b FROM …”里的列名。 */
function selectedColumns(sql) {
  const match = /^\s*SELECT\s+(.+?)\s+FROM\s/i.exec(sql);
  if (!match) return [];
  return match[1].split(",").map((name) => name.trim()).filter((name) => /^[A-Za-z_][A-Za-z0-9_]*$/.test(name));
}

async function settings() {
  try {
    return (await server.call("admin:getSettings")) || {};
  } catch (_) {
    return {};
  }
}

async function sitename() {
  return String((await settings()).sitename || "Komari");
}

async function sessionDays() {
  let days = 365;
  try {
    const config = (await server.getConfig()) || {};
    const value = Number(config.session_days);
    if (isFinite(value) && value >= 1) days = Math.min(Math.round(value), 3650);
  } catch (_) {}
  return days;
}

/** 面板开了登录通知时，绑定也发一条。 */
function notifyBound(device, ip) {
  settings()
    .then((current) => {
      if (current.login_notification !== true) return;
      return server.call("admin:sendNotification", {
        event: {
          event: "Login",
          time: new Date().toISOString(),
          message: "Komari App 扫码绑定：" + device + (ip ? "\n" + ip : ""),
          emoji: "📱",
        },
      });
    })
    .catch(() => {});
}
