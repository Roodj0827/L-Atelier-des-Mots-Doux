// Sert app.html avec des balises Open Graph (aperçu WhatsApp/iMessage/Facebook).
// Le contenu de la lettre n'est JAMAIS lu ni affiché ici : l'aperçu reste générique.
const fs = require('fs');
const path = require('path');

const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
let template;

module.exports = (req, res) => {
  try {
    template = template || fs.readFileSync(path.join(process.cwd(), 'app.html'), 'utf8');
    const host = req.headers['x-forwarded-host'] || req.headers.host;
    const base = `https://${host}`;
    const slug = req.query && typeof req.query.slug === 'string' ? req.query.slug : '';
    const isCard = /^[A-Za-z0-9_-]{6,40}$/.test(slug);

    const title = isCard ? 'Une lettre t’attend 💌' : 'L’Atelier des Mots Doux — Lettres romantiques à envoyer';
    const desc = isCard
      ? 'Quelqu’un a pris le temps de t’écrire. Touche le sceau de cire pour ouvrir ta lettre.'
      : 'Écrivez une lettre, choisissez l’enveloppe, le sceau et la musique, puis envoyez un lien qui s’ouvre comme une vraie lettre.';
    const url = isCard ? `${base}/c/${slug}` : `${base}/`;

    const tags = [
      `<meta property="og:type" content="website">`,
      `<meta property="og:site_name" content="L’Atelier des Mots Doux">`,
      `<meta property="og:title" content="${esc(title)}">`,
      `<meta property="og:description" content="${esc(desc)}">`,
      `<meta property="og:url" content="${esc(url)}">`,
      `<meta property="og:image" content="${base}/assets/og.png">`,
      `<meta property="og:image:width" content="1200">`,
      `<meta property="og:image:height" content="630">`,
      `<meta name="twitter:card" content="summary_large_image">`,
      `<meta name="twitter:title" content="${esc(title)}">`,
      `<meta name="twitter:description" content="${esc(desc)}">`,
      `<meta name="twitter:image" content="${base}/assets/og.png">`,
      isCard ? `<meta name="robots" content="noindex, nofollow">` : `<link rel="canonical" href="${esc(url)}">`,
    ].join('\n    ');

    let html = template.replace('<!--OG-->', tags);
    if (isCard) html = html.replace(/<title>.*?<\/title>/, `<title>${esc(title)}</title>`);

    res.setHeader('Content-Type', 'text/html; charset=utf-8');
    res.setHeader('Cache-Control', isCard ? 'public, s-maxage=3600, stale-while-revalidate=86400' : 'public, s-maxage=600, stale-while-revalidate=86400');
    res.status(200).send(html);
  } catch (e) {
    res.status(500).send('Service momentanément indisponible.');
  }
};
