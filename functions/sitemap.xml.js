const SITE = "https://fcms-e-library.pages.dev";
const STATIC = ["/", "/library", "/browse", "/contribute"];

const esc = (s) =>
  s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");

export async function onRequestGet({ request }) {
  let courses = [];
  try {
    const res = await fetch(new URL("/api/public/browse", request.url));
    if (res.ok) courses = (await res.json()).courses || [];
  } catch (e) {}

  const paths = [
    ...STATIC,
    ...courses.map((c) => "/course/" + encodeURIComponent(c.id)),
  ];
  const body = paths
    .map((p) => `  <url><loc>${esc(SITE + p)}</loc></url>`)
    .join("\n");

  return new Response(
    `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n${body}\n</urlset>\n`,
    {
      headers: {
        "Content-Type": "application/xml; charset=utf-8",
        "Cache-Control": "public, max-age=3600",
      },
    }
  );
}
