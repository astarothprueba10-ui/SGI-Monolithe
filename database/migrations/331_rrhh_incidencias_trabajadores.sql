-- 331: incidencias laborales por trabajador, con un único expediente por fecha.
BEGIN;
ALTER TABLE sgi_asesores_privado.incidencias_laborales
 ALTER COLUMN id_asesor DROP NOT NULL,
 ADD COLUMN id_trabajador bigint REFERENCES public.rrhh_trabajadores(id_trabajador);
-- No inferir identidades ambiguas; la transacción falla antes de modificar datos.
DO $$
BEGIN
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.incidencias_laborales i WHERE
  (SELECT count(*) FROM public.rrhh_trabajadores w JOIN public.com_asesores a USING(id_persona)
   WHERE a.id_asesor=i.id_asesor AND w.fecha_ingreso<=i.fecha AND (w.fecha_cese IS NULL OR w.fecha_cese>=i.fecha))<>1)
 THEN RAISE EXCEPTION 'RRHH_INCIDENCIAS_IDENTIDAD_AMBIGUA'; END IF;
END $$;
UPDATE sgi_asesores_privado.incidencias_laborales i SET id_trabajador=w.id_trabajador
 FROM public.rrhh_trabajadores w JOIN public.com_asesores a USING(id_persona)
 WHERE a.id_asesor=i.id_asesor AND w.fecha_ingreso<=i.fecha AND (w.fecha_cese IS NULL OR w.fecha_cese>=i.fecha);
ALTER TABLE sgi_asesores_privado.incidencias_laborales ALTER COLUMN id_trabajador SET NOT NULL,
 ADD CONSTRAINT incidencias_trabajador_fecha_unico UNIQUE(id_trabajador,fecha);

CREATE FUNCTION sgi_asesores_privado.asesor_de_trabajador_incidencia(p_trabajador bigint) RETURNS bigint
 LANGUAGE sql STABLE SET search_path=pg_catalog,pg_temp AS $$
 SELECT a.id_asesor FROM public.com_asesores a JOIN public.rrhh_trabajadores w USING(id_persona)
 JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor) WHERE w.id_trabajador=p_trabajador AND t.codigo='INTERNO'
 $$;
CREATE FUNCTION sgi_asesores_privado.trabajador_de_asesor_incidencia(p_asesor bigint,p_fecha date) RETURNS bigint
 LANGUAGE sql STABLE SET search_path=pg_catalog,pg_temp AS $$
 SELECT CASE WHEN count(*)=1 THEN min(w.id_trabajador) END FROM public.rrhh_trabajadores w JOIN public.com_asesores a USING(id_persona)
 WHERE a.id_asesor=p_asesor AND w.fecha_ingreso<=p_fecha AND (w.fecha_cese IS NULL OR w.fecha_cese>=p_fecha)
 $$;
CREATE FUNCTION sgi_asesores_privado.incidencia_mutable_rrhh(p_trabajador bigint,p_fecha date) RETURNS void
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE a bigint;
BEGIN
 a:=sgi_asesores_privado.asesor_de_trabajador_incidencia(p_trabajador);
 IF a IS NOT NULL THEN PERFORM sgi_asesores_privado.incidencia_mutable(a,p_fecha); END IF;
 PERFORM 1 FROM public.rrhh_trabajadores WHERE id_trabajador=p_trabajador FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Trabajador inexistente.'; END IF;
END $$;

