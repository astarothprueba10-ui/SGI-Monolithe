-- 329: jornadas, marcaciones y registros oficiales por trabajador.
BEGIN;
ALTER TABLE sgi_asesores_privado.marcaciones_asistencia ALTER COLUMN id_asesor DROP NOT NULL, ADD COLUMN id_trabajador bigint REFERENCES public.rrhh_trabajadores(id_trabajador);
UPDATE sgi_asesores_privado.marcaciones_asistencia m SET id_trabajador=c.id_trabajador FROM sgi_asesores_privado.condiciones_laborales c WHERE c.id_condicion=m.id_condicion;
ALTER TABLE sgi_asesores_privado.marcaciones_asistencia ALTER COLUMN id_trabajador SET NOT NULL, ADD CONSTRAINT marcaciones_trabajador_dia_tipo_unico UNIQUE(id_trabajador,fecha,tipo);
ALTER TABLE sgi_asesores_privado.asistencias ALTER COLUMN id_asesor DROP NOT NULL, ADD COLUMN id_trabajador bigint REFERENCES public.rrhh_trabajadores(id_trabajador);
-- Backfill exclusivamente de identidad bajo el bloqueo DDL de esta transacción.
-- No modificar el estado, importes ni snapshots de asistencia histórica.
ALTER TABLE sgi_asesores_privado.asistencias DISABLE TRIGGER trg_guard_asistencia_cerrada;
ALTER TABLE sgi_asesores_privado.asistencias DISABLE TRIGGER trg_liq_asistencia;
UPDATE sgi_asesores_privado.asistencias a SET id_trabajador=c.id_trabajador FROM sgi_asesores_privado.condiciones_laborales c WHERE c.id_condicion=a.id_condicion;
ALTER TABLE sgi_asesores_privado.asistencias ENABLE TRIGGER trg_guard_asistencia_cerrada;
ALTER TABLE sgi_asesores_privado.asistencias ENABLE TRIGGER trg_liq_asistencia;
ALTER TABLE sgi_asesores_privado.asistencias ALTER COLUMN id_trabajador SET NOT NULL, ADD CONSTRAINT asistencias_trabajador_dia_unico UNIQUE(id_trabajador,fecha);
CREATE FUNCTION sgi_asesores_privado.identidad_marcacion_rrhh() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE c sgi_asesores_privado.condiciones_laborales%ROWTYPE;
BEGIN
 SELECT * INTO STRICT c FROM sgi_asesores_privado.condiciones_laborales WHERE id_condicion=NEW.id_condicion;
 IF (NEW.id_trabajador IS NOT NULL AND NEW.id_trabajador<>c.id_trabajador) OR NEW.id_asesor IS DISTINCT FROM c.id_asesor OR c.id_horario IS NULL OR NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.jornadas j WHERE j.id_jornada=NEW.id_jornada AND j.id_trabajador=c.id_trabajador AND j.id_condicion=c.id_condicion) THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Identidad de marcación no coincide con la jornada.'; END IF;
 NEW.id_trabajador:=c.id_trabajador; RETURN NEW;
END $$;
CREATE TRIGGER trg_marcacion_identidad_rrhh BEFORE INSERT ON sgi_asesores_privado.marcaciones_asistencia FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.identidad_marcacion_rrhh();
CREATE TRIGGER trg_asistencia_identidad_rrhh BEFORE INSERT ON sgi_asesores_privado.asistencias FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.identidad_marcacion_rrhh();
INSERT INTO public.seg_permisos(codigo,modulo,recurso,accion,nombre,descripcion) VALUES('hr.attendance_self','hr','attendance','self','Marcar mi asistencia','Marcar y consultar exclusivamente la propia jornada laboral') ON CONFLICT(codigo) DO NOTHING;
INSERT INTO public.seg_roles_permisos(id_rol,id_permiso) SELECT r.id_rol,p.id_permiso FROM public.seg_roles r CROSS JOIN public.seg_permisos p WHERE r.activo AND r.codigo IN ('GERENCIA','RRHH','ASESOR','MARKETING','FINANZAS','ASESORIA_LEGAL','SUPERVISOR_COMERCIAL','ADMINISTRADOR') AND p.codigo='hr.attendance_self' ON CONFLICT(id_rol,id_permiso) DO NOTHING;
CREATE FUNCTION sgi_asesores_privado.mi_trabajador_asistencia(p_actor bigint) RETURNS bigint LANGUAGE plpgsql STABLE SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE w bigint;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'hr.attendance_self'),false) THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Permiso de asistencia requerido.'; END IF;
 SELECT t.id_trabajador INTO STRICT w FROM public.seg_usuarios u JOIN public.rrhh_trabajadores t USING(id_persona) JOIN public.cfg_estados_usuario eu USING(id_estado_usuario)
 WHERE u.id_usuario=p_actor AND eu.codigo='ACTIVO' AND eu.activo AND eu.permite_acceso AND public.fn_seguridad_acceso_laboral_permitido(u.id_persona) AND rrhh_contratos_privado.vigente(t.id_trabajador,rrhh_contratos_privado.hoy());
 RETURN w;
