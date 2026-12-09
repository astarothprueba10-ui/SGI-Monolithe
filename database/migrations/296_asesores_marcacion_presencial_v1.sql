-- Marcaciones presenciales: evidencia independiente de asistencia económica.
INSERT INTO public.seg_permisos(codigo,modulo,recurso,accion,nombre,descripcion)
VALUES ('advisors.attendance_self','advisors','attendance','self','Marcar mi asistencia','Registro presencial individual de entrada y salida')
ON CONFLICT(codigo) DO NOTHING;
INSERT INTO public.seg_roles_permisos(id_rol,id_permiso)
SELECT r.id_rol,p.id_permiso FROM public.seg_roles r CROSS JOIN public.seg_permisos p WHERE r.codigo='ASESOR' AND r.activo AND p.codigo='advisors.attendance_self'
ON CONFLICT(id_rol,id_permiso) DO NOTHING;
ALTER TABLE public.seg_mfa_comercial DROP CONSTRAINT seg_mfa_comercial_accion_check;
ALTER TABLE public.seg_mfa_comercial ADD CONSTRAINT seg_mfa_comercial_accion_check CHECK (accion='ASESOR_SEDE' OR (((accion)::text = ANY ((ARRAY['MATRIZ'::character varying, 'TARIFA'::character varying, 'DISPONIBILIDAD'::character varying, 'IMPORTACION'::character varying, 'PUBLICACION'::character varying, 'ETAPAS'::character varying, 'ASIGNACION'::character varying, 'MANZANA'::character varying, 'ASESOR_POLITICA'::character varying, 'ASESOR_LABORAL'::character varying, 'ASESOR_ALTA'::character varying, 'ASESOR_TASAS'::character varying, 'ASESOR_APROBAR'::character varying, 'ASESOR_REGULARIZAR'::character varying, 'ASESOR_ACTIVAR'::character varying, 'ASESOR_RECUPERAR'::character varying, 'ASESOR_JORNADA'::character varying, 'ASESOR_ASISTENCIA'::character varying, 'ASESOR_JUSTIFICAR'::character varying, 'ASESOR_BONO'::character varying, 'ASESOR_BONO_ANULAR'::character varying, 'ASESOR_LIQ_REVISAR'::character varying, 'ASESOR_LIQ_APROBAR'::character varying, 'ASESOR_LIQ_ANULAR'::character varying, 'ASESOR_FIN_REGISTRAR'::character varying, 'ASESOR_FIN_CONFIRMAR'::character varying, 'ASESOR_FIN_RECHAZAR'::character varying, 'ASESOR_FIN_CUENTA'::character varying])::text[]))));
CREATE TABLE sgi_asesores_privado.sedes_asistencia(
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,nombre text NOT NULL UNIQUE CHECK(length(trim(nombre)) BETWEEN 3 AND 120),lat numeric(9,6) NOT NULL CHECK(lat BETWEEN -90 AND 90),lon numeric(9,6) NOT NULL CHECK(lon BETWEEN -180 AND 180),
 radio integer NOT NULL CHECK(radio BETWEEN 30 AND 200),precision_max integer NOT NULL CHECK(precision_max BETWEEN 10 AND 80 AND precision_max<=radio),activa boolean NOT NULL DEFAULT true,
 actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),fecha timestamptz NOT NULL DEFAULT clock_timestamp(),motivo text NOT NULL CHECK(length(trim(motivo)) BETWEEN 10 AND 500));
CREATE TABLE sgi_asesores_privado.sedes_asistencia_eventos(
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,id_sede bigint NOT NULL REFERENCES sgi_asesores_privado.sedes_asistencia(id),datos jsonb NOT NULL,actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),fecha timestamptz NOT NULL DEFAULT clock_timestamp());
CREATE TABLE sgi_asesores_privado.qr_asistencia(
 huella text PRIMARY KEY CHECK(huella ~ '^[a-f0-9]{64}$'),id_sede bigint NOT NULL REFERENCES sgi_asesores_privado.sedes_asistencia(id),actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 emitido timestamptz NOT NULL,vence timestamptz NOT NULL CHECK(vence>emitido),CHECK(vence<=emitido+interval '30 seconds'));