CREATE FUNCTION sgi_asesores_privado.incidencia_dia_rrhh(p_trabajador bigint,p_fecha date) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE c record;j record;p record;a record;i record;ent record;sal record;d integer;mins integer;e integer;s integer;t integer:=0;anticipada integer:=0;adicional integer:=0;alertas text[]:=ARRAY[]::text[];susp boolean; hoy date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 IF p_trabajador IS NULL OR p_fecha IS NULL OR NOT rrhh_contratos_privado.vigente(p_trabajador,p_fecha) THEN RETURN NULL; END IF;
 SELECT l.* INTO c FROM sgi_asesores_privado.condiciones_laborales l WHERE l.id_trabajador=p_trabajador AND l.desde<=p_fecha ORDER BY l.desde DESC LIMIT 1;
 IF c.id_condicion IS NULL OR c.id_horario IS NULL OR NOT EXISTS(SELECT 1 FROM public.rrhh_trabajadores w WHERE w.id_trabajador=c.id_trabajador AND w.fecha_ingreso<=p_fecha AND (w.fecha_cese IS NULL OR w.fecha_cese>=p_fecha)) THEN RETURN NULL; END IF;
 SELECT * INTO p FROM sgi_asesores_privado.politicas_incidencias WHERE desde<=p_fecha ORDER BY desde DESC LIMIT 1;
 SELECT * INTO j FROM sgi_asesores_privado.jornadas WHERE id_trabajador=p_trabajador AND desde<=p_fecha ORDER BY desde DESC LIMIT 1;
 d:=extract(isodow FROM p_fecha)::integer;
 IF j.id_jornada IS NOT NULL AND j.id_condicion=c.id_condicion THEN mins:=j.minutos[d];e:=j.entradas[d];s:=j.salidas[d]; END IF;
 SELECT * INTO a FROM sgi_asesores_privado.asistencias WHERE id_trabajador=p_trabajador AND fecha=p_fecha;
 SELECT * INTO ent FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_trabajador=p_trabajador AND fecha=p_fecha AND tipo='ENTRADA';
 SELECT * INTO sal FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_trabajador=p_trabajador AND fecha=p_fecha AND tipo='SALIDA';
 susp:=EXISTS(SELECT 1 FROM public.rrhh_suspensiones_laborales x WHERE x.id_trabajador=c.id_trabajador AND x.fecha_aplicacion IS NOT NULL AND x.fecha_cancelacion IS NULL AND (x.fecha_inicio AT TIME ZONE 'America/Lima')::date<=p_fecha AND (x.fecha_fin AT TIME ZONE 'America/Lima')::date>=p_fecha);
 IF p.id IS NOT NULL AND p_fecha<hoy AND NOT susp AND a.estado IS DISTINCT FROM 'EXCLUIDA' THEN
  IF mins IS NULL THEN alertas:=array_append(alertas,'SIN_JORNADA');
  ELSIF mins>0 THEN
   IF ent.id IS NULL AND sal.id IS NULL AND coalesce(a.estado,'') NOT IN ('PRESENTE','JUSTIFICADA','INJUSTIFICADA') THEN alertas:=array_append(alertas,'INASISTENCIA');
   ELSIF (ent.id IS NULL)<>(sal.id IS NULL) THEN alertas:=array_append(alertas,'MARCACION_INCOMPLETA');
   ELSIF ent.id IS NOT NULL AND (sal.hora<=ent.hora OR ent.id_jornada IS DISTINCT FROM j.id_jornada OR sal.id_jornada IS DISTINCT FROM j.id_jornada OR ent.id_condicion IS DISTINCT FROM c.id_condicion OR sal.id_condicion IS DISTINCT FROM c.id_condicion) THEN alertas:=array_append(alertas,'MARCACION_INCONSISTENTE'); END IF;
   IF e IS NULL OR s IS NULL THEN alertas:=array_append(alertas,'HORARIO_SIN_HORAS');
   ELSE
    IF ent.id IS NOT NULL THEN t:=greatest(0,floor(extract(epoch FROM ((ent.hora AT TIME ZONE 'America/Lima')-(p_fecha::timestamp+e*interval '1 minute')))/60)::integer); IF t>p.tolerancia THEN alertas:=array_append(alertas,'TARDANZA'); END IF; END IF;
    IF sal.id IS NOT NULL THEN anticipada:=greatest(0,floor(extract(epoch FROM ((p_fecha::timestamp+s*interval '1 minute')-(sal.hora AT TIME ZONE 'America/Lima')))/60)::integer); adicional:=greatest(0,floor(extract(epoch FROM ((sal.hora AT TIME ZONE 'America/Lima')-(p_fecha::timestamp+s*interval '1 minute')))/60)::integer);IF anticipada>0 THEN alertas:=array_append(alertas,'SALIDA_ANTICIPADA'); END IF;IF adicional>0 THEN alertas:=array_append(alertas,'HORAS_ADICIONALES'); END IF;END IF;
   END IF;
  END IF;
 END IF;
 RETURN jsonb_build_object('politica',p.id,'plazo',p.plazo,'tolerancia',p.tolerancia,'condicion',c.id_condicion,'jornada',j.id_jornada,'minutos',mins,'entradaProgramada',e,'salidaProgramada',s,'entrada',ent.hora,'salida',sal.hora,'idEntrada',ent.id,'idSalida',sal.id,'suspendida',susp,'asistencia',a.id_asistencia,'estadoOficial',a.estado,'versionOficial',a.version,'tardanza',t,'anticipada',anticipada,'adicional',adicional,'alertas',to_jsonb(alertas));
