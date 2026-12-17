begin;

-- Storage maps insufficient_privilege to access denial. Keep the existing guard and locks.
create or replace function kan7_private.guard_prescription_image() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  object_name text;
  draft public.prescription_drafts%rowtype;
begin
  if tg_op = 'UPDATE' and
     (old.bucket_id = 'prescription-images-v1' or new.bucket_id = 'prescription-images-v1') and
     (old.bucket_id, old.name) is distinct from (new.bucket_id, new.name) then
    raise sqlstate 'PT409' using message = 'Prescription images cannot be moved';
  end if;

  if tg_op = 'DELETE' then
    if old.bucket_id is distinct from 'prescription-images-v1' then return old; end if;
    object_name := old.name;
  else
    if new.bucket_id is distinct from 'prescription-images-v1' then return new; end if;
    object_name := new.name;
  end if;

  select * into draft from public.prescription_drafts where image_path = object_name for update;
  if draft.status = 'confirmed' then
    raise insufficient_privilege using message = 'Confirmed prescription images are immutable';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  if draft.id is null or draft.patient_id <> draft.uploader_id then
    raise sqlstate 'PT404' using message = 'Open draft not found';
  end if;
  return new;
end;
$$;

commit;
