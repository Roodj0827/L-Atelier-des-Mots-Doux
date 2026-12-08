-- ============================================================================
-- L'ATELIER DES MOTS DOUX — Schéma Supabase v2 (sécurisé, idempotent)
-- À coller dans Supabase > SQL Editor > Run. Peut être relancé sans risque.
-- Principe : la table `cards` n'est plus accessible directement depuis le
-- navigateur. Tout passe par des fonctions qui vérifient mot de passe, date
-- d'ouverture, expiration et jeton de gestion.
-- ============================================================================

create extension if not exists pgcrypto with schema extensions;

-- 1. Table principale ---------------------------------------------------------
create table if not exists public.cards (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  slug TEXT UNIQUE NOT NULL,
  template_id TEXT DEFAULT 'eternal-love',
  recipient TEXT NOT NULL,
  sender TEXT NOT NULL,
  occasion TEXT NOT NULL,
  font TEXT NOT NULL,
  message TEXT NOT NULL,
  env_color TEXT NOT NULL,
  env_flap_color TEXT NOT NULL,
  paper_class TEXT NOT NULL,
  seal_color TEXT NOT NULL,
  seal_icon TEXT NOT NULL,
  music_type TEXT NOT NULL,
  custom_audio_url TEXT,
  sfx_enabled BOOLEAN DEFAULT true,
  fade_in_enabled BOOLEAN DEFAULT true,
  particles JSONB DEFAULT '["🌹","❤️","✨","🌸"]'::jsonb,
  views_count INTEGER DEFAULT 0,
  opened_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ DEFAULT now()
);

alter table public.cards
  add column if not exists edit_token_hash text,
  add column if not exists password_hash   text,
  add column if not exists unlock_at       timestamptz,
  add column if not exists expires_at      timestamptz,
  add column if not exists pw_fail         int not null default 0,
  add column if not exists pw_fail_at      timestamptz;

create index if not exists cards_expires_idx on public.cards (expires_at);

-- Journal anti-abus (limite de créations par adresse IP, stockée hachée)
create table if not exists public.card_rate (
  ip_hash text not null,
  created_at timestamptz not null default now()
);
create index if not exists card_rate_idx on public.card_rate (ip_hash, created_at);

