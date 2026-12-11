BEGIN;
-- Consulta aditiva: conserva el permiso RRHH y los registros oficiales; no genera asistencia ni descuentos.
CREATE OR REPLACE FUNCTION public.sp_rrhh_asistencia_listar_v1(p_actor bigint, p_desde date, p_hasta date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
 PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,NULL);
 IF p_desde IS NULL OR p_hasta IS NULL OR p_hasta<p_desde OR p_hasta-p_desde>92 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Rango máximo 93 días.'; END IF;
 RETURN jsonb_build_object(
 'trabajadores',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.nombre) FROM (
 SELECT a.id_trabajador id,concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno) nombre,a.codigo, c.desde "condicionDesde", c.id_condicion "idCondicion",h.nombre horario,
 coalesce((SELECT jsonb_agg(jsonb_build_object('id',j.id_jornada,'desde',j.desde,'minutos',j.minutos,'entradas',j.entradas,'salidas',j.salidas,'pausas',j.pausas,'origen',j.origen,'revisiones',coalesce((SELECT jsonb_agg(jsonb_build_object('id',r.id,'fecha',r.fecha,'responsable',sgi_asesores_privado.nombre_actor(r.actor),'datos',r.datos) ORDER BY r.id DESC) FROM sgi_asesores_privado.jornadas_revisiones r WHERE r.id_jornada=j.id_jornada),'[]'::jsonb),'divisor',j.divisor_dias,'idCondicion',j.id_condicion,'motivo',j.motivo,'responsable',sgi_asesores_privado.nombre_actor(j.actor)) ORDER BY j.desde DESC) FROM sgi_asesores_privado.jornadas j WHERE j.id_trabajador=a.id_trabajador),'[]'::jsonb) jornadas
 FROM public.rrhh_trabajadores a JOIN public.core_personas p USING(id_persona) JOIN public.cfg_estados_trabajador et USING(id_estado_trabajador) JOIN public.cfg_tipos_vinculo_laboral v USING(id_tipo_vinculo_laboral)
 LEFT JOIN LATERAL(SELECT * FROM sgi_asesores_privado.condiciones_laborales l WHERE l.id_trabajador=a.id_trabajador AND l.desde<=(now() AT TIME ZONE 'America/Lima')::date ORDER BY l.desde DESC LIMIT 1)c ON true
 LEFT JOIN public.rrhh_horarios h ON h.id_horario=c.id_horario WHERE p.activo AND et.codigo='ACTIVO' AND et.activo AND v.codigo IN ('PLANILLA','PRACTICAS') AND (c.id_condicion IS NULL OR c.id_horario IS NOT NULL)) x),'[]'::jsonb),
 'registros',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.fecha DESC,x.id DESC) FROM (
 SELECT a.id_asistencia id,a.id_trabajador "idTrabajador",a.id_jornada "idJornada",a.id_condicion "idCondicion",concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno) asesor,a.fecha,a.estado,a.minutos_programados minutos,a.sueldo_base sueldo,trim(m.codigo) moneda,a.divisor_dias divisor,a.motivo,a.justificacion,a.descuento_propuesto descuento,a.version,sgi_asesores_privado.nombre_actor(a.actor) responsable,
 (SELECT jsonb_build_object('entrada',v.entrada,'salida',v.salida,'responsable',sgi_asesores_privado.nombre_actor(v.actor),'fecha',v.fecha) FROM sgi_asesores_privado.marcaciones_validaciones v WHERE v.id_asistencia=a.id_asistencia) "validacionQr",
 coalesce((SELECT jsonb_agg(jsonb_build_object('version',e.version,'evento',e.evento,'estado',e.datos->>'estado','motivo',coalesce(e.datos->>'justificacion',e.datos->>'motivo'),'descuento',e.datos->'descuento_propuesto','responsable',sgi_asesores_privado.nombre_actor(e.actor),'fecha',e.fecha) ORDER BY e.version) FROM sgi_asesores_privado.asistencia_eventos e WHERE e.id_asistencia=a.id_asistencia),'[]'::jsonb) historial
 FROM sgi_asesores_privado.asistencias a JOIN public.rrhh_trabajadores ca USING(id_trabajador) JOIN public.core_personas p USING(id_persona) JOIN public.cfg_monedas m ON m.id_moneda=a.id_moneda WHERE a.fecha BETWEEN p_desde AND p_hasta) x),'[]'::jsonb),
 'marcaciones',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.fecha DESC,x.hora DESC) FROM (
 SELECT m.id,m.id_trabajador "idTrabajador",m.id_jornada "idJornada",m.id_condicion "idCondicion",
 concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno) asesor,m.fecha,m.tipo,m.hora,s.nombre sede,m.distancia,m.precision_m AS "precision",
 j.minutos[extract(isodow FROM m.fecha)::integer] "minutosProgramados",
 j.entradas[extract(isodow FROM m.fecha)::integer] "entradaProgramada",
 j.salidas[extract(isodow FROM m.fecha)::integer] "salidaProgramada",
 j.pausas[extract(isodow FROM m.fecha)::integer] "pausaProgramada"
 FROM sgi_asesores_privado.marcaciones_asistencia m JOIN public.rrhh_trabajadores w USING(id_trabajador)
 JOIN public.core_personas p USING(id_persona) JOIN sgi_asesores_privado.sedes_asistencia s ON s.id=m.id_sede
 JOIN sgi_asesores_privado.jornadas j ON j.id_jornada=m.id_jornada
 WHERE m.fecha BETWEEN p_desde AND p_hasta) x),'[]'::jsonb));
END $function$;
REVOKE ALL ON FUNCTION public.sp_rrhh_asistencia_listar_v1(bigint,date,date) FROM PUBLIC,anon,authenticated;
COMMIT;