END $$;
CREATE FUNCTION sgi_asesores_privado.incidencia_estado_rrhh(p_trabajador bigint,p_fecha date) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE d jsonb; i sgi_asesores_privado.incidencias_laborales%ROWTYPE;
BEGIN
 d:=sgi_asesores_privado.incidencia_dia_rrhh(p_trabajador,p_fecha);
 SELECT * INTO i FROM sgi_asesores_privado.incidencias_laborales WHERE id_trabajador=p_trabajador AND fecha=p_fecha;
 IF d IS NULL AND i.id IS NULL THEN RETURN NULL; END IF;
 IF i.id IS NULL AND coalesce(jsonb_array_length(d->'alertas'),0)=0 THEN RETURN NULL; END IF;
 RETURN jsonb_build_object('id',i.id,'idTrabajador',p_trabajador,'fecha',p_fecha,'tipo',i.tipo,'solicitud',i.solicitud,'solicitante',i.solicitante,'creadoEn',i.creado_en,'version',coalesce(i.version,0),'decision',i.decision,'sustento',i.sustento,'evaluador',i.evaluador,'estado',CASE WHEN i.decision IS NULL THEN 'PENDIENTE' WHEN i.evidencia IS DISTINCT FROM d THEN 'DESACTUALIZADA' ELSE 'RESUELTA' END,'datos',d);
END $$;
CREATE FUNCTION public.sp_rrhh_incidencia_solicitar_v1(p_actor bigint,p_trabajador bigint,p_fecha date,p_tipo text,p_motivo text,p_propio boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE a bigint;d jsonb;r sgi_asesores_privado.incidencias_laborales%ROWTYPE;hoy date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 IF p_propio IS TRUE THEN a:=sgi_asesores_privado.mi_trabajador_asistencia(p_actor); ELSE a:=p_trabajador;PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,a); END IF;
 IF a IS NULL OR p_fecha IS NULL OR NOT isfinite(p_fecha) OR p_fecha<hoy-366 OR p_fecha>hoy+62 OR p_tipo IS NULL OR p_tipo NOT IN ('REVISION','TARDANZA','SALIDA_ANTICIPADA','INASISTENCIA','MARCACION_INCOMPLETA','PERMISO','DESCANSO_MEDICO','CAMPO','VACACIONES','FERIADO','HORAS_ADICIONALES','RECTIFICACION') OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 10 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Solicitud inválida.'; END IF;
 PERFORM sgi_asesores_privado.incidencia_mutable_rrhh(a,p_fecha);
 d:=sgi_asesores_privado.incidencia_dia_rrhh(a,p_fecha);
 IF d IS NULL OR coalesce((d->>'minutos')::integer,0)<=0 THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|No hay jornada laboral programada para esta fecha.'; END IF;
 IF p_propio IS TRUE AND d->>'plazo' IS NOT NULL AND p_fecha<hoy-(d->>'plazo')::integer THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Plazo de solicitud vencido; contacte a RRHH.'; END IF;
 INSERT INTO sgi_asesores_privado.incidencias_laborales(id_trabajador,id_asesor,fecha,tipo,solicitud,solicitante) VALUES(a,sgi_asesores_privado.asesor_de_trabajador_incidencia(a),p_fecha,p_tipo,btrim(p_motivo),p_actor) ON CONFLICT(id_trabajador,fecha) DO NOTHING RETURNING * INTO r;
 IF r.id IS NULL THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Ya existe un expediente para ese día.'; END IF;
 INSERT INTO sgi_asesores_privado.incidencias_eventos(incidencia,version,actor,datos) VALUES(r.id,r.version,p_actor,to_jsonb(r));
 PERFORM sgi_asesores_privado.observar_liquidacion(sgi_asesores_privado.asesor_de_trabajador_incidencia(a),p_fecha,NULL,'Solicitud de incidencia laboral');
 RETURN jsonb_build_object('id',r.id);
