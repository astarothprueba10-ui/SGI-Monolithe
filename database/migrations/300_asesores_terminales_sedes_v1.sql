-- Terminales por sede. La autorización administrativa nunca sustituye el GPS del asesor.
CREATE TABLE sgi_asesores_privado.terminales_asistencia(
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_sede bigint NOT NULL REFERENCES sgi_asesores_privado.sedes_asistencia(id),
 nombre text NOT NULL CHECK(length(trim(nombre)) BETWEEN 3 AND 120),
 huella text NOT NULL UNIQUE CHECK(huella ~ '^[a-f0-9]{64}$'),
 activo boolean NOT NULL DEFAULT true,
 actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 creado timestamptz NOT NULL DEFAULT clock_timestamp(),
 motivo text NOT NULL CHECK(length(trim(motivo)) BETWEEN 10 AND 500),
 revocado_en timestamptz, revocado_por bigint REFERENCES public.seg_usuarios(id_usuario),
 motivo_revocacion text,
 CHECK((activo AND revocado_en IS NULL AND revocado_por IS NULL) OR (NOT activo AND revocado_en IS NOT NULL AND revocado_por IS NOT NULL AND length(trim(motivo_revocacion)) BETWEEN 10 AND 500))
);
CREATE INDEX terminales_asistencia_sede ON sgi_asesores_privado.terminales_asistencia(id_sede);
CREATE TABLE sgi_asesores_privado.asesor_sedes_asistencia(
 id_asesor bigint PRIMARY KEY REFERENCES public.com_asesores(id_asesor),
 modo text NOT NULL CHECK(modo IN ('TODAS','FIJA','MULTIPLE')),
 sedes bigint[] NOT NULL,
 actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 fecha timestamptz NOT NULL DEFAULT clock_timestamp(),
 motivo text NOT NULL CHECK(length(trim(motivo)) BETWEEN 10 AND 500),
 CHECK((modo='TODAS' AND cardinality(sedes)=0) OR (modo='FIJA' AND cardinality(sedes)=1) OR (modo='MULTIPLE' AND cardinality(sedes)>=2))
);
CREATE TABLE sgi_asesores_privado.asesor_sedes_asistencia_eventos(
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_asesor bigint NOT NULL REFERENCES public.com_asesores(id_asesor),
 datos jsonb NOT NULL, actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 fecha timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE sgi_asesores_privado.terminales_asistencia ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_asesores_privado.asesor_sedes_asistencia ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_asesores_privado.asesor_sedes_asistencia_eventos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_asesores_privado.terminales_asistencia,sgi_asesores_privado.asesor_sedes_asistencia,sgi_asesores_privado.asesor_sedes_asistencia_eventos FROM PUBLIC,anon,authenticated;
ALTER TABLE sgi_asesores_privado.qr_asistencia ADD COLUMN id_terminal bigint REFERENCES sgi_asesores_privado.terminales_asistencia(id);
ALTER TABLE sgi_asesores_privado.marcaciones_asistencia ADD COLUMN id_terminal bigint REFERENCES sgi_asesores_privado.terminales_asistencia(id);
CREATE INDEX qr_asistencia_terminal_emitido ON sgi_asesores_privado.qr_asistencia(id_terminal,emitido DESC);

CREATE FUNCTION public.sp_asesores_terminal_alta_v1(p_actor bigint,p_sede bigint,p_nombre text,p_huella text,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE t bigint;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 IF p_nombre IS NULL OR length(trim(p_nombre)) NOT BETWEEN 3 AND 120 OR p_huella IS NULL OR p_huella !~ '^[a-f0-9]{64}$' OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 10 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Terminal inválido.'; END IF;
 PERFORM 1 FROM sgi_asesores_privado.sedes_asistencia WHERE id=p_sede AND activa FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Sede no habilitada.'; END IF;
 INSERT INTO sgi_asesores_privado.terminales_asistencia(id_sede,nombre,huella,actor,motivo) VALUES(p_sede,trim(p_nombre),p_huella,p_actor,trim(p_motivo)) RETURNING id INTO t;
 RETURN jsonb_build_object('id',t);
END $$;

CREATE FUNCTION public.sp_asesores_terminal_revocar_v1(p_actor bigint,p_terminal bigint,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 IF p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 10 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Sustento inválido.'; END IF;
 UPDATE sgi_asesores_privado.terminales_asistencia SET activo=false,revocado_en=clock_timestamp(),revocado_por=p_actor,motivo_revocacion=trim(p_motivo) WHERE id=p_terminal AND activo;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Terminal inexistente o revocado.'; END IF;
 RETURN jsonb_build_object('id',p_terminal);
END $$;

CREATE FUNCTION public.sp_asesores_sedes_asignar_v1(p_actor bigint,p_asesor bigint,p_modo text,p_sedes bigint[],p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure',p_asesor);
 IF p_modo IS NULL OR p_modo NOT IN ('TODAS','FIJA','MULTIPLE') OR p_sedes IS NULL OR cardinality(p_sedes)>500 OR array_position(p_sedes,NULL) IS NOT NULL OR cardinality(p_sedes)<>(SELECT count(DISTINCT x) FROM unnest(p_sedes) x) OR NOT ((p_modo='TODAS' AND cardinality(p_sedes)=0) OR (p_modo='FIJA' AND cardinality(p_sedes)=1) OR (p_modo='MULTIPLE' AND cardinality(p_sedes)>=2)) OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 10 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Asignación de sedes inválida.'; END IF;
 PERFORM 1 FROM public.com_asesores WHERE id_asesor=p_asesor FOR UPDATE;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM public.sp_listar_asesores() a JOIN public.com_asesores c USING(id_asesor) JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor) WHERE a.id_asesor=p_asesor AND t.codigo='INTERNO') THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Asesor interno no operativo.'; END IF;
 IF EXISTS(SELECT 1 FROM unnest(p_sedes) x WHERE NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.sedes_asistencia s WHERE s.id=x AND s.activa)) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Seleccione sedes activas.'; END IF;
 INSERT INTO sgi_asesores_privado.asesor_sedes_asistencia(id_asesor,modo,sedes,actor,motivo) VALUES(p_asesor,p_modo,p_sedes,p_actor,trim(p_motivo))
 ON CONFLICT(id_asesor) DO UPDATE SET modo=excluded.modo,sedes=excluded.sedes,actor=excluded.actor,fecha=clock_timestamp(),motivo=excluded.motivo;
 INSERT INTO sgi_asesores_privado.asesor_sedes_asistencia_eventos(id_asesor,datos,actor) VALUES(p_asesor,jsonb_build_object('modo',p_modo,'sedes',p_sedes,'motivo',trim(p_motivo)),p_actor);
 RETURN jsonb_build_object('idAsesor',p_asesor);
END $$;

CREATE FUNCTION public.sp_asesores_qr_terminal_v1(p_actor bigint,p_terminal bigint,p_credencial text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE t sgi_asesores_privado.terminales_asistencia%ROWTYPE;s sgi_asesores_privado.sedes_asistencia%ROWTYPE;codigo text;ahora timestamptz;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure');
 IF p_credencial IS NULL OR p_credencial !~ '^[a-f0-9]{64}$' THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Credencial inválida.'; END IF;
 -- Orden sede/terminal compartido con la marcación. El terminal no puede elegir otra sede.
 SELECT s0.* INTO s FROM sgi_asesores_privado.sedes_asistencia s0 JOIN sgi_asesores_privado.terminales_asistencia t0 ON t0.id_sede=s0.id WHERE t0.id=p_terminal AND s0.activa FOR SHARE OF s0;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Sede no habilitada.'; END IF;
 SELECT * INTO t FROM sgi_asesores_privado.terminales_asistencia WHERE id=p_terminal AND id_sede=s.id AND activo AND huella=encode(sha256(convert_to(p_credencial,'UTF8')),'hex') FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Terminal no autorizado o revocado.'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('qr-terminal:'||p_terminal,0));
 ahora:=clock_timestamp();
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.qr_asistencia WHERE id_terminal=p_terminal AND emitido>ahora-interval '5 seconds') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Espere antes de renovar el QR.'; END IF;
 DELETE FROM sgi_asesores_privado.qr_asistencia WHERE vence<ahora-interval '30 days';
 codigo:=replace(gen_random_uuid()::text,'-','')||replace(gen_random_uuid()::text,'-','');
 INSERT INTO sgi_asesores_privado.qr_asistencia(huella,id_sede,actor,emitido,vence,id_terminal) VALUES(encode(sha256(convert_to(codigo,'UTF8')),'hex'),s.id,p_actor,ahora,ahora+interval '30 seconds',t.id);
 RETURN jsonb_build_object('codigo',codigo,'vence',ahora+interval '30 seconds','sede',s.nombre);
END $$;
-- No hay vía alternativa para emitir QR sin credencial de terminal.
CREATE OR REPLACE FUNCTION public.sp_asesores_qr_v1(p_actor bigint,p_sede bigint,p_lat numeric,p_lon numeric,p_precision numeric) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 RAISE EXCEPTION 'ASESOR_DENEGADO|Actualice el sistema y autorice un terminal.';
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_marcar_v1(p_actor bigint,p_codigo text,p_tipo text,p_lat numeric,p_lon numeric,p_precision numeric) RETURNS jsonb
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
 PERFORM 1 FROM sgi_asesores_privado.terminales_asistencia WHERE id=q.id_terminal AND id_sede=s.id AND activo FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Terminal revocado o no autorizado.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.asesor_sedes_asistencia x WHERE x.id_asesor=a AND x.modo<>'TODAS' AND NOT(s.id=ANY(x.sedes))) THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Sede no autorizada para el asesor.'; END IF;
 d:=sgi_asesores_privado.validar_gps(s,p_lat,p_lon,p_precision);
 SELECT * INTO c FROM sgi_asesores_privado.condiciones_laborales WHERE id_asesor=a AND desde<=hoy ORDER BY desde DESC LIMIT 1;
 SELECT * INTO j FROM sgi_asesores_privado.jornadas WHERE id_asesor=a AND desde<=hoy ORDER BY desde DESC LIMIT 1;
 IF c.id_condicion IS NULL OR j.id_jornada IS NULL OR j.id_condicion<>c.id_condicion OR j.minutos[extract(isodow FROM hoy)::integer]<=0 THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Sin jornada vigente programada.'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.rrhh_trabajadores t WHERE t.id_trabajador=c.id_trabajador AND t.fecha_ingreso<=hoy AND (t.fecha_cese IS NULL OR t.fecha_cese>=hoy)) OR EXISTS(SELECT 1 FROM public.rrhh_suspensiones_laborales t WHERE t.id_trabajador=c.id_trabajador AND t.fecha_aplicacion IS NOT NULL AND t.fecha_cancelacion IS NULL AND (t.fecha_inicio AT TIME ZONE 'America/Lima')::date<=hoy AND (t.fecha_fin AT TIME ZONE 'America/Lima')::date>=hoy) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Vínculo laboral no habilitado.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones l WHERE l.id_asesor=a AND hoy BETWEEN l.periodo AND l.hasta AND l.estado IN ('PAGADA','LIQUIDADA_SIN_PAGO')) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Periodo cerrado.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_asesor=a AND fecha=hoy AND tipo=p_tipo) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Marcación ya registrada.'; END IF;
 IF p_tipo='SALIDA' THEN SELECT hora INTO hentrada FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_asesor=a AND fecha=hoy AND tipo='ENTRADA'; IF hentrada IS NULL OR ahora<=hentrada OR EXISTS(SELECT 1 FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_asesor=a AND fecha=hoy AND qr_huella=q.huella) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Salida requiere entrada y un QR nuevo.'; END IF; END IF;
 INSERT INTO sgi_asesores_privado.marcaciones_asistencia(id_asesor,id_sede,id_jornada,id_condicion,actor,fecha,tipo,hora,distancia,precision_m,radio,qr_huella,id_terminal) VALUES(a,s.id,j.id_jornada,c.id_condicion,p_actor,hoy,p_tipo,ahora,d,round(p_precision,2),s.radio,q.huella,q.id_terminal) RETURNING id INTO mid;
 RETURN jsonb_build_object('id',mid,'hora',ahora,'tipo',p_tipo,'sede',s.nombre);