EXCEPTION WHEN NO_DATA_FOUND OR TOO_MANY_ROWS THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Se requiere expediente laboral vigente e identidad única.';
END $$;
CREATE FUNCTION sgi_asesores_privado.exigir_trabajador(p_actor bigint,p_trabajador bigint) RETURNS void LANGUAGE plpgsql STABLE SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure');
 IF NOT EXISTS(SELECT 1 FROM public.seg_usuarios_roles ur JOIN public.seg_roles r USING(id_rol) WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL AND r.activo AND r.codigo IN ('RRHH','GERENCIA')) OR EXISTS(SELECT 1 FROM public.seg_usuarios u JOIN public.rrhh_trabajadores t USING(id_persona) WHERE u.id_usuario=p_actor AND t.id_trabajador=p_trabajador) THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Solo RRHH o Gerencia autorizados; no se permite modificar el expediente propio.'; END IF;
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
 RETURN jsonb_build_object('fecha',hoy,'aplicaAsistencia',CASE WHEN c.id_condicion IS NULL THEN NULL ELSE c.id_horario IS NOT NULL END,'minutos',mins,'entradaProgramada',e,'salidaProgramada',s,'pausaProgramada',p,'sedesAutorizadas',coalesce((SELECT jsonb_agg(s0.nombre ORDER BY s0.nombre) FROM sgi_asesores_privado.sedes_asistencia s0 WHERE s0.activa AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.asesor_sedes_asistencia x WHERE x.id_asesor=a AND x.modo<>'TODAS' AND NOT(s0.id=ANY(x.sedes)))),'[]'::jsonb),'marcaciones',coalesce((SELECT jsonb_agg(jsonb_build_object('id',m.id,'fecha',m.fecha,'tipo',m.tipo,'hora',m.hora,'sede',s.nombre) ORDER BY m.hora DESC) FROM sgi_asesores_privado.marcaciones_asistencia m JOIN sgi_asesores_privado.sedes_asistencia s ON s.id=m.id_sede WHERE m.id_trabajador=w AND m.fecha>=hoy-30),'[]'));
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
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.asesor_sedes_asistencia x WHERE x.id_asesor=a AND x.modo<>'TODAS' AND NOT(s.id=ANY(x.sedes))) THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Sede no autorizada para el asesor.'; END IF;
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