-- 2. Sécurité : plus aucun accès direct depuis le navigateur -------------------
drop policy if exists "Lecture publique par lien"          on public.cards;
drop policy if exists "Création de carte autorisée"        on public.cards;
drop policy if exists "Mise à jour compteur ouverture"     on public.cards;
alter table public.cards     enable row level security;
alter table public.card_rate enable row level security;
revoke all on public.cards     from anon, authenticated;
revoke all on public.card_rate from anon, authenticated;
-- (aucune policy = tout est refusé pour anon ; seules les fonctions ci-dessous
--  s'exécutent avec des droits élevés et appliquent les règles)

-- 3. Fonctions ----------------------------------------------------------------

-- Création d'une carte : valide tout, génère un slug aléatoire (72 bits)
-- et un jeton de gestion secret (renvoyé une seule fois).
create or replace function public.create_card(p jsonb)
returns jsonb
language plpgsql security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_slug text; v_token text; v_ip text; v_hdr text;
  v_recipient text := btrim(coalesce(p->>'recipient',''));
  v_sender    text := btrim(coalesce(p->>'sender',''));
  v_message   text := btrim(coalesce(p->>'message',''));
  v_occasion  text := btrim(coalesce(p->>'occasion',''));
  v_audio     text := nullif(p->>'custom_audio_url','');
  v_pw        text := nullif(p->>'password','');
  v_unlock    timestamptz := nullif(p->>'unlock_at','')::timestamptz;
  v_days      int := nullif(p->>'expires_days','')::int;
  v_parts     jsonb := coalesce(p->'particles','[]'::jsonb);
begin
  -- Anti-abus : 15 créations / heure / IP
  v_hdr := nullif(current_setting('request.headers', true), '');
  v_ip  := encode(digest(coalesce(split_part(coalesce((v_hdr::json)->>'x-forwarded-for',''), ',', 1), '?'), 'sha256'), 'hex');
  delete from card_rate where created_at < now() - interval '2 days';
  if (select count(*) from card_rate where ip_hash = v_ip and created_at > now() - interval '1 hour') >= 15 then
    raise exception 'rate_limited';
  end if;

  -- Validation stricte des champs
  if char_length(v_recipient) not between 1 and 60  then raise exception 'invalid_recipient'; end if;
  if char_length(v_sender)    not between 1 and 60  then raise exception 'invalid_sender';    end if;
  if char_length(v_message)   not between 1 and 5000 then raise exception 'invalid_message';  end if;
  if char_length(v_occasion)  not between 1 and 40  then raise exception 'invalid_occasion';  end if;
  if coalesce(p->>'font','') not in ('font-poetic','font-script','font-serif-elegant') then raise exception 'invalid_font'; end if;
  if coalesce(p->>'paper_class','') not in ('paper-rose','paper-parchemin','paper-ivoire','paper-nuit','paper-jardin') then raise exception 'invalid_paper'; end if;
  if coalesce(p->>'seal_icon','') not in ('fa-heart','fa-infinity','fa-star') then raise exception 'invalid_icon'; end if;
  if coalesce(p->>'music_type','') not in ('musicbox','piano','harp','custom') then raise exception 'invalid_music'; end if;
  if coalesce(p->>'env_color','')      !~ '^#[0-9a-fA-F]{6}$' then raise exception 'invalid_color'; end if;
  if coalesce(p->>'env_flap_color','') !~ '^#[0-9a-fA-F]{6}$' then raise exception 'invalid_color'; end if;
  if coalesce(p->>'seal_color','')     !~ '^#[0-9a-fA-F]{6}$' then raise exception 'invalid_color'; end if;
  if char_length(coalesce(p->>'template_id','')) > 40 then raise exception 'invalid_template'; end if;
  if v_audio is not null and v_audio not like 'https://tmivbeatuetzgfjzekpk.supabase.co/storage/v1/object/public/card-audio/%' then
    raise exception 'invalid_audio';
  end if;
  if jsonb_typeof(v_parts) <> 'array' or jsonb_array_length(v_parts) > 8 then raise exception 'invalid_particles'; end if;
  if exists (select 1 from jsonb_array_elements(v_parts) e where jsonb_typeof(e) <> 'string' or char_length(e #>> '{}') > 8) then
    raise exception 'invalid_particles';
  end if;
  if v_pw is not null and char_length(v_pw) > 64 then raise exception 'invalid_password'; end if;
  if v_days is not null and v_days not between 1 and 730 then raise exception 'invalid_expiry'; end if;

  loop
    v_slug := translate(encode(gen_random_bytes(9), 'base64'), '+/', '-_');
    exit when not exists (select 1 from cards where slug = v_slug);
  end loop;
  v_token := encode(gen_random_bytes(24), 'hex');

  insert into cards (slug, template_id, recipient, sender, occasion, font, message,
                     env_color, env_flap_color, paper_class, seal_color, seal_icon,
                     music_type, custom_audio_url, sfx_enabled, fade_in_enabled, particles,
                     edit_token_hash, password_hash, unlock_at, expires_at)
  values (v_slug, coalesce(p->>'template_id','eternal-love'), v_recipient, v_sender, v_occasion,
          p->>'font', v_message, p->>'env_color', p->>'env_flap_color', p->>'paper_class',
          p->>'seal_color', p->>'seal_icon', p->>'music_type', v_audio,
          coalesce((p->>'sfx_enabled')::boolean, true), coalesce((p->>'fade_in_enabled')::boolean, true),
          v_parts,
          encode(digest(v_token, 'sha256'), 'hex'),
          case when v_pw is null then null else crypt(v_pw, gen_salt('bf')) end,
          v_unlock,
          case when v_days is null then null else now() + make_interval(days => v_days) end);

  insert into card_rate (ip_hash) values (v_ip);
  return jsonb_build_object('slug', v_slug, 'edit_token', v_token);
end $$;

-- Lecture par le destinataire : applique mot de passe, date et expiration.
create or replace function public.get_card(p_slug text, p_password text default null)
returns jsonb
language plpgsql security definer
set search_path = public, extensions, pg_temp
as $$
declare c cards;
begin
  select * into c from cards where slug = p_slug;
  if not found then return jsonb_build_object('status','not_found'); end if;
  if c.expires_at is not null and c.expires_at < now() then return jsonb_build_object('status','expired'); end if;
  if c.unlock_at  is not null and c.unlock_at  > now() then return jsonb_build_object('status','locked','unlock_at', c.unlock_at); end if;

  if c.password_hash is not null then
    if c.pw_fail >= 8 and c.pw_fail_at > now() - interval '15 minutes' then
      return jsonb_build_object('status','too_many');
    end if;
    if p_password is null or p_password = '' then return jsonb_build_object('status','password_required'); end if;
    if crypt(p_password, c.password_hash) <> c.password_hash then
      update cards set pw_fail = case when pw_fail_at > now() - interval '15 minutes' then pw_fail + 1 else 1 end,
                       pw_fail_at = now() where id = c.id;
      return jsonb_build_object('status','wrong_password');
    end if;
  end if;

  return jsonb_build_object('status','ok','card', jsonb_build_object(
    'template_id', c.template_id, 'recipient', c.recipient, 'sender', c.sender, 'occasion', c.occasion,
    'font', c.font, 'message', c.message, 'env_color', c.env_color, 'env_flap_color', c.env_flap_color,
    'paper_class', c.paper_class, 'seal_color', c.seal_color, 'seal_icon', c.seal_icon,
    'music_type', c.music_type, 'custom_audio_url', c.custom_audio_url,
    'sfx_enabled', c.sfx_enabled, 'fade_in_enabled', c.fade_in_enabled, 'particles', c.particles));
end $$;

-- Compteur atomique : appelé quand l'enveloppe est réellement ouverte.
create or replace function public.register_open(p_slug text)
returns void
language sql security definer
set search_path = public, pg_temp
as $$
  update cards set views_count = views_count + 1, opened_at = coalesce(opened_at, now())
  where slug = p_slug
    and (expires_at is null or expires_at > now())
    and (unlock_at  is null or unlock_at  <= now());
$$;

-- Statistiques pour l'expéditeur (jeton de gestion requis).
create or replace function public.get_card_stats(p_slug text, p_token text)
returns jsonb
language sql security definer
set search_path = public, extensions, pg_temp
as $$
  select jsonb_build_object('views_count', views_count, 'opened_at', opened_at, 'created_at', created_at,
                            'expires_at', expires_at, 'unlock_at', unlock_at, 'has_password', password_hash is not null)
  from cards
  where slug = p_slug and edit_token_hash = encode(digest(coalesce(p_token,''), 'sha256'), 'hex');
$$;

-- Suppression par l'expéditeur (jeton de gestion requis).
create or replace function public.delete_card(p_slug text, p_token text)
returns boolean
language plpgsql security definer
set search_path = public, extensions, pg_temp
as $$
declare n int;
begin
  delete from cards where slug = p_slug and edit_token_hash = encode(digest(coalesce(p_token,''), 'sha256'), 'hex');
  get diagnostics n = row_count;
  return n > 0;
end $$;

-- Nettoyage des cartes expirées depuis plus de 30 jours.
create or replace function public.purge_expired_cards()
returns int
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare n int;
begin
  delete from cards where expires_at is not null and expires_at < now() - interval '30 days';
  get diagnostics n = row_count;
  return n;
end $$;

-- Droits : seules ces 5 fonctions sont appelables depuis le site.
revoke execute on function public.create_card(jsonb)         from public, anon, authenticated;
revoke execute on function public.get_card(text, text)       from public, anon, authenticated;
revoke execute on function public.register_open(text)        from public, anon, authenticated;
revoke execute on function public.get_card_stats(text, text) from public, anon, authenticated;
revoke execute on function public.delete_card(text, text)    from public, anon, authenticated;
revoke execute on function public.purge_expired_cards()      from public, anon, authenticated;
grant  execute on function public.create_card(jsonb)            to anon, authenticated;
grant  execute on function public.get_card(text, text)          to anon, authenticated;
grant  execute on function public.register_open(text)           to anon, authenticated;
grant  execute on function public.get_card_stats(text, text)    to anon, authenticated;
grant  execute on function public.delete_card(text, text)       to anon, authenticated;

-- Optionnel (Database > Extensions > pg_cron) : purge quotidienne.
-- select cron.schedule('purge-cards', '17 3 * * *', $$select public.purge_expired_cards()$$);

-- 4. Stockage des musiques : 5 Mo max, audio uniquement, noms UUID ------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('card-audio', 'card-audio', true, 5242880,
        array['audio/mpeg','audio/mp3','audio/mp4','audio/aac','audio/x-aac','audio/m4a','audio/x-m4a',
              'audio/wav','audio/x-wav','audio/ogg','audio/webm','audio/opus'])
on conflict (id) do update
  set public = true, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "Upload audio public"  on storage.objects;
drop policy if exists "Lecture audio public" on storage.objects;  -- empêche de lister tous les fichiers
drop policy if exists "Upload audio limité"  on storage.objects;
create policy "Upload audio limité" on storage.objects
  for insert to anon, authenticated
  with check (bucket_id = 'card-audio'
              and name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.[a-z0-9]{2,5}$');
-- Les fichiers restent lisibles via leur URL publique (bucket public), sans listing.