CREATE INDEX qr_asistencia_vence ON sgi_asesores_privado.qr_asistencia(vence);
CREATE TABLE sgi_asesores_privado.marcaciones_asistencia(
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,id_asesor bigint NOT NULL REFERENCES public.com_asesores(id_asesor),id_sede bigint NOT NULL REFERENCES sgi_asesores_privado.sedes_asistencia(id),id_jornada bigint NOT NULL REFERENCES sgi_asesores_privado.jornadas(id_jornada),id_condicion bigint NOT NULL REFERENCES sgi_asesores_privado.condiciones_laborales(id_condicion),
 actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),fecha date NOT NULL,tipo text NOT NULL CHECK(tipo IN ('ENTRADA','SALIDA')),hora timestamptz NOT NULL,distancia numeric(8,2) NOT NULL CHECK(distancia>=0),precision_m numeric(8,2) NOT NULL CHECK(precision_m>0),radio integer NOT NULL,qr_huella text NOT NULL,
 UNIQUE(id_asesor,fecha,tipo), CHECK(fecha=(hora AT TIME ZONE 'America/Lima')::date));
CREATE INDEX marcaciones_fecha ON sgi_asesores_privado.marcaciones_asistencia(fecha,id_asesor);
ALTER TABLE sgi_asesores_privado.sedes_asistencia ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_asesores_privado.sedes_asistencia_eventos ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_asesores_privado.qr_asistencia ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_asesores_privado.marcaciones_asistencia ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_asesores_privado.sedes_asistencia,sgi_asesores_privado.sedes_asistencia_eventos,sgi_asesores_privado.qr_asistencia,sgi_asesores_privado.marcaciones_asistencia FROM PUBLIC,anon,authenticated;
CREATE FUNCTION sgi_asesores_privado.distancia_asistencia(p_lat numeric,p_lon numeric,s_lat numeric,s_lon numeric) RETURNS numeric
LANGUAGE sql IMMUTABLE STRICT SET search_path TO 'pg_catalog','pg_temp' AS $$
 SELECT (6371000*2*asin(sqrt(least(1.0,greatest(0.0,power(sin(radians((p_lat-s_lat)::double precision)/2),2)+cos(radians(s_lat::double precision))*cos(radians(p_lat::double precision))*power(sin(radians((p_lon-s_lon)::double precision)/2),2))))))::numeric
$$;
CREATE FUNCTION sgi_asesores_privado.validar_gps(s sgi_asesores_privado.sedes_asistencia,p_lat numeric,p_lon numeric,p_precision numeric) RETURNS numeric
LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE d numeric;
BEGIN
 IF NOT s.activa OR p_lat IS NULL OR p_lon IS NULL OR p_precision IS NULL OR NOT(p_lat BETWEEN -90 AND 90 AND p_lon BETWEEN -180 AND 180 AND p_precision>=1 AND p_precision<=s.precision_max) THEN RAISE EXCEPTION 'ASESOR_INVALIDO|GPS no disponible o precisión insuficiente.'; END IF;
 d:=sgi_asesores_privado.distancia_asistencia(p_lat,p_lon,s.lat,s.lon);
 IF d+p_precision>s.radio THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Ubicación fuera de sede o margen de precisión insuficiente.'; END IF;
 RETURN round(d,2);
END $$;
CREATE FUNCTION sgi_asesores_privado.mi_asesor_asistencia(p_actor bigint) RETURNS bigint
LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE a bigint;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.attendance_self');
 SELECT ca.id_asesor INTO STRICT a FROM public.seg_usuarios u JOIN public.com_asesores ca USING(id_persona) JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor) JOIN public.sp_listar_asesores() o ON o.id_asesor=ca.id_asesor WHERE u.id_usuario=p_actor AND t.codigo='INTERNO';
 RETURN a;
