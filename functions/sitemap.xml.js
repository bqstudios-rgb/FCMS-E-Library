const SITE = "https://fcms-e-library.pages.dev";
const PAGES = ["/", "/library", "/browse", "/contribute", "/suggest", "/privacy", "/terms", "/takedown"];

export async function onRequestGet({ env }) {
  let courses;
  try {
    ({ results: courses } = await env.DB.prepare(
      "SELECT c.id, MAX(m.published_at) AS updated FROM courses c JOIN materials m ON m.course_id = c.id WHERE c.is_approved = 1 GROUP BY c.id"
    ).all());
  } catch (e) {
    console.error("sitemap failed", e);
    return new Response("Sitemap unavailable", { status: 503 });
  }
  const url = (path, updated) => {
    const day = /^\d{4}-\d{2}-\d{2}/.exec(updated || "");
    return "<url><loc>" + SITE + path + "</loc>" + (day ? "<lastmod>" + day[0] + "</lastmod>" : "") + "</url>";
  };
  const urls = PAGES.map((p) => url(p)).concat(courses.map((c) => url("/course/" + encodeURIComponent(c.id), c.updated)));
  return new Response('<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n' + urls.join("\n") + "\n</urlset>\n",
    { headers: { "Content-Type": "application/xml; charset=utf-8", "Cache-Control": "public, max-age=3600" } });
}
