# Lalpur Pariwar - family tree (Supabase + static site)

Static site (index.html + config.js) on Supabase (Postgres + Auth + Storage), hosted on GitHub Pages.

- index.html - the whole app (List / Tree chart / Cards, Hindi/English, birthday banner, family login + master login with approval queue)
- config.js - Supabase URL and PUBLISHABLE key (public by design; data is protected by Row Level Security)
- supabase.sql - running record of every database change (tables, policies, functions)
- seed.sql - initial 66 names
- netlify.toml - only needed if hosted on Netlify

No passwords or secret keys are stored in this repo.