CREATE OR REPLACE FUNCTION public.sp_asesores_control_marcaciones_v1(p_actor bigint, p_fecha date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure');
 IF p_fecha IS NULL OR p_fecha>(now() AT TIME ZONE 'America/Lima')::date THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Fecha inválida.'; END IF;
 RETURN jsonb_build_object('sedes',coalesce((SELECT jsonb_agg(to_jsonb(s) ORDER BY s.nombre) FROM sgi_asesores_privado.sedes_asistencia s),'[]'),'marcaciones',coalesce((SELECT jsonb_agg(jsonb_build_object('id',m.id,'idAsesor',m.id_asesor,'idTrabajador',m.id_trabajador,'asesor',concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno),'fecha',m.fecha,'tipo',m.tipo,'hora',m.hora,'sede',s.nombre,'distancia',m.distancia,'precision',m.precision_m,'estadoOficial',aof.estado,'minutosProgramados',j.minutos[extract(isodow FROM m.fecha)::integer],'entradaProgramada',j.entradas[extract(isodow FROM m.fecha)::integer],'salidaProgramada',j.salidas[extract(isodow FROM m.fecha)::integer],'pausaProgramada',j.pausas[extract(isodow FROM m.fecha)::integer]) ORDER BY m.hora DESC) FROM sgi_asesores_privado.marcaciones_asistencia m JOIN public.rrhh_trabajadores a USING(id_trabajador) JOIN public.core_personas p USING(id_persona) JOIN sgi_asesores_privado.sedes_asistencia s ON s.id=m.id_sede JOIN sgi_asesores_privado.jornadas j ON j.id_jornada=m.id_jornada LEFT JOIN sgi_asesores_privado.asistencias aof ON aof.id_trabajador=m.id_trabajador AND aof.fecha=m.fecha WHERE m.fecha=p_fecha),'[]'));
END $function$;

CREATE OR REPLACE FUNCTION public.sp_rrhh_asistencia_registrar_v1(p_actor bigint, p_trabajador bigint, p_fecha date, p_estado text, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE c sgi_asesores_privado.condiciones_laborales%ROWTYPE; j sgi_asesores_privado.jornadas%ROWTYPE; a sgi_asesores_privado.asistencias%ROWTYPE; mins integer; hoy date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,p_trabajador);
 PERFORM 1 FROM public.rrhh_trabajadores WHERE id_trabajador=p_trabajador FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Trabajador inexistente.'; END IF;
 IF p_fecha IS NULL OR p_fecha>hoy OR p_estado IS NULL OR p_estado NOT IN ('PRESENTE','FALTA_PENDIENTE','EXCLUIDA') OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 5 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Fecha, estado o motivo inválido.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.asistencias WHERE id_trabajador=p_trabajador AND fecha=p_fecha) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Ya existe asistencia para este día.'; END IF;
 SELECT * INTO c FROM sgi_asesores_privado.condiciones_laborales WHERE id_trabajador=p_trabajador AND desde<=p_fecha ORDER BY desde DESC LIMIT 1;
 SELECT * INTO j FROM sgi_asesores_privado.jornadas WHERE id_trabajador=p_trabajador AND desde<=p_fecha ORDER BY desde DESC LIMIT 1;
 IF c.id_condicion IS NULL OR c.id_horario IS NULL OR j.id_jornada IS NULL OR j.id_condicion<>c.id_condicion THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Falta jornada de la condición laboral vigente.'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.rrhh_trabajadores t WHERE t.id_trabajador=c.id_trabajador AND rrhh_contratos_privado.vigente(t.id_trabajador,p_fecha) AND t.fecha_ingreso<=p_fecha AND (t.fecha_cese IS NULL OR t.fecha_cese>=p_fecha)) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Fecha fuera del vínculo laboral.'; END IF;
 mins:=j.minutos[extract(isodow FROM p_fecha)::integer];
 IF mins<=0 THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Día de descanso; no corresponde registrar falta.'; END IF;
 IF p_estado<>'EXCLUIDA' AND EXISTS(SELECT 1 FROM public.rrhh_suspensiones_laborales s WHERE s.id_trabajador=c.id_trabajador AND s.fecha_aplicacion IS NOT NULL AND s.fecha_cancelacion IS NULL AND (s.fecha_inicio AT TIME ZONE 'America/Lima')::date<=p_fecha AND (s.fecha_fin AT TIME ZONE 'America/Lima')::date>=p_fecha) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Día con suspensión; registrar como excluido si corresponde.'; END IF;
 INSERT INTO sgi_asesores_privado.asistencias(id_asesor,id_trabajador,id_jornada,id_condicion,fecha,minutos_programados,sueldo_base,id_moneda,divisor_dias,estado,motivo,actor)
 VALUES(c.id_asesor,p_trabajador,j.id_jornada,c.id_condicion,p_fecha,mins,c.sueldo_mensual,c.id_moneda,j.divisor_dias,p_estado,trim(p_motivo),p_actor) RETURNING * INTO a;
 INSERT INTO sgi_asesores_privado.asistencia_eventos(id_asistencia,version,evento,datos,actor) VALUES(a.id_asistencia,a.version,'REGISTRO',to_jsonb(a),p_actor);
 RETURN jsonb_build_object('id',a.id_asistencia,'estado',a.estado);