EXCEPTION WHEN NO_DATA_FOUND OR TOO_MANY_ROWS THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Solo asesor interno operativo con identidad única.';
END $$;
CREATE FUNCTION public.sp_asesores_sede_v1(p_actor bigint,p_id bigint,p_nombre text,p_lat numeric,p_lon numeric,p_radio integer,p_precision integer,p_activa boolean,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE s sgi_asesores_privado.sedes_asistencia%ROWTYPE;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 IF p_nombre IS NULL OR length(trim(p_nombre)) NOT BETWEEN 3 AND 120 OR p_lat IS NULL OR p_lon IS NULL OR NOT(p_lat BETWEEN -90 AND 90 AND p_lon BETWEEN -180 AND 180) OR p_radio IS NULL OR p_radio NOT BETWEEN 30 AND 200 OR p_precision IS NULL OR p_precision NOT BETWEEN 10 AND 80 OR p_precision>p_radio OR p_activa IS NULL OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 10 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Configuración de sede inválida.'; END IF;
 IF p_id IS NULL THEN INSERT INTO sgi_asesores_privado.sedes_asistencia(nombre,lat,lon,radio,precision_max,activa,actor,motivo) VALUES(trim(p_nombre),p_lat,p_lon,p_radio,p_precision,p_activa,p_actor,trim(p_motivo)) RETURNING * INTO s;
 ELSE UPDATE sgi_asesores_privado.sedes_asistencia SET nombre=trim(p_nombre),lat=p_lat,lon=p_lon,radio=p_radio,precision_max=p_precision,activa=p_activa,actor=p_actor,fecha=clock_timestamp(),motivo=trim(p_motivo) WHERE id=p_id RETURNING * INTO s; IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Sede inexistente.'; END IF;
 DELETE FROM sgi_asesores_privado.qr_asistencia WHERE id_sede=p_id;
 END IF;
 INSERT INTO sgi_asesores_privado.sedes_asistencia_eventos(id_sede,datos,actor) VALUES(s.id,to_jsonb(s),p_actor);
 RETURN jsonb_build_object('id',s.id);
END $$;
CREATE FUNCTION public.sp_asesores_qr_v1(p_actor bigint,p_sede bigint,p_lat numeric,p_lon numeric,p_precision numeric) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE s sgi_asesores_privado.sedes_asistencia%ROWTYPE; codigo text; ahora timestamptz:=clock_timestamp();
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure');
 SELECT * INTO s FROM sgi_asesores_privado.sedes_asistencia WHERE id=p_sede AND activa FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Sede no habilitada.'; END IF;
 PERFORM sgi_asesores_privado.validar_gps(s,p_lat,p_lon,p_precision);
 PERFORM pg_advisory_xact_lock(hashtextextended('qr-asistencia:'||p_actor||':'||p_sede,0));
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.qr_asistencia WHERE actor=p_actor AND id_sede=p_sede AND emitido>ahora-interval '5 seconds') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Espere antes de renovar el QR.'; END IF;
 DELETE FROM sgi_asesores_privado.qr_asistencia WHERE vence<ahora-interval '1 minute';
 codigo:=replace(gen_random_uuid()::text,'-','')||replace(gen_random_uuid()::text,'-','');
 INSERT INTO sgi_asesores_privado.qr_asistencia VALUES(encode(sha256(convert_to(codigo,'UTF8')),'hex'),s.id,p_actor,ahora,ahora+interval '30 seconds');
 RETURN jsonb_build_object('codigo',codigo,'vence',ahora+interval '30 seconds','sede',s.nombre);
