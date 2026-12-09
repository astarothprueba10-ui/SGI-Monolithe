-- Horario semanal versionado. Los registros históricos conservan sus minutos sin inventar horas.
ALTER TABLE sgi_asesores_privado.jornadas
 ADD COLUMN entradas integer[], ADD COLUMN salidas integer[], ADD COLUMN pausas integer[];
CREATE FUNCTION sgi_asesores_privado.horario_jornada_valido(m integer[], e integer[], s integer[], p integer[]) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE i integer;
BEGIN
 IF m IS NULL OR e IS NULL OR s IS NULL OR p IS NULL THEN RETURN false; END IF;
 IF array_ndims(e) IS DISTINCT FROM 1 OR array_ndims(s) IS DISTINCT FROM 1 OR array_ndims(p) IS DISTINCT FROM 1 OR array_ndims(m) IS DISTINCT FROM 1
 OR array_lower(e,1) IS DISTINCT FROM 1 OR array_lower(s,1) IS DISTINCT FROM 1 OR array_lower(p,1) IS DISTINCT FROM 1 OR array_lower(m,1) IS DISTINCT FROM 1
 OR array_length(e,1) IS DISTINCT FROM 7 OR array_length(s,1) IS DISTINCT FROM 7 OR array_length(p,1) IS DISTINCT FROM 7 OR array_length(m,1) IS DISTINCT FROM 7
 OR array_position(e,NULL) IS NOT NULL OR array_position(s,NULL) IS NOT NULL OR array_position(p,NULL) IS NOT NULL OR array_position(m,NULL) IS NOT NULL THEN RETURN false; END IF;
 FOR i IN 1..7 LOOP
  IF m[i]=0 THEN
   IF e[i]<>-1 OR s[i]<>-1 OR p[i]<>0 THEN RETURN false; END IF;
  ELSE
   IF e[i]<0 OR s[i]>1439 OR s[i]<=e[i] OR p[i]<0 OR p[i]>719 OR m[i]<>s[i]-e[i]-p[i] OR m[i] NOT BETWEEN 1 AND 720 THEN RETURN false; END IF;
  END IF;
 END LOOP;
 RETURN (SELECT sum(x) FROM unnest(m) x) BETWEEN 1 AND 2880;
END $$;
ALTER TABLE sgi_asesores_privado.jornadas ADD CONSTRAINT jornadas_horario_coherente CHECK (
 (entradas IS NULL AND salidas IS NULL AND pausas IS NULL) OR sgi_asesores_privado.horario_jornada_valido(minutos,entradas,salidas,pausas));
CREATE FUNCTION public.sp_asesores_jornada_v2(p_actor bigint,p_asesor bigint,p_desde date,p_minutos integer[],p_entradas integer[],p_salidas integer[],p_pausas integer[],p_divisor integer,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE res jsonb;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure',p_asesor);
 IF NOT sgi_asesores_privado.horario_jornada_valido(p_minutos,p_entradas,p_salidas,p_pausas) THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Horario incoherente. Revise entrada, salida, descanso y duración.'; END IF;
 PERFORM 1 FROM public.com_asesores WHERE id_asesor=p_asesor FOR UPDATE;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_asesor=p_asesor AND fecha>=p_desde) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|No puede cambiar una jornada con marcaciones registradas.'; END IF;
 res:=public.sp_asesores_jornada_v1(p_actor,p_asesor,p_desde,p_minutos,p_divisor,p_motivo);
 UPDATE sgi_asesores_privado.jornadas SET entradas=p_entradas,salidas=p_salidas,pausas=p_pausas WHERE id_jornada=(res->>'id')::bigint;
 RETURN res;