END $function$;

CREATE OR REPLACE FUNCTION public.sp_rrhh_validar_marcaciones_v1(p_actor bigint, p_trabajador bigint, p_fecha date, p_estado text, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE ent sgi_asesores_privado.marcaciones_asistencia%ROWTYPE; sal sgi_asesores_privado.marcaciones_asistencia%ROWTYPE; res jsonb; j sgi_asesores_privado.jornadas%ROWTYPE; motivo text;
BEGIN
 PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,p_trabajador);
 IF p_estado IS DISTINCT FROM 'PRESENTE' OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 10 AND 350 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Sustento de presencia requerido.'; END IF;
 PERFORM 1 FROM public.rrhh_trabajadores WHERE id_trabajador=p_trabajador FOR UPDATE;
 SELECT * INTO ent FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_trabajador=p_trabajador AND fecha=p_fecha AND tipo='ENTRADA';
 SELECT * INTO sal FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_trabajador=p_trabajador AND fecha=p_fecha AND tipo='SALIDA';
 IF ent.id IS NULL OR sal.id IS NULL OR sal.hora<=ent.hora OR ent.id_jornada<>sal.id_jornada OR ent.id_condicion<>sal.id_condicion THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Se requiere entrada y salida compatibles.'; END IF;
 SELECT * INTO j FROM sgi_asesores_privado.jornadas WHERE id_trabajador=p_trabajador AND desde<=p_fecha ORDER BY desde DESC LIMIT 1;
 IF j.id_jornada IS DISTINCT FROM ent.id_jornada THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|La jornada cambió; requiere revisión manual.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.asistencias WHERE id_trabajador=p_trabajador AND fecha=p_fecha) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Ya existe un registro administrativo; rectifique si corresponde.'; END IF;
 motivo:='Marcaciones QR/GPS #'||ent.id||' y #'||sal.id||'. '||trim(p_motivo);
 res:=public.sp_rrhh_asistencia_registrar_v1(p_actor,p_trabajador,p_fecha,'PRESENTE',motivo);
 INSERT INTO sgi_asesores_privado.marcaciones_validaciones(id_asistencia,entrada,salida,actor) VALUES((res->>'id')::bigint,ent.id,sal.id,p_actor);
 RETURN res;
END $function$;

CREATE OR REPLACE FUNCTION public.sp_asesores_asistencia_decidir_v1(p_actor bigint, p_asistencia bigint, p_version integer, p_estado text, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE a sgi_asesores_privado.asistencias%ROWTYPE; asesor bigint; evento text;
BEGIN
 SELECT id_trabajador INTO asesor FROM sgi_asesores_privado.asistencias WHERE id_asistencia=p_asistencia;
 IF asesor IS NULL THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Registro inexistente.'; END IF;
 PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,asesor);
 PERFORM 1 FROM public.rrhh_trabajadores WHERE id_trabajador=asesor FOR UPDATE;
 SELECT * INTO a FROM sgi_asesores_privado.asistencias WHERE id_asistencia=p_asistencia FOR UPDATE;
 IF p_version IS DISTINCT FROM a.version THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Registro modificado; actualice la consulta.'; END IF;
 IF p_estado IS NULL OR p_estado NOT IN ('PRESENTE','FALTA_PENDIENTE','JUSTIFICADA','INJUSTIFICADA','EXCLUIDA') OR p_estado=a.estado OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 10 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Decisión o sustento inválido.'; END IF;
 IF p_estado IN ('JUSTIFICADA','INJUSTIFICADA') AND a.estado<>'FALTA_PENDIENTE' THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Primero debe existir una falta pendiente de evaluación.'; END IF;
 evento:=CASE WHEN a.estado='FALTA_PENDIENTE' AND p_estado IN ('JUSTIFICADA','INJUSTIFICADA') THEN 'EVALUACION' ELSE 'RECTIFICACION' END;
 UPDATE sgi_asesores_privado.asistencias SET estado=p_estado,justificacion=trim(p_motivo),descuento_propuesto=CASE WHEN p_estado='INJUSTIFICADA' THEN round(sueldo_base/divisor_dias,2) ELSE 0 END,version=version+1,actor=p_actor,actualizado_en=now() WHERE id_asistencia=p_asistencia RETURNING * INTO a;
 INSERT INTO sgi_asesores_privado.asistencia_eventos(id_asistencia,version,evento,datos,actor) VALUES(a.id_asistencia,a.version,evento,to_jsonb(a),p_actor);
 RETURN jsonb_build_object('id',a.id_asistencia,'estado',a.estado,'descuentoPropuesto',a.descuento_propuesto);
