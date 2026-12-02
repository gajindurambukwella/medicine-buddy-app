alter table public.medicines
  add column if not exists dosage_form text not null default 'unspecified'
    check (dosage_form in ('unspecified', 'tablet', 'capsule', 'liquid', 'other')),
  add column if not exists food_instruction text not null default ''
    check (length(food_instruction) <= 200);