END $$;
REVOKE ALL ON FUNCTION public.sp_asesores_jornada_v2(bigint,bigint,date,integer[],integer[],integer[],integer[],integer,text),sgi_asesores_privado.horario_jornada_valido(integer[],integer[],integer[],integer[]) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_asesores_jornada_v2(bigint,bigint,date,integer[],integer[],integer[],integer[],integer,text) TO sigi_app_user,sgi_backend_user,service_role;
CREATE OR REPLACE FUNCTION public.sp_asesores_asistencia_listar_v1(p_actor bigint,p_desde date,p_hasta date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure');
 IF p_desde IS NULL OR p_hasta IS NULL OR p_hasta<p_desde OR p_hasta-p_desde>92 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Rango máximo 93 días.'; END IF;
 RETURN jsonb_build_object(
 'asesores',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.nombre) FROM (
 SELECT a.id_asesor id,a.nombre_completo nombre,a.codigo, c.desde "condicionDesde", c.id_condicion "idCondicion",h.nombre horario,
 coalesce((SELECT jsonb_agg(jsonb_build_object('id',j.id_jornada,'desde',j.desde,'minutos',j.minutos,'entradas',j.entradas,'salidas',j.salidas,'pausas',j.pausas,'divisor',j.divisor_dias,'idCondicion',j.id_condicion,'motivo',j.motivo,'responsable',sgi_asesores_privado.nombre_actor(j.actor)) ORDER BY j.desde DESC) FROM sgi_asesores_privado.jornadas j WHERE j.id_asesor=a.id_asesor),'[]'::jsonb) jornadas
 FROM public.sp_listar_asesores() a JOIN public.com_asesores ca USING(id_asesor) JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor)
 LEFT JOIN LATERAL(SELECT * FROM sgi_asesores_privado.condiciones_laborales l WHERE l.id_asesor=a.id_asesor AND l.desde<=(now() AT TIME ZONE 'America/Lima')::date ORDER BY l.desde DESC LIMIT 1)c ON true
 LEFT JOIN public.rrhh_horarios h ON h.id_horario=c.id_horario WHERE t.codigo='INTERNO') x),'[]'::jsonb),
 'registros',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.fecha DESC,x.id DESC) FROM (
 SELECT a.id_asistencia id,a.id_asesor "idAsesor",concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno) asesor,a.fecha,a.estado,a.minutos_programados minutos,a.sueldo_base sueldo,trim(m.codigo) moneda,a.divisor_dias divisor,a.motivo,a.justificacion,a.descuento_propuesto descuento,a.version,sgi_asesores_privado.nombre_actor(a.actor) responsable,
 coalesce((SELECT jsonb_agg(jsonb_build_object('version',e.version,'evento',e.evento,'estado',e.datos->>'estado','motivo',coalesce(e.datos->>'justificacion',e.datos->>'motivo'),'descuento',e.datos->'descuento_propuesto','responsable',sgi_asesores_privado.nombre_actor(e.actor),'fecha',e.fecha) ORDER BY e.version) FROM sgi_asesores_privado.asistencia_eventos e WHERE e.id_asistencia=a.id_asistencia),'[]'::jsonb) historial
 FROM sgi_asesores_privado.asistencias a JOIN public.com_asesores ca USING(id_asesor) JOIN public.core_personas p USING(id_persona) JOIN public.cfg_monedas m ON m.id_moneda=a.id_moneda WHERE a.fecha BETWEEN p_desde AND p_hasta) x),'[]'::jsonb));
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_mi_asistencia_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE a bigint;hoy date:=(now() AT TIME ZONE 'America/Lima')::date;mins integer; e integer; s integer; p integer;
BEGIN
 a:=sgi_asesores_privado.mi_asesor_asistencia(p_actor);
 SELECT j.minutos[extract(isodow FROM hoy)::integer],j.entradas[extract(isodow FROM hoy)::integer],j.salidas[extract(isodow FROM hoy)::integer],j.pausas[extract(isodow FROM hoy)::integer] INTO mins,e,s,p FROM sgi_asesores_privado.jornadas j WHERE j.id_asesor=a AND j.desde<=hoy AND j.id_condicion=(SELECT id_condicion FROM sgi_asesores_privado.condiciones_laborales WHERE id_asesor=a AND desde<=hoy ORDER BY desde DESC LIMIT 1) ORDER BY j.desde DESC LIMIT 1;
 RETURN jsonb_build_object('fecha',hoy,'minutos',mins,'entradaProgramada',e,'salidaProgramada',s,'pausaProgramada',p,'marcaciones',coalesce((SELECT jsonb_agg(jsonb_build_object('id',m.id,'fecha',m.fecha,'tipo',m.tipo,'hora',m.hora,'sede',s.nombre) ORDER BY m.hora DESC) FROM sgi_asesores_privado.marcaciones_asistencia m JOIN sgi_asesores_privado.sedes_asistencia s ON s.id=m.id_sede WHERE m.id_asesor=a AND m.fecha>=hoy-30),'[]'));
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_control_marcaciones_v1(p_actor bigint, p_fecha date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure');
 IF p_fecha IS NULL OR p_fecha>(now() AT TIME ZONE 'America/Lima')::date THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Fecha inválida.'; END IF;
 RETURN jsonb_build_object('sedes',coalesce((SELECT jsonb_agg(to_jsonb(s) ORDER BY s.nombre) FROM sgi_asesores_privado.sedes_asistencia s),'[]'),'marcaciones',coalesce((SELECT jsonb_agg(jsonb_build_object('id',m.id,'idAsesor',m.id_asesor,'asesor',concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno),'fecha',m.fecha,'tipo',m.tipo,'hora',m.hora,'sede',s.nombre,'distancia',m.distancia,'precision',m.precision_m,'estadoOficial',aof.estado,'minutosProgramados',j.minutos[extract(isodow FROM m.fecha)::integer],'entradaProgramada',j.entradas[extract(isodow FROM m.fecha)::integer],'salidaProgramada',j.salidas[extract(isodow FROM m.fecha)::integer],'pausaProgramada',j.pausas[extract(isodow FROM m.fecha)::integer]) ORDER BY m.hora DESC) FROM sgi_asesores_privado.marcaciones_asistencia m JOIN public.com_asesores a USING(id_asesor) JOIN public.core_personas p USING(id_persona) JOIN sgi_asesores_privado.sedes_asistencia s ON s.id=m.id_sede JOIN sgi_asesores_privado.jornadas j ON j.id_jornada=m.id_jornada LEFT JOIN sgi_asesores_privado.asistencias aof ON aof.id_asesor=m.id_asesor AND aof.fecha=m.fecha WHERE m.fecha=p_fecha),'[]'));
END $function$
;
