-- =====================================================================
-- Mega Futbol - Estadisticas legibles con la service role key
--
-- El servidor MCP de admin (proyecto aparte, mega-futbol-mcp-admin)
-- corre local con la service role key y reusa estadisticas_del_predio
-- para el ranking de canchas, en vez de reescribir el calculo.
--
-- Pero la funcion corta con "Solo un administrador..." porque
-- es_admin() mira auth.uid(), y con la service role no hay usuario:
-- auth.uid() es null. Aca se deja pasar tambien a la service role.
--
-- No abre nada nuevo: la service role ya lee todas las tablas
-- salteando la RLS. anon y authenticated siguen igual que antes (un
-- usuario logueado nunca trae role = 'service_role' en su JWT, y anon
-- no tiene EXECUTE). Se toca SOLO esta funcion de lectura, no
-- es_admin(), para no habilitar por esta via las RPC que escriben.
--
-- El cuerpo es el de 20261012120100_estadisticas_del_predio; lo unico
-- que cambia es el primer IF.
-- =====================================================================

create or replace function public.estadisticas_del_predio(p_sede_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_resultado jsonb;
begin
  if coalesce((select auth.jwt()) ->> 'role', '') <> 'service_role'
     and not public.es_admin() then
    raise exception 'Solo un administrador puede ver las estadísticas';
  end if;

  select jsonb_build_object(
    'total', (
      select count(*)::int
      from public.reserva r
      join public.cancha c on c.id = r.cancha_id
      where c.sede_id = p_sede_id
        and r.estado in ('confirmada', 'completada')
    ),

    'por_cancha', (
      select coalesce(jsonb_agg(
               jsonb_build_object('numero', x.numero, 'capacidad', x.capacidad, 'cantidad', x.cantidad)
               order by x.numero
             ), '[]'::jsonb)
      from (
        select c.numero, c.capacidad, count(r.id)::int as cantidad
        from public.cancha c
        left join public.reserva r
          on r.cancha_id = c.id
         and r.estado in ('confirmada', 'completada')
        where c.sede_id = p_sede_id
        group by c.numero, c.capacidad
      ) x
    ),

    'por_tipo', (
      select coalesce(jsonb_agg(
               jsonb_build_object('capacidad', y.capacidad, 'cantidad', y.cantidad)
               order by y.capacidad
             ), '[]'::jsonb)
      from (
        select c.capacidad, count(r.id)::int as cantidad
        from public.cancha c
        left join public.reserva r
          on r.cancha_id = c.id
         and r.estado in ('confirmada', 'completada')
        where c.sede_id = p_sede_id
        group by c.capacidad
      ) y
    ),

    'por_franja', (
      select coalesce(jsonb_agg(
               jsonb_build_object('franja', z.franja, 'desde', z.desde, 'cantidad', z.cantidad)
               order by z.desde
             ), '[]'::jsonb)
      from (
        select
          case
            when r.hora_inicio < time '12:00' then 'Mañana'
            when r.hora_inicio < time '16:00' then 'Mediodía'
            when r.hora_inicio < time '19:00' then 'Tarde'
            else 'Noche'
          end as franja,
          case
            when r.hora_inicio < time '12:00' then 8
            when r.hora_inicio < time '16:00' then 12
            when r.hora_inicio < time '19:00' then 16
            else 19
          end as desde,
          count(*)::int as cantidad
        from public.reserva r
        join public.cancha c on c.id = r.cancha_id
        where c.sede_id = p_sede_id
          and r.estado in ('confirmada', 'completada')
        group by 1, 2
      ) z
    )
  )
  into v_resultado;

  return v_resultado;
end;
$$;

-- CREATE OR REPLACE conserva los grants; este es explicito porque las
-- funciones de public nacen sin EXECUTE (20260911120100) y el MCP
-- depende de que la service role lo tenga.
grant execute on function public.estadisticas_del_predio(uuid) to service_role;