END $function$;

CREATE OR REPLACE FUNCTION public.sp_rrhh_asistencia_listar_v1(p_actor bigint, p_desde date, p_hasta date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure');
 IF p_desde IS NULL OR p_hasta IS NULL OR p_hasta<p_desde OR p_hasta-p_desde>92 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Rango máximo 93 días.'; END IF;
 RETURN jsonb_build_object(
 'trabajadores',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.nombre) FROM (
 SELECT a.id_trabajador id,concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno) nombre,a.codigo, c.desde "condicionDesde", c.id_condicion "idCondicion",h.nombre horario,
 coalesce((SELECT jsonb_agg(jsonb_build_object('id',j.id_jornada,'desde',j.desde,'minutos',j.minutos,'entradas',j.entradas,'salidas',j.salidas,'pausas',j.pausas,'origen',j.origen,'revisiones',coalesce((SELECT jsonb_agg(jsonb_build_object('id',r.id,'fecha',r.fecha,'responsable',sgi_asesores_privado.nombre_actor(r.actor),'datos',r.datos) ORDER BY r.id DESC) FROM sgi_asesores_privado.jornadas_revisiones r WHERE r.id_jornada=j.id_jornada),'[]'::jsonb),'divisor',j.divisor_dias,'idCondicion',j.id_condicion,'motivo',j.motivo,'responsable',sgi_asesores_privado.nombre_actor(j.actor)) ORDER BY j.desde DESC) FROM sgi_asesores_privado.jornadas j WHERE j.id_trabajador=a.id_trabajador),'[]'::jsonb) jornadas
 FROM public.rrhh_trabajadores a JOIN public.core_personas p USING(id_persona) JOIN public.cfg_estados_trabajador et USING(id_estado_trabajador) JOIN public.cfg_tipos_vinculo_laboral v USING(id_tipo_vinculo_laboral)
 LEFT JOIN LATERAL(SELECT * FROM sgi_asesores_privado.condiciones_laborales l WHERE l.id_trabajador=a.id_trabajador AND l.desde<=(now() AT TIME ZONE 'America/Lima')::date ORDER BY l.desde DESC LIMIT 1)c ON true
 LEFT JOIN public.rrhh_horarios h ON h.id_horario=c.id_horario WHERE p.activo AND et.codigo='ACTIVO' AND et.activo AND v.codigo IN ('PLANILLA','PRACTICAS') AND (c.id_condicion IS NULL OR c.id_horario IS NOT NULL)) x),'[]'::jsonb),
 'registros',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.fecha DESC,x.id DESC) FROM (
 SELECT a.id_asistencia id,a.id_trabajador "idTrabajador",concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno) asesor,a.fecha,a.estado,a.minutos_programados minutos,a.sueldo_base sueldo,trim(m.codigo) moneda,a.divisor_dias divisor,a.motivo,a.justificacion,a.descuento_propuesto descuento,a.version,sgi_asesores_privado.nombre_actor(a.actor) responsable,
 coalesce((SELECT jsonb_agg(jsonb_build_object('version',e.version,'evento',e.evento,'estado',e.datos->>'estado','motivo',coalesce(e.datos->>'justificacion',e.datos->>'motivo'),'descuento',e.datos->'descuento_propuesto','responsable',sgi_asesores_privado.nombre_actor(e.actor),'fecha',e.fecha) ORDER BY e.version) FROM sgi_asesores_privado.asistencia_eventos e WHERE e.id_asistencia=a.id_asistencia),'[]'::jsonb) historial
 FROM sgi_asesores_privado.asistencias a JOIN public.rrhh_trabajadores ca USING(id_trabajador) JOIN public.core_personas p USING(id_persona) JOIN public.cfg_monedas m ON m.id_moneda=a.id_moneda WHERE a.fecha BETWEEN p_desde AND p_hasta) x),'[]'::jsonb));
