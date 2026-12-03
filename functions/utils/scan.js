// Looks for markup that only makes sense as an attempt to run code.
// Plain mentions such as "JavaScript: a history" are allowed.
const BAD = [
  /<\s*\/?\s*(script|iframe|object|embed|applet)\b/i,
  /<[a-z][^<>]*[\s\/"']on[a-z]+\s*=/i,
  /javascript:(?=\S)/i,
  /data:text\/html/i,
  /<\?php/i,
];

export function hasScript(...values) {
  return values.some((v) => {
    const s = String(v || "").replace(/[\u0000​-‍﻿]/g, "");
    return BAD.some((re) => re.test(s));
  });
}

export const BLOCK_ACTION = "script_block";

export async function blockIp(env, ip) {
  if (!ip || ip === "unknown") return;
  const until = new Date(Date.now() + 24 * 60 * 60 * 1000).toISOString();
  await env.DB.prepare("INSERT INTO rate_limits (ip_address, action, attempts, lockout_until) VALUES (?, ?, 1, ?) ON CONFLICT(ip_address, action) DO UPDATE SET attempts = rate_limits.attempts + 1, lockout_until = excluded.lockout_until")
    .bind(ip, BLOCK_ACTION, until).run();
}
