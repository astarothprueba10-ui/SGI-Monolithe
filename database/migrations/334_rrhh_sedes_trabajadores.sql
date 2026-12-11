-- 334: asignación individual de sedes para trabajadores sin ficha comercial.
-- Los asesores conservan su asignación existente; ambas restricciones se respetan si coexisten.
BEGIN;
CREATE TABLE sgi_asesores_privado.trabajador_sedes_versiones(
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_trabajador bigint NOT NULL REFERENCES public.rrhh_trabajadores(id_trabajador),
 modo text NOT NULL CHECK(modo IN ('TODAS','FIJA','MULTIPLE')),
 sedes bigint[] NOT NULL,
 actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 fecha timestamptz NOT NULL DEFAULT clock_timestamp(),
 motivo text NOT NULL CHECK(length(trim(motivo)) BETWEEN 10 AND 500),
 CHECK((modo='TODAS' AND cardinality(sedes)=0) OR (modo='FIJA' AND cardinality(sedes)=1) OR (modo='MULTIPLE' AND cardinality(sedes)>=2))
);
CREATE INDEX trabajador_sedes_ultima ON sgi_asesores_privado.trabajador_sedes_versiones(id_trabajador,id DESC);
ALTER TABLE sgi_asesores_privado.trabajador_sedes_versiones ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_asesores_privado.trabajador_sedes_versiones FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
CREATE FUNCTION sgi_asesores_privado.sede_trabajador_permitida(p_trabajador bigint,p_asesor bigint,p_sede bigint) RETURNS boolean
 LANGUAGE sql STABLE SET search_path=pg_catalog,pg_temp AS $$
 SELECT coalesce((SELECT v.modo='TODAS' OR p_sede=ANY(v.sedes) FROM sgi_asesores_privado.trabajador_sedes_versiones v WHERE v.id_trabajador=p_trabajador ORDER BY v.id DESC LIMIT 1),true)
 AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.asesor_sedes_asistencia x WHERE x.id_asesor=p_asesor AND x.modo<>'TODAS' AND NOT(p_sede=ANY(x.sedes)))
 $$;
CREATE FUNCTION public.sp_rrhh_sedes_listar_v1(p_actor bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE hoy date:=rrhh_contratos_privado.hoy();
BEGIN
 PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,NULL);
 RETURN jsonb_build_object('sedes',coalesce((SELECT jsonb_agg(jsonb_build_object('id',s.id,'nombre',s.nombre,'activa',s.activa) ORDER BY s.nombre) FROM sgi_asesores_privado.sedes_asistencia s),'[]'),
 'trabajadores',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.nombre,x.id) FROM (
 SELECT w.id_trabajador id,w.codigo,concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno) nombre,
  c.id_horario IS NOT NULL AND rrhh_contratos_privado.vigente(w.id_trabajador,hoy) AND NOT EXISTS(SELECT 1 FROM public.com_asesores a WHERE a.id_persona=w.id_persona) AS editable,
  EXISTS(SELECT 1 FROM public.com_asesores a WHERE a.id_persona=w.id_persona) AS comercial,
  EXISTS(SELECT 1 FROM public.seg_usuarios u WHERE u.id_usuario=p_actor AND u.id_persona=w.id_persona) AS propio,
  v.id AS version,coalesce(v.modo,'TODAS') modo,coalesce(v.sedes,ARRAY[]::bigint[]) sedes,
  coalesce((SELECT jsonb_agg(jsonb_build_object('id',h.id,'modo',h.modo,'sedes',h.sedes,'fecha',h.fecha,'motivo',h.motivo,'responsable',sgi_asesores_privado.nombre_actor(h.actor)) ORDER BY h.id DESC) FROM sgi_asesores_privado.trabajador_sedes_versiones h WHERE h.id_trabajador=w.id_trabajador),'[]') historial
 FROM public.rrhh_trabajadores w JOIN public.core_personas p USING(id_persona) JOIN public.cfg_estados_trabajador e USING(id_estado_trabajador)
 LEFT JOIN LATERAL(SELECT * FROM sgi_asesores_privado.condiciones_laborales k WHERE k.id_trabajador=w.id_trabajador AND k.desde<=hoy ORDER BY k.desde DESC,k.id_condicion DESC LIMIT 1)c ON true
 LEFT JOIN LATERAL(SELECT * FROM sgi_asesores_privado.trabajador_sedes_versiones k WHERE k.id_trabajador=w.id_trabajador ORDER BY k.id DESC LIMIT 1)v ON true
 WHERE e.codigo='ACTIVO' AND e.activo AND p.activo AND w.fecha_ingreso<=hoy AND (w.fecha_cese IS NULL OR w.fecha_cese>=hoy)
 AND (c.id_horario IS NOT NULL OR v.id IS NOT NULL)
 )x),'[]'));
