-- Apply once to an existing Supabase project to enable name-based QR check-in.
-- Anyone with the QR link can submit a roster name; use this only with monitor supervision.
create or replace function public.check_in_to_class_by_name(
  p_session_id uuid,
  p_class_date date,
  p_full_name text,
  p_latitude double precision,
  p_longitude double precision
)
returns public.attendance
language plpgsql security definer set search_path = public
as $$
declare
  v_student public.students%rowtype;
  v_student_count integer;
  v_class public.class_sessions%rowtype;
  v_local_now timestamp;
  v_status public.attendance_status;
  v_result public.attendance%rowtype;
  v_distance_m double precision;
begin
  if p_session_id is null or p_class_date is null then
    raise exception 'Choose a class session to check in.';
  end if;
  if p_full_name is null or length(trim(p_full_name)) < 2 or length(trim(p_full_name)) > 120 then
    raise exception 'Enter your full name as it appears in the class roster.';
  end if;
  if p_latitude is null or p_latitude not between -90 and 90
    or p_longitude is null or p_longitude not between -180 and 180 then
    raise exception 'A valid device location is required to check in.';
  end if;

  v_distance_m := 2 * 6371000 * asin(sqrt(least(1.0,
    power(sin((radians(p_latitude) - radians(11.5703975)) / 2), 2)
    + cos(radians(11.5703975)) * cos(radians(p_latitude))
    * power(sin((radians(p_longitude) - radians(104.8980857)) / 2), 2)
  )));
  if v_distance_m > 800 then
    raise exception 'You must be within 800 metres of the campus to check in. Your location is about % metres away.', round(v_distance_m)::integer;
  end if;
  if (now() at time zone 'Asia/Phnom_Penh')::date <> p_class_date then
    raise exception 'Check-in is only available for today’s classes.';
  end if;

  select count(*) into v_student_count
  from public.students
  where lower(trim(full_name)) = lower(trim(p_full_name));
  if v_student_count = 0 then raise exception 'Name not found. Enter your full name as it appears in the class roster.'; end if;
  if v_student_count > 1 then raise exception 'More than one student has this name. Ask a Monitor to record your attendance.'; end if;
  select * into v_student from public.students
  where lower(trim(full_name)) = lower(trim(p_full_name));

  select * into v_class from public.class_sessions where id = p_session_id;
  if not found then raise exception 'Class session not found.'; end if;
  if v_class.is_extra then
    if v_class.class_date <> p_class_date then raise exception 'This class is not scheduled for today.'; end if;
  elsif v_class.day_of_week <> extract(isodow from p_class_date)::smallint then
    raise exception 'This class is not scheduled for today.';
  end if;

  v_local_now := now() at time zone 'Asia/Phnom_Penh';
  if v_local_now::time < v_class.start_time - interval '15 minutes' then raise exception 'Check-in is not open yet.'; end if;
  if v_local_now::time > v_class.end_time + interval '30 minutes' then raise exception 'The check-in window for this class has closed.'; end if;
  v_status := case
    when v_local_now::time > v_class.start_time + interval '30 minutes'
      then 'Late'::public.attendance_status
    else 'Present'::public.attendance_status
  end;

  insert into public.attendance(
    class_date, session_id, student_id, full_name, status,
    check_in_latitude, check_in_longitude, check_in_distance_m
  )
  values (
    p_class_date, p_session_id, v_student.student_id, v_student.full_name, v_status,
    p_latitude, p_longitude, round(v_distance_m)::integer
  )
  on conflict (class_date, session_id, student_id) do nothing
  returning * into v_result;
  if not found then raise exception 'You have already checked in for this class.'; end if;
  return v_result;
end;
$$;

revoke all on function public.check_in_to_class_by_name(uuid,date,text,double precision,double precision) from public;
grant execute on function public.check_in_to_class_by_name(uuid,date,text,double precision,double precision) to anon, authenticated;
grant usage on schema public to anon;

notify pgrst, 'reload schema';
