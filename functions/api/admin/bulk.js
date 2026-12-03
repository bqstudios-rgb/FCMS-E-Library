import { json, sameOrigin, getAdmin } from "../../utils/auth.js";
import { STANDARD, MIME, looksRight, cleanName, bufHash } from "../../utils/files.js";
import { storageReady } from "../../utils/storage.js";
import { notifyTelegram } from "../../utils/telegram.js";
import { CATS } from "../../utils/pub.js";
import { publish } from "../../utils/publish.js";

export async function onRequestPost(ctx) {
  const { request, env } = ctx;
  if (!sameOrigin(request)) return json({ error: "Forbidden" }, 403);
  const admin = await getAdmin(ctx);
  if (!admin) return json({ error: "Unauthorized" }, 401);

  // JSON body = the browser has finished a batch: send one Telegram summary
  if ((request.headers.get("content-type") || "").includes("application/json")) {
    const b = await request.json().catch(() => ({}));
    const n = (v) => Math.max(0, parseInt(v, 10) || 0);
    await notifyTelegram(env, "BULK UPLOAD\nAdmin: " + (admin.name || admin.email) + "\nBatch: " + String(b.batch || "").slice(0, 80) + "\nPublished: " + n(b.done) + "\nNot published: " + n(b.failed));
    return json({ ok: true });
  }

  if (!storageReady(env)) return json({ error: "Storage is not available." }, 503);
  if (parseInt(request.headers.get("content-length") || "0", 10) > STANDARD + 200 * 1024) return json({ error: "Over 3 MB. Use single upload and compress it." }, 413);
  let form;
  try { form = await request.formData(); } catch { return json({ error: "Bad request" }, 400); }
  const batch = String(form.get("batch") || "").trim();
  const category = String(form.get("category") || "");
  const file = form.get("file");
  if (batch.length < 2 || batch.length > 80) return json({ error: "Enter a batch name (2 to 80 characters)." }, 400);
  if (!CATS.includes(category)) return json({ error: "Choose a section." }, 400);
  if (!file || typeof file === "string" || !file.size) return json({ error: "Empty or missing file." }, 400);
  if (file.size > STANDARD) return json({ error: "Over 3 MB. Use single upload and compress it." }, 413);
  const course = await env.DB.prepare("SELECT id, level_id, code, title FROM courses WHERE id = ? AND is_approved = 1").bind(String(form.get("course") || "")).first();
  if (!course) return json({ error: "Choose a valid course." }, 400);

  const original = String(file.name);
  const ext = (original.split(".").pop() || "").toLowerCase();
  if (!MIME[ext]) return json({ error: "File type not allowed." }, 400);
  const bytes = await file.arrayBuffer();
  if (!looksRight(ext, new Uint8Array(bytes.slice(0, 1024)))) return json({ error: "Content does not match the file type." }, 400);
  const hash = await bufHash(bytes);
  const dup = await env.DB.prepare("SELECT id FROM submissions WHERE file_hash = ? AND status IN ('pending','approved') LIMIT 1").bind(hash).first();
  if (dup) return json({ error: "Duplicate: already uploaded." }, 409);

  let title = original.replace(/\.[^.]+$/, "").replace(/[_]+/g, " ").trim().slice(0, 120);
  if (title.length < 3) title = (course.code + " " + title).trim();
  try {
    await publish(env, admin.id, { bytes, hash, course, title, ext, mime: MIME[ext], filename: cleanName(original), category, action: "bulk_upload", details: "Batch: " + batch });
  } catch (e) { return json({ error: "Could not save. Retry." }, 500); }
  return json({ ok: true }, 201);
}