END $$;
CREATE FUNCTION public.sp_rrhh_sedes_asignar_v1(p_actor bigint,p_trabajador bigint,p_esperada bigint,p_modo text,p_sedes bigint[],p_motivo text) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE hoy date:=rrhh_contratos_privado.hoy(); actual bigint; nueva bigint; c sgi_asesores_privado.condiciones_laborales%ROWTYPE; ids bigint[];
BEGIN
 IF p_trabajador IS NULL THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Seleccione trabajador.'; END IF;
 PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,p_trabajador);
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 IF NOT EXISTS(SELECT 1 FROM public.seg_usuarios_roles ur JOIN public.seg_roles r USING(id_rol) WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL AND r.activo AND r.codigo='GERENCIA') THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Solo Gerencia puede asignar sedes.'; END IF;
 IF p_modo IS NULL OR p_modo NOT IN ('TODAS','FIJA','MULTIPLE') OR p_sedes IS NULL OR cardinality(p_sedes)>500 OR coalesce(array_ndims(p_sedes),1)<>1 OR array_position(p_sedes,NULL) IS NOT NULL OR cardinality(p_sedes)<>(SELECT count(DISTINCT x) FROM unnest(p_sedes)x) OR NOT ((p_modo='TODAS' AND cardinality(p_sedes)=0) OR (p_modo='FIJA' AND cardinality(p_sedes)=1) OR (p_modo='MULTIPLE' AND cardinality(p_sedes)>=2)) OR length(trim(coalesce(p_motivo,''))) NOT BETWEEN 10 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Asignación de sedes inválida.'; END IF;
 PERFORM 1 FROM public.rrhh_trabajadores w JOIN public.cfg_estados_trabajador e USING(id_estado_trabajador) JOIN public.core_personas p USING(id_persona)
 WHERE w.id_trabajador=p_trabajador AND e.codigo='ACTIVO' AND e.activo AND p.activo AND w.fecha_ingreso<=hoy AND (w.fecha_cese IS NULL OR w.fecha_cese>=hoy) FOR UPDATE OF w;
 IF NOT FOUND OR NOT sgi_asesores_privado.trabajador_liquidacion_general(p_trabajador) OR NOT rrhh_contratos_privado.vigente(p_trabajador,hoy) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Expediente no vigente o con ficha comercial; utilice la configuración de asesores.'; END IF;
 SELECT * INTO c FROM sgi_asesores_privado.condiciones_laborales WHERE id_trabajador=p_trabajador AND desde<=hoy ORDER BY desde DESC,id_condicion DESC LIMIT 1;
 IF c.id_condicion IS NULL OR c.id_horario IS NULL THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Se requiere condición laboral sujeta a asistencia.'; END IF;
 SELECT id INTO actual FROM sgi_asesores_privado.trabajador_sedes_versiones WHERE id_trabajador=p_trabajador ORDER BY id DESC LIMIT 1;
 IF actual IS DISTINCT FROM p_esperada THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Asignación modificada; actualice la consulta.'; END IF;
 -- Compartir bloqueos de sedes con la marcación QR.
 PERFORM 1 FROM sgi_asesores_privado.sedes_asistencia WHERE id=ANY(p_sedes) AND activa ORDER BY id FOR SHARE;
 IF EXISTS(SELECT 1 FROM unnest(p_sedes)x WHERE NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.sedes_asistencia s WHERE s.id=x AND s.activa)) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Seleccione sedes activas.'; END IF;
 SELECT coalesce(array_agg(x ORDER BY x),ARRAY[]::bigint[]) INTO ids FROM unnest(p_sedes)x;
 INSERT INTO sgi_asesores_privado.trabajador_sedes_versiones(id_trabajador,modo,sedes,actor,motivo)
 VALUES(p_trabajador,p_modo,ids,p_actor,trim(p_motivo)) RETURNING id INTO nueva;
 RETURN jsonb_build_object('idTrabajador',p_trabajador,'version',nueva);
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_mi_asistencia_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE a bigint; w bigint; c sgi_asesores_privado.condiciones_laborales%ROWTYPE; hoy date:=(now() AT TIME ZONE 'America/Lima')::date;mins integer; e integer; s integer; p integer;
BEGIN
 w:=sgi_asesores_privado.mi_trabajador_asistencia(p_actor);
 SELECT id_asesor INTO a FROM public.com_asesores ca JOIN public.rrhh_trabajadores t USING(id_persona) WHERE t.id_trabajador=w;
 SELECT * INTO c FROM sgi_asesores_privado.condiciones_laborales WHERE id_trabajador=w AND desde<=hoy ORDER BY desde DESC LIMIT 1;
 SELECT j.minutos[extract(isodow FROM hoy)::integer],j.entradas[extract(isodow FROM hoy)::integer],j.salidas[extract(isodow FROM hoy)::integer],j.pausas[extract(isodow FROM hoy)::integer] INTO mins,e,s,p FROM sgi_asesores_privado.jornadas j WHERE j.id_trabajador=w AND j.desde<=hoy AND j.id_condicion=c.id_condicion AND c.id_horario IS NOT NULL ORDER BY j.desde DESC LIMIT 1;
 RETURN jsonb_build_object('fecha',hoy,'aplicaAsistencia',CASE WHEN c.id_condicion IS NULL THEN NULL ELSE c.id_horario IS NOT NULL END,'minutos',mins,'entradaProgramada',e,'salidaProgramada',s,'pausaProgramada',p,'sedesAutorizadas',coalesce((SELECT jsonb_agg(s0.nombre ORDER BY s0.nombre) FROM sgi_asesores_privado.sedes_asistencia s0 WHERE s0.activa AND sgi_asesores_privado.sede_trabajador_permitida(w,a,s0.id)),'[]'::jsonb),'marcaciones',coalesce((SELECT jsonb_agg(jsonb_build_object('id',m.id,'fecha',m.fecha,'tipo',m.tipo,'hora',m.hora,'sede',s.nombre) ORDER BY m.hora DESC) FROM sgi_asesores_privado.marcaciones_asistencia m JOIN sgi_asesores_privado.sedes_asistencia s ON s.id=m.id_sede WHERE m.id_trabajador=w AND m.fecha>=hoy-30),'[]'));