END $function$;

CREATE OR REPLACE FUNCTION public.sp_rrhh_jornada_v1(p_actor bigint, p_trabajador bigint, p_desde date, p_minutos integer[], p_entradas integer[], p_salidas integer[], p_pausas integer[], p_divisor integer, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE res jsonb; j sgi_asesores_privado.jornadas%ROWTYPE; c sgi_asesores_privado.condiciones_laborales%ROWTYPE;
BEGIN
 PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,p_trabajador);
 IF p_desde IS NULL OR p_desde<(now() AT TIME ZONE 'America/Lima')::date OR p_divisor IS NULL OR p_divisor NOT BETWEEN 1 AND 31 OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 10 AND 500 OR NOT sgi_asesores_privado.horario_jornada_valido(p_minutos,p_entradas,p_salidas,p_pausas) THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Revise vigencia, horario, divisor y sustento.'; END IF;
 PERFORM 1 FROM public.rrhh_trabajadores t JOIN public.cfg_estados_trabajador e USING(id_estado_trabajador) WHERE t.id_trabajador=p_trabajador AND e.codigo='ACTIVO' AND e.activo FOR UPDATE OF t;
 IF NOT FOUND OR NOT rrhh_contratos_privado.vigente(p_trabajador,p_desde) THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Trabajador o contrato no vigente en la fecha.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_trabajador=p_trabajador AND fecha>=p_desde) OR EXISTS(SELECT 1 FROM sgi_asesores_privado.asistencias WHERE id_trabajador=p_trabajador AND fecha>=p_desde) OR EXISTS(SELECT 1 FROM sgi_asesores_privado.jornadas WHERE id_trabajador=p_trabajador AND desde>p_desde) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|El trabajador % tiene marcaciones, asistencia o jornadas futuras; no se modificó el horario.',p_trabajador; END IF;
 SELECT * INTO c FROM sgi_asesores_privado.condiciones_laborales WHERE id_trabajador=p_trabajador AND desde<=p_desde ORDER BY desde DESC LIMIT 1;
 IF c.id_condicion IS NULL OR c.id_horario IS NULL THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|El trabajador % no tiene condición laboral vigente.',p_trabajador; END IF;
 SELECT * INTO j FROM sgi_asesores_privado.jornadas WHERE id_trabajador=p_trabajador AND desde=p_desde;
 IF j.id_jornada IS NOT NULL THEN
  -- Solo la misma vigencia sin evidencias puede rectificarse; se conserva la imagen anterior.
  INSERT INTO sgi_asesores_privado.jornadas_revisiones(id_jornada,datos,actor) VALUES(j.id_jornada,to_jsonb(j),p_actor);
  UPDATE sgi_asesores_privado.jornadas SET id_condicion=c.id_condicion,id_asesor=c.id_asesor,minutos=p_minutos,entradas=p_entradas,salidas=p_salidas,pausas=p_pausas,divisor_dias=p_divisor,motivo=trim(p_motivo),actor=p_actor,origen='INDIVIDUAL' WHERE id_jornada=j.id_jornada;
  RETURN jsonb_build_object('id',j.id_jornada);
 END IF;
 INSERT INTO sgi_asesores_privado.jornadas(id_asesor,id_trabajador,id_condicion,desde,minutos,entradas,salidas,pausas,divisor_dias,motivo,actor,origen)
 VALUES(c.id_asesor,p_trabajador,c.id_condicion,p_desde,p_minutos,p_entradas,p_salidas,p_pausas,p_divisor,trim(p_motivo),p_actor,'INDIVIDUAL') RETURNING * INTO j;
 RETURN jsonb_build_object('id',j.id_jornada);
