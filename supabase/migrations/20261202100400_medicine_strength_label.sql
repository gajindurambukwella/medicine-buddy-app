alter table public.medicines
  add column if not exists strength_label text not null default ''
    check (length(trim(strength_label)) <= 80);