END $$;
CREATE FUNCTION public.sp_asesores_marcar_v1(p_actor bigint,p_codigo text,p_tipo text,p_lat numeric,p_lon numeric,p_precision numeric) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE a bigint; q sgi_asesores_privado.qr_asistencia%ROWTYPE;s sgi_asesores_privado.sedes_asistencia%ROWTYPE;c sgi_asesores_privado.condiciones_laborales%ROWTYPE;j sgi_asesores_privado.jornadas%ROWTYPE; ahora timestamptz;hoy date;d numeric;mid bigint;hentrada timestamptz;
BEGIN
 a:=sgi_asesores_privado.mi_asesor_asistencia(p_actor);
 IF p_codigo IS NULL OR p_codigo !~ '^[a-f0-9]{64}$' OR p_tipo IS NULL OR p_tipo NOT IN ('ENTRADA','SALIDA') THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Marcación inválida.'; END IF;
 PERFORM 1 FROM public.com_asesores WHERE id_asesor=a FOR UPDATE;
 ahora:=clock_timestamp();hoy:=(ahora AT TIME ZONE 'America/Lima')::date;
 SELECT * INTO q FROM sgi_asesores_privado.qr_asistencia WHERE huella=encode(sha256(convert_to(p_codigo,'UTF8')),'hex');
 IF NOT FOUND OR q.vence<=ahora OR q.emitido>ahora OR NOT public.fn_usuario_tiene_permiso_seguridad(q.actor,'advisors.labor_configure') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|QR vencido o no autorizado.'; END IF;
 SELECT * INTO s FROM sgi_asesores_privado.sedes_asistencia WHERE id=q.id_sede AND activa FOR SHARE;
 IF NOT FOUND OR s.fecha>q.emitido THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Sede modificada o deshabilitada.'; END IF;
 d:=sgi_asesores_privado.validar_gps(s,p_lat,p_lon,p_precision);
 SELECT * INTO c FROM sgi_asesores_privado.condiciones_laborales WHERE id_asesor=a AND desde<=hoy ORDER BY desde DESC LIMIT 1;
 SELECT * INTO j FROM sgi_asesores_privado.jornadas WHERE id_asesor=a AND desde<=hoy ORDER BY desde DESC LIMIT 1;
 IF c.id_condicion IS NULL OR j.id_jornada IS NULL OR j.id_condicion<>c.id_condicion OR j.minutos[extract(isodow FROM hoy)::integer]<=0 THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Sin jornada vigente programada.'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.rrhh_trabajadores t WHERE t.id_trabajador=c.id_trabajador AND t.fecha_ingreso<=hoy AND (t.fecha_cese IS NULL OR t.fecha_cese>=hoy)) OR EXISTS(SELECT 1 FROM public.rrhh_suspensiones_laborales t WHERE t.id_trabajador=c.id_trabajador AND t.fecha_aplicacion IS NOT NULL AND t.fecha_cancelacion IS NULL AND (t.fecha_inicio AT TIME ZONE 'America/Lima')::date<=hoy AND (t.fecha_fin AT TIME ZONE 'America/Lima')::date>=hoy) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Vínculo laboral no habilitado.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones l WHERE l.id_asesor=a AND hoy BETWEEN l.periodo AND l.hasta AND l.estado IN ('PAGADA','LIQUIDADA_SIN_PAGO')) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Periodo cerrado.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_asesor=a AND fecha=hoy AND tipo=p_tipo) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Marcación ya registrada.'; END IF;
 IF p_tipo='SALIDA' THEN SELECT hora INTO hentrada FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_asesor=a AND fecha=hoy AND tipo='ENTRADA'; IF hentrada IS NULL OR ahora<=hentrada OR EXISTS(SELECT 1 FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_asesor=a AND fecha=hoy AND qr_huella=q.huella) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Salida requiere entrada y un QR nuevo.'; END IF; END IF;
 INSERT INTO sgi_asesores_privado.marcaciones_asistencia(id_asesor,id_sede,id_jornada,id_condicion,actor,fecha,tipo,hora,distancia,precision_m,radio,qr_huella) VALUES(a,s.id,j.id_jornada,c.id_condicion,p_actor,hoy,p_tipo,ahora,d,round(p_precision,2),s.radio,q.huella) RETURNING id INTO mid;
 RETURN jsonb_build_object('id',mid,'hora',ahora,'tipo',p_tipo,'sede',s.nombre);
END $$;
CREATE FUNCTION public.sp_asesores_mi_asistencia_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE a bigint;hoy date:=(now() AT TIME ZONE 'America/Lima')::date;mins integer;
BEGIN
 a:=sgi_asesores_privado.mi_asesor_asistencia(p_actor);
 SELECT j.minutos[extract(isodow FROM hoy)::integer] INTO mins FROM sgi_asesores_privado.jornadas j WHERE j.id_asesor=a AND j.desde<=hoy AND j.id_condicion=(SELECT id_condicion FROM sgi_asesores_privado.condiciones_laborales WHERE id_asesor=a AND desde<=hoy ORDER BY desde DESC LIMIT 1) ORDER BY j.desde DESC LIMIT 1;
 RETURN jsonb_build_object('fecha',hoy,'minutos',mins,'marcaciones',coalesce((SELECT jsonb_agg(jsonb_build_object('id',m.id,'fecha',m.fecha,'tipo',m.tipo,'hora',m.hora,'sede',s.nombre) ORDER BY m.hora DESC) FROM sgi_asesores_privado.marcaciones_asistencia m JOIN sgi_asesores_privado.sedes_asistencia s ON s.id=m.id_sede WHERE m.id_asesor=a AND m.fecha>=hoy-30),'[]'));