END $function$;

CREATE OR REPLACE FUNCTION public.sp_rrhh_jornada_global_v1(p_actor bigint, p_trabajadores bigint[], p_desde date, p_minutos integer[], p_entradas integer[], p_salidas integer[], p_pausas integer[], p_divisor integer, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE a bigint; res jsonb; anterior text; cantidad integer:=0;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure');
 IF p_trabajadores IS NULL OR array_ndims(p_trabajadores) IS DISTINCT FROM 1 OR array_lower(p_trabajadores,1) IS DISTINCT FROM 1 OR cardinality(p_trabajadores) NOT BETWEEN 1 AND 500 OR array_position(p_trabajadores,NULL) IS NOT NULL OR NOT(0<ALL(p_trabajadores)) OR (SELECT count(DISTINCT x) FROM unnest(p_trabajadores) x)<>cardinality(p_trabajadores) THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Selecciona entre 1 y 500 trabajadores sin duplicados.'; END IF;
 -- Orden fijo de bloqueos; la llamada es una única transacción.
 FOR a IN SELECT x FROM unnest(p_trabajadores) x ORDER BY x LOOP
  PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,a);
  PERFORM 1 FROM public.rrhh_trabajadores WHERE id_trabajador=a FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Trabajador % inexistente.',a; END IF;
  SELECT origen INTO anterior FROM sgi_asesores_privado.jornadas WHERE id_trabajador=a AND desde<=p_desde ORDER BY desde DESC LIMIT 1;
  IF anterior='INDIVIDUAL' THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|El trabajador % tiene un horario individual protegido. Actualiza la selección.',a; END IF;
  res:=public.sp_rrhh_jornada_v1(p_actor,a,p_desde,p_minutos,p_entradas,p_salidas,p_pausas,p_divisor,p_motivo);
  UPDATE sgi_asesores_privado.jornadas SET origen='GLOBAL' WHERE id_jornada=(res->>'id')::bigint;
  cantidad:=cantidad+1;
 END LOOP;
 RETURN jsonb_build_object('cantidad',cantidad);
END $function$;

CREATE OR REPLACE FUNCTION public.sp_asesores_asistencia_registrar_v1(p_actor bigint,p_asesor bigint,p_fecha date,p_estado text,p_motivo text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE w bigint;
BEGIN
 SELECT c.id_trabajador INTO w FROM sgi_asesores_privado.condiciones_laborales c WHERE c.id_asesor=p_asesor AND c.desde<=p_fecha ORDER BY c.desde DESC LIMIT 1;
 IF w IS NULL THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Falta condición laboral.'; END IF;
 RETURN public.sp_rrhh_asistencia_registrar_v1(p_actor,w,p_fecha,p_estado,p_motivo);
END $$;
REVOKE ALL ON FUNCTION sgi_asesores_privado.mi_trabajador_asistencia(bigint),sgi_asesores_privado.exigir_trabajador(bigint,bigint),sgi_asesores_privado.identidad_marcacion_rrhh() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.sp_rrhh_asistencia_registrar_v1(bigint,bigint,date,text,text),public.sp_rrhh_validar_marcaciones_v1(bigint,bigint,date,text,text),public.sp_rrhh_asistencia_listar_v1(bigint,date,date),public.sp_rrhh_jornada_v1(bigint,bigint,date,integer[],integer[],integer[],integer[],integer,text),public.sp_rrhh_jornada_global_v1(bigint,bigint[],date,integer[],integer[],integer[],integer[],integer,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_rrhh_asistencia_registrar_v1(bigint,bigint,date,text,text),public.sp_rrhh_validar_marcaciones_v1(bigint,bigint,date,text,text),public.sp_rrhh_asistencia_listar_v1(bigint,date,date),public.sp_rrhh_jornada_v1(bigint,bigint,date,integer[],integer[],integer[],integer[],integer,text),public.sp_rrhh_jornada_global_v1(bigint,bigint[],date,integer[],integer[],integer[],integer[],integer,text) TO sigi_app_user,sgi_backend_user,service_role;
COMMIT;