END $$;
CREATE FUNCTION public.sp_rrhh_incidencia_decidir_v1(p_actor bigint,p_trabajador bigint,p_fecha date,p_version integer,p_decision text,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE d jsonb;r sgi_asesores_privado.incidencias_laborales%ROWTYPE;a sgi_asesores_privado.asistencias%ROWTYPE;x jsonb;
BEGIN
 PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,p_trabajador);
 IF p_fecha IS NULL OR NOT isfinite(p_fecha) OR p_fecha>=(now() AT TIME ZONE 'America/Lima')::date OR p_version IS NULL OR p_version<0 OR p_decision IS NULL OR p_decision NOT IN ('SIN_AJUSTE','FALTA_INJUSTIFICADA') OR length(btrim(coalesce(p_motivo,''))) NOT BETWEEN 20 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Evalúe un día concluido y sustente la decisión.'; END IF;
 PERFORM sgi_asesores_privado.incidencia_mutable_rrhh(p_trabajador,p_fecha);
 SELECT * INTO r FROM sgi_asesores_privado.incidencias_laborales WHERE id_trabajador=p_trabajador AND fecha=p_fecha FOR UPDATE;
 IF p_version IS DISTINCT FROM coalesce(r.version,0) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Incidencia actualizada; recargue.'; END IF;
 d:=sgi_asesores_privado.incidencia_dia_rrhh(p_trabajador,p_fecha);
 IF d IS NULL OR (r.id IS NULL AND coalesce(jsonb_array_length(d->'alertas'),0)=0) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|No existe incidencia evaluable.'; END IF;
 IF r.decision IS NOT NULL AND r.evidencia IS NOT DISTINCT FROM d THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Incidencia ya resuelta.'; END IF;
 SELECT * INTO a FROM sgi_asesores_privado.asistencias WHERE id_trabajador=p_trabajador AND fecha=p_fecha;
 IF p_decision='FALTA_INJUSTIFICADA' THEN
  IF coalesce((d->>'minutos')::integer,0)<=0 OR (d->>'suspendida')::boolean OR d->>'idEntrada' IS NOT NULL OR d->>'idSalida' IS NOT NULL OR (a.id_asistencia IS NOT NULL AND a.estado NOT IN ('FALTA_PENDIENTE','INJUSTIFICADA')) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Solo ausencia completa comprobada, sin marcas ni exclusión.'; END IF;
  IF a.id_asistencia IS NULL THEN x:=public.sp_trabajadores_asistencia_registrar_v1(p_actor,p_trabajador,p_fecha,'FALTA_PENDIENTE',p_motivo);SELECT * INTO a FROM sgi_asesores_privado.asistencias WHERE id_asistencia=(x->>'id')::bigint; END IF;
  IF a.estado='FALTA_PENDIENTE' THEN PERFORM public.sp_trabajadores_asistencia_decidir_v1(p_actor,a.id_asistencia,a.version,'INJUSTIFICADA',p_motivo); END IF;
 ELSE
  IF a.estado='INJUSTIFICADA' THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Rectifique primero el descuento oficial en Asistencia.'; END IF;
  IF a.estado='FALTA_PENDIENTE' THEN PERFORM public.sp_trabajadores_asistencia_decidir_v1(p_actor,a.id_asistencia,a.version,'JUSTIFICADA',p_motivo); END IF;
 END IF;
 d:=sgi_asesores_privado.incidencia_dia_rrhh(p_trabajador,p_fecha);
 IF r.id IS NULL THEN
 INSERT INTO sgi_asesores_privado.incidencias_laborales(id_trabajador,id_asesor,fecha,tipo,solicitud,solicitante,decision,sustento,evaluador,evaluado_en,evidencia) VALUES(p_trabajador,sgi_asesores_privado.asesor_de_trabajador_incidencia(p_trabajador),p_fecha,'REVISION','Detección y evaluación administrativa',p_actor,p_decision,btrim(p_motivo),p_actor,now(),d) RETURNING * INTO r;
 ELSE
 UPDATE sgi_asesores_privado.incidencias_laborales SET decision=p_decision,sustento=btrim(p_motivo),evaluador=p_actor,evaluado_en=now(),evidencia=d,version=version+1 WHERE id=r.id RETURNING * INTO r;
 END IF;
 INSERT INTO sgi_asesores_privado.incidencias_eventos(incidencia,version,actor,datos) VALUES(r.id,r.version,p_actor,to_jsonb(r));
 PERFORM sgi_asesores_privado.observar_liquidacion(sgi_asesores_privado.asesor_de_trabajador_incidencia(p_trabajador),p_fecha,NULL,'Evaluación de incidencia laboral');
 RETURN jsonb_build_object('id',r.id,'decision',r.decision,'version',r.version);