END $function$;
CREATE OR REPLACE FUNCTION public.sp_asesores_marcar_v1(p_actor bigint, p_codigo text, p_tipo text, p_lat numeric, p_lon numeric, p_precision numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE a bigint; w bigint; q sgi_asesores_privado.qr_asistencia%ROWTYPE;s sgi_asesores_privado.sedes_asistencia%ROWTYPE;c sgi_asesores_privado.condiciones_laborales%ROWTYPE;j sgi_asesores_privado.jornadas%ROWTYPE; ahora timestamptz;hoy date;d numeric;mid bigint;hentrada timestamptz;
BEGIN
 w:=sgi_asesores_privado.mi_trabajador_asistencia(p_actor);
 SELECT id_asesor INTO a FROM public.com_asesores ca JOIN public.rrhh_trabajadores t USING(id_persona) WHERE t.id_trabajador=w;
 IF p_codigo IS NULL OR p_codigo !~ '^[a-f0-9]{64}$' OR p_tipo IS NULL OR p_tipo NOT IN ('ENTRADA','SALIDA') THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Marcación inválida.'; END IF;
 PERFORM 1 FROM public.rrhh_trabajadores WHERE id_trabajador=w FOR UPDATE;
 ahora:=clock_timestamp();hoy:=(ahora AT TIME ZONE 'America/Lima')::date;
 SELECT * INTO q FROM sgi_asesores_privado.qr_asistencia WHERE huella=encode(sha256(convert_to(p_codigo,'UTF8')),'hex');
 IF NOT FOUND OR q.vence<=ahora OR q.emitido>ahora OR NOT public.fn_usuario_tiene_permiso_seguridad(q.actor,'advisors.labor_configure') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|QR vencido o no autorizado.'; END IF;
 SELECT * INTO s FROM sgi_asesores_privado.sedes_asistencia WHERE id=q.id_sede AND activa FOR SHARE;
 IF NOT FOUND OR s.fecha>q.emitido THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Sede modificada o deshabilitada.'; END IF;
 PERFORM 1 FROM sgi_asesores_privado.terminales_asistencia WHERE id=q.id_terminal AND id_sede=s.id AND activo FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Terminal revocado o no autorizado.'; END IF;
 IF NOT sgi_asesores_privado.sede_trabajador_permitida(w,a,s.id) THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Sede no autorizada para el asesor.'; END IF;
 d:=sgi_asesores_privado.validar_gps(s,p_lat,p_lon,p_precision);
 SELECT * INTO c FROM sgi_asesores_privado.condiciones_laborales WHERE id_trabajador=w AND desde<=hoy ORDER BY desde DESC LIMIT 1;
 SELECT * INTO j FROM sgi_asesores_privado.jornadas WHERE id_trabajador=w AND desde<=hoy ORDER BY desde DESC LIMIT 1;
 IF c.id_condicion IS NULL OR c.id_horario IS NULL OR j.id_jornada IS NULL OR j.id_condicion<>c.id_condicion OR j.minutos[extract(isodow FROM hoy)::integer]<=0 THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Sin jornada vigente programada.'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.rrhh_trabajadores t WHERE t.id_trabajador=c.id_trabajador AND rrhh_contratos_privado.vigente(t.id_trabajador,hoy) AND t.fecha_ingreso<=hoy AND (t.fecha_cese IS NULL OR t.fecha_cese>=hoy)) OR EXISTS(SELECT 1 FROM public.rrhh_suspensiones_laborales t WHERE t.id_trabajador=c.id_trabajador AND t.fecha_aplicacion IS NOT NULL AND t.fecha_cancelacion IS NULL AND (t.fecha_inicio AT TIME ZONE 'America/Lima')::date<=hoy AND (t.fecha_fin AT TIME ZONE 'America/Lima')::date>=hoy) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Vínculo laboral no habilitado.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones l WHERE l.id_asesor=a AND hoy BETWEEN l.periodo AND l.hasta AND l.estado IN ('PAGADA','LIQUIDADA_SIN_PAGO')) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Periodo cerrado.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_trabajador=w AND fecha=hoy AND tipo=p_tipo) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Marcación ya registrada.'; END IF;
 IF p_tipo='SALIDA' THEN SELECT hora INTO hentrada FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_trabajador=w AND fecha=hoy AND tipo='ENTRADA'; IF hentrada IS NULL OR ahora<=hentrada OR EXISTS(SELECT 1 FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_trabajador=w AND fecha=hoy AND qr_huella=q.huella) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Salida requiere entrada y un QR nuevo.'; END IF; END IF;
 INSERT INTO sgi_asesores_privado.marcaciones_asistencia(id_asesor,id_trabajador,id_sede,id_jornada,id_condicion,actor,fecha,tipo,hora,distancia,precision_m,radio,qr_huella,id_terminal) VALUES(c.id_asesor,w,s.id,j.id_jornada,c.id_condicion,p_actor,hoy,p_tipo,ahora,d,round(p_precision,2),s.radio,q.huella,q.id_terminal) RETURNING id INTO mid;
 RETURN jsonb_build_object('id',mid,'hora',ahora,'tipo',p_tipo,'sede',s.nombre);
END $function$;
REVOKE ALL ON FUNCTION sgi_asesores_privado.sede_trabajador_permitida(bigint,bigint,bigint) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
REVOKE ALL ON FUNCTION public.sp_rrhh_sedes_listar_v1(bigint),public.sp_rrhh_sedes_asignar_v1(bigint,bigint,bigint,text,bigint[],text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_rrhh_sedes_listar_v1(bigint),public.sp_rrhh_sedes_asignar_v1(bigint,bigint,bigint,text,bigint[],text) TO sigi_app_user,sgi_backend_user;
COMMIT;