END $$;

CREATE FUNCTION public.sp_asesores_terminales_listar_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure');
 RETURN jsonb_build_object(
 'terminales',coalesce((SELECT jsonb_agg(jsonb_build_object('id',t.id,'idSede',t.id_sede,'nombre',t.nombre,'activo',t.activo,'creado',t.creado,'revocadoEn',t.revocado_en,'ultimaEmision',(SELECT max(q.emitido) FROM sgi_asesores_privado.qr_asistencia q WHERE q.id_terminal=t.id)) ORDER BY t.activo DESC,t.nombre,t.id) FROM sgi_asesores_privado.terminales_asistencia t),'[]'::jsonb),
 'asesores',coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id_asesor,'nombre',a.nombre_completo,'codigo',a.codigo,'modo',coalesce(x.modo,'TODAS'),'sedes',coalesce(x.sedes,ARRAY[]::bigint[]),'configurado',x.id_asesor IS NOT NULL) ORDER BY a.nombre_completo) FROM public.sp_listar_asesores() a JOIN public.com_asesores c USING(id_asesor) JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor) LEFT JOIN sgi_asesores_privado.asesor_sedes_asistencia x USING(id_asesor) WHERE t.codigo='INTERNO'),'[]'::jsonb));
END $$;
REVOKE ALL ON FUNCTION public.sp_asesores_terminal_alta_v1(bigint,bigint,text,text,text),public.sp_asesores_terminal_revocar_v1(bigint,bigint,text),public.sp_asesores_sedes_asignar_v1(bigint,bigint,text,bigint[],text),public.sp_asesores_qr_terminal_v1(bigint,bigint,text),public.sp_asesores_terminales_listar_v1(bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_asesores_terminal_alta_v1(bigint,bigint,text,text,text),public.sp_asesores_terminal_revocar_v1(bigint,bigint,text),public.sp_asesores_sedes_asignar_v1(bigint,bigint,text,bigint[],text),public.sp_asesores_qr_terminal_v1(bigint,bigint,text),public.sp_asesores_terminales_listar_v1(bigint) TO sigi_app_user,sgi_backend_user,service_role;
CREATE OR REPLACE FUNCTION public.sp_asesores_mi_asistencia_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE a bigint;hoy date:=(now() AT TIME ZONE 'America/Lima')::date;mins integer; e integer; s integer; p integer;
BEGIN
 a:=sgi_asesores_privado.mi_asesor_asistencia(p_actor);
 SELECT j.minutos[extract(isodow FROM hoy)::integer],j.entradas[extract(isodow FROM hoy)::integer],j.salidas[extract(isodow FROM hoy)::integer],j.pausas[extract(isodow FROM hoy)::integer] INTO mins,e,s,p FROM sgi_asesores_privado.jornadas j WHERE j.id_asesor=a AND j.desde<=hoy AND j.id_condicion=(SELECT id_condicion FROM sgi_asesores_privado.condiciones_laborales WHERE id_asesor=a AND desde<=hoy ORDER BY desde DESC LIMIT 1) ORDER BY j.desde DESC LIMIT 1;
 RETURN jsonb_build_object('fecha',hoy,'minutos',mins,'entradaProgramada',e,'salidaProgramada',s,'pausaProgramada',p,'sedesAutorizadas',coalesce((SELECT jsonb_agg(s0.nombre ORDER BY s0.nombre) FROM sgi_asesores_privado.sedes_asistencia s0 WHERE s0.activa AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.asesor_sedes_asistencia x WHERE x.id_asesor=a AND x.modo<>'TODAS' AND NOT(s0.id=ANY(x.sedes)))),'[]'::jsonb),'marcaciones',coalesce((SELECT jsonb_agg(jsonb_build_object('id',m.id,'fecha',m.fecha,'tipo',m.tipo,'hora',m.hora,'sede',s.nombre) ORDER BY m.hora DESC) FROM sgi_asesores_privado.marcaciones_asistencia m JOIN sgi_asesores_privado.sedes_asistencia s ON s.id=m.id_sede WHERE m.id_asesor=a AND m.fecha>=hoy-30),'[]'));
END $$;