END $$;

CREATE FUNCTION public.sp_rrhh_incidencias_listar_v1(p_actor bigint,p_desde date,p_hasta date,p_propio boolean) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE propio bigint; hoy date:=rrhh_contratos_privado.hoy();
BEGIN
 IF p_propio IS TRUE THEN propio:=sgi_asesores_privado.mi_trabajador_asistencia(p_actor);
 ELSE PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,NULL); END IF;
 IF p_desde IS NULL OR p_hasta IS NULL OR NOT isfinite(p_desde) OR NOT isfinite(p_hasta) OR p_hasta<p_desde OR p_hasta-p_desde>62 OR p_desde<hoy-366 OR p_hasta>hoy+62 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Rango máximo de 63 días, dentro del último año.'; END IF;
 RETURN jsonb_build_object('politicas',coalesce((SELECT jsonb_agg(CASE WHEN propio IS NULL THEN to_jsonb(p) ELSE jsonb_build_object('id',p.id,'desde',p.desde,'tolerancia',p.tolerancia,'plazo',p.plazo) END ORDER BY p.desde DESC) FROM sgi_asesores_privado.politicas_incidencias p),'[]'),
 'trabajadores',coalesce((SELECT jsonb_agg(jsonb_build_object('id',w.id_trabajador,'nombre',concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno)) ORDER BY p.nombres,w.id_trabajador) FROM public.rrhh_trabajadores w JOIN public.core_personas p USING(id_persona) WHERE (propio IS NULL OR w.id_trabajador=propio) AND (EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales c WHERE c.id_trabajador=w.id_trabajador AND c.desde<=p_hasta AND c.id_horario IS NOT NULL) OR EXISTS(SELECT 1 FROM sgi_asesores_privado.incidencias_laborales i WHERE i.id_trabajador=w.id_trabajador AND i.fecha BETWEEN p_desde AND p_hasta))),'[]'),
 'items',coalesce((SELECT jsonb_agg(x.r ORDER BY x.f DESC,x.w) FROM (
 SELECT w.id_trabajador w,g::date f,sgi_asesores_privado.incidencia_estado_rrhh(w.id_trabajador,g::date) r FROM public.rrhh_trabajadores w CROSS JOIN generate_series(p_desde::timestamp,p_hasta::timestamp,interval '1 day') g
 WHERE (propio IS NULL OR w.id_trabajador=propio) AND (EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales c WHERE c.id_trabajador=w.id_trabajador AND c.desde<=p_hasta AND c.id_horario IS NOT NULL) OR EXISTS(SELECT 1 FROM sgi_asesores_privado.incidencias_laborales i WHERE i.id_trabajador=w.id_trabajador AND i.fecha BETWEEN p_desde AND p_hasta))) x WHERE x.r IS NOT NULL),'[]'));
