(function () {
  const $ = (id) => document.getElementById(id);
  let rows = [];
  let settings = null;

  async function send(path, body) {
    const isForm = body instanceof FormData;
    try {
      const r = await fetch(path, { method: "POST", credentials: "same-origin", headers: isForm ? {} : { "Content-Type": "application/json" }, body: isForm ? body : JSON.stringify(body) });
      const d = await r.json().catch(() => ({}));
      return { ok: r.ok && d.ok === true, status: r.status, error: d.error || "Request failed (" + r.status + ")" };
    } catch (e) {
      return { ok: false, status: 0, error: "Network error" };
    }
  }

  async function init() {
    const me = await fetch("/api/admin/me", { credentials: "same-origin" });
    if (!me.ok) { $("signin").hidden = false; return; }
    $("app").hidden = false;
    const data = await (await fetch("/api/public/browse")).json();
    for (const id of ["course", "pcourse"]) {
      const sel = $(id);
      sel.append(new Option("Choose a course", ""));
      data.courses.forEach((c) => sel.append(new Option(c.code + " " + c.title, c.id)));
    }
  }

  async function run(list) {
    $("start").disabled = true;
    $("retry").hidden = true;
    let done = 0;
    for (const row of list) {
      row.li.textContent = row.file.name + ": uploading...";
      if (row.file.size > 3145728) {
        row.state = "skipped";
        row.li.textContent = row.file.name + ": over 3 MB. Use single upload and compress it.";
        continue;
      }
      const fd = new FormData();
      Object.entries(settings).forEach(([k, v]) => fd.append(k, v));
      fd.append("file", row.file);
      const r = await send("/api/admin/bulk", fd);
      if (r.ok) done++;
      // Only network and server errors are worth retrying
      row.state = r.ok ? "done" : (r.status === 0 || r.status >= 500 ? "failed" : "skipped");
      row.li.textContent = row.file.name + ": " + (r.ok ? "published" : r.error);
      if (r.status === 401) break;
    }
    const count = (s) => rows.filter((x) => x.state === s).length;
    $("summary").textContent = count("done") + " of " + rows.length + " published, " + count("skipped") + " skipped, " + count("failed") + " failed.";
    $("retry").hidden = !count("failed");
    $("start").disabled = false;
    await send("/api/admin/bulk", { batch: settings.batch, done, failed: list.length - done });
  }

  $("bulk").addEventListener("submit", (e) => {
    e.preventDefault();
    const picked = [...$("folder").files, ...$("files").files].filter((f) => !f.name.startsWith("."));
    if (!picked.length) { $("summary").textContent = "Choose a folder or some files."; return; }
    settings = { course: $("course").value, category: $("category").value, batch: $("batch").value.trim() };
    $("list").textContent = "";
    rows = picked.map((file) => {
      const li = document.createElement("li");
      li.textContent = file.name + ": waiting";
      $("list").append(li);
      return { file, li, state: "waiting" };
    });
    run(rows);
  });

  $("retry").addEventListener("click", () => run(rows.filter((x) => x.state === "failed")));

  $("paste").addEventListener("submit", async (e) => {
    e.preventDefault();
    $("publish").disabled = true;
    $("pmsg").textContent = "Publishing...";
    const r = await send("/api/admin/paste", { course: $("pcourse").value, title: $("ptitle").value, text: $("ptext").value });
    $("pmsg").textContent = r.ok ? "Published." : r.error;
    if (r.ok) { $("ptitle").value = ""; $("ptext").value = ""; }
    $("publish").disabled = false;
  });

  init();
})();
