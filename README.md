# L'Atelier des Mots Doux — déploiement

## 1. Supabase (une seule fois)
1. Ouvrez votre projet → **SQL Editor** → collez tout `supabase-schema.sql` → **Run**.
   Le script est relançable sans risque et remplace les anciennes règles trop ouvertes.
2. La clé `sb_publishable_…` est déjà dans `app.html` (elle est publique par conception).
   Ne mettez JAMAIS la clé `sb_secret_…` dans le site.
3. Optionnel : *Database → Extensions → pg_cron*, puis décommentez la ligne `cron.schedule` du SQL.

## 2. Vercel
1. Importez ce dossier (GitHub ou glisser-déposer). Aucun build n'est nécessaire.
2. Vérifiez : `https://votre-site/` s'affiche, créez une lettre, ouvrez le lien `/c/xxxx` en navigation privée.
3. Test de l'aperçu : collez le lien dans WhatsApp — l'enveloppe doit apparaître.

## 3. À compléter
- `mentions.html` : votre nom/pseudo et votre e-mail (zones en pointillés).

## Structure
| Fichier | Rôle |
|---|---|
| `app.html` | L'application (éditeur + lecture destinataire) |
| `api/c.js` | Ajoute l'aperçu de lien (Open Graph) sans jamais lire la lettre |
| `assets/styles.css` | Tailwind compilé (plus de CDN) |
| `vercel.json` | Routes `/c/:slug`, en-têtes de sécurité, CSP |
| `supabase-schema.sql` | Table fermée + fonctions sécurisées + stockage limité |

## Modifier le design
`assets/styles.css` est généré par Tailwind 3.4 : après avoir changé des classes dans `app.html`, relancez
`npx tailwindcss@3.4.17 -i in.css -o assets/styles.css --minify` (avec `@tailwind base; @tailwind components; @tailwind utilities;` dans `in.css` et `content: ['./app.html']` dans la config).
