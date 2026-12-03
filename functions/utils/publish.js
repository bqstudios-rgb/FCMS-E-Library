import { sha256Hex } from "./crypto.js";
import { newTicket } from "./files.js";
import { putFile, deleteFile } from "./storage.js";

// Admin content skips review: submissions + materials + search_index + activity_log in one batch
export async function publish(env, adminId, o) {
  const id = crypto.randomUUID();
  const mid = crypto.randomUUID();
  const stored = await putFile(env, "sub/" + id, o.bytes, o.mime, o.course.level_id);
  for (let i = 0; i < 5; i++) {
    const ticket = newTicket("Admin");
    try {
      await env.DB.batch([
        env.DB.prepare("INSERT INTO submissions (id, ticket_number, secret_hash, contributor_name, course_id, title, type, original_filename, mime_type, size_bytes, file_hash, duplicate_warning, status, r2_original_key, category) VALUES (?,?,?,'Admin',?,?,?,?,?,?,?,0,'approved',?,?)")
          .bind(id, ticket, await sha256Hex(ticket + ":"), o.course.id, o.title, o.ext, o.filename, o.mime, o.bytes.byteLength, o.hash, stored, o.category),
        env.DB.prepare("INSERT INTO materials (id, submission_id, course_id, contributor_name, title, type, size_bytes, r2_object_key, category) VALUES (?,?,?,'Admin',?,?,?,?,?)")
          .bind(mid, id, o.course.id, o.title, o.ext, o.bytes.byteLength, stored, o.category),
        env.DB.prepare("INSERT INTO search_index (title, course_code, course_title, contributor_name, material_id) VALUES (?,?,?,'Admin',?)")
          .bind(o.title, o.course.code, o.course.title, mid),
        env.DB.prepare("INSERT INTO activity_log (id, admin_id, action, target_type, target_id, details) VALUES (?,?,?,'material',?,?)")
          .bind(crypto.randomUUID(), adminId, o.action, mid, o.details),
      ]);
      return mid;
    } catch (e) { console.error("publish failed", e); }
  }
  try { await deleteFile(env, stored); } catch (e) {}
  throw new Error("could not save");
}