END $$;
CREATE FUNCTION public.sp_asesores_control_marcaciones_v1(p_actor bigint,p_fecha date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure');
 IF p_fecha IS NULL OR p_fecha>(now() AT TIME ZONE 'America/Lima')::date THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Fecha inválida.'; END IF;
 RETURN jsonb_build_object('sedes',coalesce((SELECT jsonb_agg(to_jsonb(s) ORDER BY s.nombre) FROM sgi_asesores_privado.sedes_asistencia s),'[]'),'marcaciones',coalesce((SELECT jsonb_agg(jsonb_build_object('id',m.id,'idAsesor',m.id_asesor,'asesor',concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno),'fecha',m.fecha,'tipo',m.tipo,'hora',m.hora,'sede',s.nombre,'distancia',m.distancia,'precision',m.precision_m) ORDER BY m.hora DESC) FROM sgi_asesores_privado.marcaciones_asistencia m JOIN public.com_asesores a USING(id_asesor) JOIN public.core_personas p USING(id_persona) JOIN sgi_asesores_privado.sedes_asistencia s ON s.id=m.id_sede WHERE m.fecha=p_fecha),'[]'));
END $$;
REVOKE ALL ON FUNCTION public.sp_asesores_sede_v1(bigint,bigint,text,numeric,numeric,integer,integer,boolean,text),public.sp_asesores_qr_v1(bigint,bigint,numeric,numeric,numeric),public.sp_asesores_marcar_v1(bigint,text,text,numeric,numeric,numeric),public.sp_asesores_mi_asistencia_v1(bigint),public.sp_asesores_control_marcaciones_v1(bigint,date),sgi_asesores_privado.mi_asesor_asistencia(bigint),sgi_asesores_privado.validar_gps(sgi_asesores_privado.sedes_asistencia,numeric,numeric,numeric),sgi_asesores_privado.distancia_asistencia(numeric,numeric,numeric,numeric) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_asesores_sede_v1(bigint,bigint,text,numeric,numeric,integer,integer,boolean,text),public.sp_asesores_qr_v1(bigint,bigint,numeric,numeric,numeric),public.sp_asesores_marcar_v1(bigint,text,text,numeric,numeric,numeric),public.sp_asesores_mi_asistencia_v1(bigint),public.sp_asesores_control_marcaciones_v1(bigint,date) TO sigi_app_user,sgi_backend_user,service_role;

-- Conteo completo para no ocultar pendientes fuera de las primeras 100 ventas.
CREATE OR REPLACE FUNCTION public.sp_asesores_revision_motor_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE control sgi_asesores_privado.motor%ROWTYPE;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 SELECT * INTO control FROM sgi_asesores_privado.motor WHERE unico;
 RETURN jsonb_build_object('motor',to_jsonb(control),'historicasPendientes',(SELECT count(*) FROM public.ven_ventas v JOIN public.cfg_estados_venta ev USING(id_estado_venta) LEFT JOIN sgi_asesores_privado.evaluaciones_venta e USING(id_venta) WHERE ev.codigo='CONTRATADA' AND (control.corte IS NULL OR v.fecha_creacion<control.corte) AND coalesce(e.estado,'PENDIENTE') NOT IN ('GENERADA','SIN_COMISION')),'ventas',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x."idVenta" DESC) FROM (
 SELECT v.id_venta "idVenta",v.codigo,v.precio_venta precio,m.codigo modalidad,trim(mon.codigo) moneda,
 (control.corte IS NULL OR v.fecha_creacion<control.corte) historica,
 e.estado "estadoEvaluacion",
 CASE WHEN e.estado IN ('GENERADA','SIN_COMISION') THEN e.detalle ELSE sgi_asesores_privado.previsualizar(v.id_venta,NOT control.habilitado OR v.fecha_creacion<control.corte) END evaluacion,
 encode(sha256(convert_to(sgi_asesores_privado.previsualizar(v.id_venta,NOT control.habilitado OR v.fecha_creacion<control.corte)::text,'UTF8')),'hex') huella,
 EXISTS(SELECT 1 FROM public.com_comisiones c JOIN public.com_ventas_asesores va USING(id_venta_asesor) WHERE va.id_venta=v.id_venta) "conComision"
 FROM public.ven_ventas v JOIN public.cfg_estados_venta ev USING(id_estado_venta) JOIN public.cfg_modalidades_venta m USING(id_modalidad_venta) JOIN public.cfg_monedas mon USING(id_moneda)
 LEFT JOIN sgi_asesores_privado.evaluaciones_venta e USING(id_venta)
 WHERE ev.codigo='CONTRATADA' AND (control.corte IS NULL OR v.fecha_creacion<control.corte) ORDER BY (coalesce(e.estado,'PENDIENTE') IN ('GENERADA','SIN_COMISION')),v.id_venta DESC LIMIT 100) x),'[]'::jsonb));
END $function$
;