END $$;

-- Mantener los consumidores comerciales de liquidación y reportes; no cambiar su identificador.
CREATE OR REPLACE FUNCTION sgi_asesores_privado.incidencia_dia(p_asesor bigint,p_fecha date) RETURNS jsonb
 LANGUAGE sql STABLE SET search_path=pg_catalog,pg_temp AS $$
 SELECT sgi_asesores_privado.incidencia_dia_rrhh(sgi_asesores_privado.trabajador_de_asesor_incidencia(p_asesor,p_fecha),p_fecha)
 $$;
CREATE OR REPLACE FUNCTION sgi_asesores_privado.incidencia_estado(p_asesor bigint,p_fecha date) RETURNS jsonb
 LANGUAGE sql STABLE SET search_path=pg_catalog,pg_temp AS $$
 SELECT (r-'idTrabajador')||jsonb_build_object('idAsesor',p_asesor) FROM
 (SELECT sgi_asesores_privado.incidencia_estado_rrhh(sgi_asesores_privado.trabajador_de_asesor_incidencia(p_asesor,p_fecha),p_fecha) r) q
 $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_incidencia_solicitar_v1(p_actor bigint,p_asesor bigint,p_fecha date,p_tipo text,p_motivo text,p_propio boolean) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE a bigint; w bigint;
BEGIN
 IF p_propio IS TRUE THEN a:=sgi_asesores_privado.mi_asesor_asistencia(p_actor); ELSE a:=p_asesor; END IF;
 w:=sgi_asesores_privado.trabajador_de_asesor_incidencia(a,p_fecha);
 IF w IS NULL THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|No existe expediente laboral único.'; END IF;
 IF p_propio IS TRUE AND w IS DISTINCT FROM sgi_asesores_privado.mi_trabajador_asistencia(p_actor) THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Expediente no corresponde.'; END IF;
 RETURN public.sp_rrhh_incidencia_solicitar_v1(p_actor,w,p_fecha,p_tipo,p_motivo,p_propio);
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_incidencia_decidir_v1(p_actor bigint,p_asesor bigint,p_fecha date,p_version integer,p_decision text,p_motivo text) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE w bigint;
BEGIN
 w:=sgi_asesores_privado.trabajador_de_asesor_incidencia(p_asesor,p_fecha);
 IF w IS NULL THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|No existe expediente laboral único.'; END IF;
 RETURN public.sp_rrhh_incidencia_decidir_v1(p_actor,w,p_fecha,p_version,p_decision,p_motivo);
END $$;
REVOKE ALL ON FUNCTION sgi_asesores_privado.asesor_de_trabajador_incidencia(bigint),sgi_asesores_privado.trabajador_de_asesor_incidencia(bigint,date),sgi_asesores_privado.incidencia_mutable_rrhh(bigint,date),sgi_asesores_privado.incidencia_dia_rrhh(bigint,date),sgi_asesores_privado.incidencia_estado_rrhh(bigint,date) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
REVOKE ALL ON FUNCTION public.sp_rrhh_incidencias_listar_v1(bigint,date,date,boolean),public.sp_rrhh_incidencia_solicitar_v1(bigint,bigint,date,text,text,boolean),public.sp_rrhh_incidencia_decidir_v1(bigint,bigint,date,integer,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_rrhh_incidencias_listar_v1(bigint,date,date,boolean),public.sp_rrhh_incidencia_solicitar_v1(bigint,bigint,date,text,text,boolean),public.sp_rrhh_incidencia_decidir_v1(bigint,bigint,date,integer,text,text) TO sigi_app_user,sgi_backend_user;
COMMIT;
