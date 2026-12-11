-- Política económica versionada; ninguna versión existente se habilita retroactivamente.
BEGIN;
ALTER TABLE sgi_asesores_privado.politicas_incidencias
 ADD COLUMN descuento_tardanza boolean NOT NULL DEFAULT false,
 ADD COLUMN porcentaje_tardanza integer NOT NULL DEFAULT 100 CHECK(porcentaje_tardanza BETWEEN 0 AND 100);
ALTER TABLE sgi_asesores_privado.incidencias_laborales DROP CONSTRAINT incidencias_laborales_decision_check;
ALTER TABLE sgi_asesores_privado.incidencias_laborales ADD CONSTRAINT incidencias_laborales_decision_check CHECK(decision IN ('SIN_AJUSTE','FALTA_INJUSTIFICADA','DESCUENTO_TARDANZA'));

CREATE FUNCTION public.sp_rrhh_politica_tardanza_v1(p_actor bigint,p_desde date,p_tolerancia integer,p_plazo integer,p_habilitar boolean,p_porcentaje integer,p_motivo text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE n bigint;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 IF NOT EXISTS(SELECT 1 FROM public.seg_usuarios_roles ur JOIN public.seg_roles r USING(id_rol) WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL AND r.activo AND r.codigo='GERENCIA') THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Solo Gerencia configura políticas económicas.'; END IF;
 IF p_habilitar IS NULL OR p_porcentaje IS NULL OR p_porcentaje NOT BETWEEN 0 AND 100 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Porcentaje entre 0 y 100 requerido.'; END IF;
 n:=(public.sp_asesores_incidencia_politica_v1(p_actor,p_desde,p_tolerancia,p_plazo,p_motivo)->>'id')::bigint;
 UPDATE sgi_asesores_privado.politicas_incidencias SET descuento_tardanza=p_habilitar,porcentaje_tardanza=p_porcentaje WHERE id=n;
 RETURN jsonb_build_object('id',n);
END $$;
REVOKE ALL ON FUNCTION public.sp_rrhh_politica_tardanza_v1(bigint,date,integer,integer,boolean,integer,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_rrhh_politica_tardanza_v1(bigint,date,integer,integer,boolean,integer,text) TO sigi_app_user,sgi_backend_user;

CREATE FUNCTION sgi_asesores_privado.calcular_descuento_tardanza(p_sueldo numeric,p_divisor integer,p_jornada integer,p_tarde integer,p_tolerancia integer,p_porcentaje integer)
RETURNS numeric LANGUAGE sql IMMUTABLE STRICT SET search_path TO 'pg_catalog' AS $$
 SELECT CASE WHEN p_sueldo<0 OR p_divisor<=0 OR p_jornada<=0 OR p_tarde<0 OR p_tolerancia<0 OR p_porcentaje NOT BETWEEN 0 AND 100 THEN NULL
 ELSE round(p_sueldo/p_divisor/p_jornada*least(p_jornada,greatest(0,p_tarde-p_tolerancia))*p_porcentaje/100,2) END
$$;

-- Proyección única: usa la fecha de la jornada, no la política actual ni el reloj del navegador.
-- La presencia oficial proporciona la identidad única del concepto financiero.
CREATE FUNCTION sgi_asesores_privado.tardanza_economica(p_trabajador bigint,p_fecha date)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE p sgi_asesores_privado.politicas_incidencias%ROWTYPE; c sgi_asesores_privado.condiciones_laborales%ROWTYPE;
 j sgi_asesores_privado.jornadas%ROWTYPE; ent sgi_asesores_privado.marcaciones_asistencia%ROWTYPE; a sgi_asesores_privado.asistencias%ROWTYPE;
 i sgi_asesores_privado.incidencias_laborales%ROWTYPE; d jsonb; tarde integer; mins integer; dia integer;
 importe numeric; estado text; moneda text; vence date; hoy date:=rrhh_contratos_privado.hoy();
BEGIN
 IF p_fecha IS NULL OR p_fecha>hoy THEN RETURN NULL; END IF;
 SELECT * INTO p FROM sgi_asesores_privado.politicas_incidencias WHERE desde<=p_fecha ORDER BY desde DESC LIMIT 1;
 IF NOT FOUND OR NOT p.descuento_tardanza THEN RETURN NULL; END IF;
 d:=sgi_asesores_privado.incidencia_dia_rrhh(p_trabajador,p_fecha);
 IF d IS NULL OR coalesce((d->>'suspendida')::boolean,false) OR coalesce((d->>'minutos')::integer,0)<=0 THEN RETURN NULL; END IF;
 SELECT * INTO ent FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_trabajador=p_trabajador AND fecha=p_fecha AND tipo='ENTRADA';
 IF NOT FOUND OR ent.id_jornada IS DISTINCT FROM (d->>'jornada')::bigint OR ent.id_condicion IS DISTINCT FROM (d->>'condicion')::bigint THEN RETURN NULL; END IF;
 SELECT * INTO c FROM sgi_asesores_privado.condiciones_laborales WHERE id_condicion=ent.id_condicion;
 SELECT * INTO j FROM sgi_asesores_privado.jornadas WHERE id_jornada=ent.id_jornada;
 dia:=extract(isodow FROM p_fecha)::integer;
 IF c.id_horario IS NULL OR c.sueldo_mensual<=0 OR j.entradas[dia] IS NULL OR coalesce(j.minutos[dia],0)<=0 THEN RETURN NULL; END IF;
 tarde:=greatest(0,floor(extract(epoch FROM ((ent.hora AT TIME ZONE 'America/Lima')-(p_fecha::timestamp+j.entradas[dia]*interval '1 minute')))/60)::integer);
 mins:=least(j.minutos[dia],greatest(0,tarde-p.tolerancia));
 IF mins=0 THEN RETURN NULL; END IF;
 importe:=sgi_asesores_privado.calcular_descuento_tardanza(c.sueldo_mensual,j.divisor_dias,j.minutos[dia],tarde,p.tolerancia,p.porcentaje_tardanza);
 SELECT trim(codigo) INTO moneda FROM public.cfg_monedas WHERE id_moneda=c.id_moneda;
 SELECT * INTO a FROM sgi_asesores_privado.asistencias WHERE id_trabajador=p_trabajador AND fecha=p_fecha;
 SELECT * INTO i FROM sgi_asesores_privado.incidencias_laborales WHERE id_trabajador=p_trabajador AND fecha=p_fecha;
 vence:=p_fecha+p.plazo;
 estado:=CASE
 WHEN a.estado IN ('EXCLUIDA','JUSTIFICADA','INJUSTIFICADA') THEN 'SIN_DESCUENTO'
 WHEN i.decision='SIN_AJUSTE' AND i.evidencia IS NOT DISTINCT FROM d THEN 'EXONERADO'
 WHEN i.id IS NOT NULL AND (i.decision IS NULL OR i.evidencia IS DISTINCT FROM d) THEN 'JUSTIFICACION_PENDIENTE'
 WHEN a.estado IS DISTINCT FROM 'PRESENTE' OR a.id_jornada IS DISTINCT FROM j.id_jornada OR a.id_condicion IS DISTINCT FROM c.id_condicion OR d->>'idSalida' IS NULL OR (d->'alertas' ? 'MARCACION_INCONSISTENTE') OR (d->'alertas' ? 'MARCACION_INCOMPLETA') THEN 'PROVISIONAL'
 WHEN i.decision='DESCUENTO_TARDANZA' AND i.evidencia IS NOT DISTINCT FROM d THEN 'CONFIRMADO'
 WHEN hoy<=vence THEN 'PROVISIONAL'
 WHEN d->'alertas'=jsonb_build_array('TARDANZA') THEN 'CONFIRMADO'
 ELSE 'REVISION_REQUERIDA' END;
 RETURN jsonb_build_object('estado',estado,'politica',p.id,'tolerancia',p.tolerancia,'porcentaje',p.porcentaje_tardanza,'vence',vence,
  'minutos',mins,'tardanza',tarde,'importe',CASE WHEN estado IN ('EXONERADO','SIN_DESCUENTO') THEN 0 ELSE importe END,'moneda',moneda,
  'idMoneda',c.id_moneda,'sueldo',c.sueldo_mensual,'divisor',j.divisor_dias,'minutosJornada',j.minutos[dia],
  'idEntrada',ent.id,'idSalida',d->'idSalida','idAsistencia',a.id_asistencia,'jornada',j.id_jornada,'condicion',c.id_condicion);
END $$;

-- Mantener el JSON de incidencias históricas intacto. El nuevo campo es aditivo.
DO $patch$
DECLARE d text; a constant text:='IF d IS NULL AND i.id IS NULL THEN RETURN NULL; END IF;';
BEGIN
 d:=pg_get_functiondef('sgi_asesores_privado.incidencia_estado_rrhh(bigint,date)'::regprocedure);
 IF strpos(d,a)=0 THEN RAISE EXCEPTION 'RRHH_TARDANZA_ESTADO_ANCLA'; END IF;
 d:=replace(d,'DECLARE d jsonb;','DECLARE economico jsonb; base jsonb; d jsonb;');
 d:=replace(d,a,'economico:=sgi_asesores_privado.tardanza_economica(p_trabajador,p_fecha); '||a);
 d:=replace(d,'IF i.id IS NULL AND coalesce(jsonb_array_length(d->''alertas''),0)=0 THEN RETURN NULL; END IF;',
 'IF economico IS NULL AND i.id IS NULL AND coalesce(jsonb_array_length(d->''alertas''),0)=0 THEN RETURN NULL; END IF;');
 d:=replace(d,'RETURN jsonb_build_object(','base:=jsonb_build_object(');
 d:=replace(d,'''datos'',d);','''datos'',d);
 IF economico IS NOT NULL THEN
  base:=base||jsonb_build_object(''descuentoTardanza'',economico);
  IF i.id IS NULL AND economico->>''estado''=''CONFIRMADO'' THEN base:=base||jsonb_build_object(''estado'',''RESUELTA'',''decision'',''DESCUENTO_TARDANZA_AUTOMATICO''); END IF;
 END IF;
 RETURN base;');
 IF strpos(d,'RETURN base;')=0 THEN RAISE EXCEPTION 'RRHH_TARDANZA_ESTADO_SALIDA'; END IF;
 EXECUTE d;
END $patch$;

-- Permite resolver con sustento una tardanza; conserva el flujo administrativo existente.
DO $patch$
DECLARE d text;
BEGIN
 d:=pg_get_functiondef('public.sp_rrhh_incidencia_decidir_v1(bigint,bigint,date,integer,text,text)'::regprocedure);
 IF strpos(d,'''SIN_AJUSTE'',''FALTA_INJUSTIFICADA''')=0 OR strpos(d,'IF p_decision=''FALTA_INJUSTIFICADA'' THEN')=0 THEN RAISE EXCEPTION 'RRHH_TARDANZA_DECISION_ANCLA'; END IF;
 d:=replace(d,'''SIN_AJUSTE'',''FALTA_INJUSTIFICADA''','''SIN_AJUSTE'',''FALTA_INJUSTIFICADA'',''DESCUENTO_TARDANZA''');
 d:=replace(d,'IF p_decision=''FALTA_INJUSTIFICADA'' THEN',
 'IF EXISTS(SELECT 1 FROM public.seg_usuarios u JOIN public.rrhh_trabajadores w USING(id_persona) WHERE u.id_usuario=p_actor AND w.id_trabajador=p_trabajador) THEN RAISE EXCEPTION ''ASESOR_DENEGADO|No puede evaluar su propia incidencia.''; END IF;
 IF p_decision=''DESCUENTO_TARDANZA'' THEN
  IF (r.id IS NULL AND rrhh_contratos_privado.hoy()<=p_fecha+coalesce((d->>''plazo'')::integer,0)) OR a.estado IS DISTINCT FROM ''PRESENTE'' OR d->''alertas'' ? ''MARCACION_INCONSISTENTE'' OR d->''alertas'' ? ''MARCACION_INCOMPLETA'' OR d->>''idSalida'' IS NULL OR coalesce((sgi_asesores_privado.tardanza_economica(p_trabajador,p_fecha)->>''importe'')::numeric,0)<=0 THEN RAISE EXCEPTION ''ASESOR_CONFLICTO|Tardanza sin presencia oficial o política económica válida.''; END IF;
 ELSIF p_decision=''FALTA_INJUSTIFICADA'' THEN');
 EXECUTE d;
END $patch$;

-- Con política económica habilitada, la tardanza no impide validar una presencia compatible.
DO $patch$
DECLARE d text; a constant text:='IF tarde>p.tolerancia OR antes>0 THEN RETURN NULL; END IF;';
BEGIN
 d:=pg_get_functiondef('sgi_asesores_privado.validar_presencia_automatica(bigint,timestamptz)'::regprocedure);
 IF strpos(d,a)=0 THEN RAISE EXCEPTION 'RRHH_TARDANZA_AUTO_ANCLA'; END IF;
 EXECUTE replace(d,a,'IF (tarde>p.tolerancia AND NOT p.descuento_tardanza) OR antes>0 THEN RETURN NULL; END IF;');
END $patch$;

-- Un mismo id_asistencia origina falta completa O tardanza, nunca ambos.
CREATE FUNCTION sgi_asesores_privado.descuento_laboral(a sgi_asesores_privado.asistencias)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE t jsonb;
BEGIN
 IF a.estado='INJUSTIFICADA' THEN RETURN jsonb_build_object('importe',a.descuento_propuesto,'detalle',jsonb_build_object('fecha',a.fecha,'version',a.version,'sueldo',a.sueldo_base,'divisor',a.divisor_dias)); END IF;
 IF a.estado<>'PRESENTE' THEN RETURN NULL; END IF;
 t:=sgi_asesores_privado.tardanza_economica(a.id_trabajador,a.fecha);
 IF t->>'estado'='CONFIRMADO' AND (t->>'importe')::numeric>0 THEN RETURN jsonb_build_object('importe',t->'importe','detalle',t||jsonb_build_object('fecha',a.fecha,'version',a.version,'motivo','TARDANZA')); END IF;
 RETURN NULL;
END $$;
DO $patch$
DECLARE f regprocedure; d text;
BEGIN
 FOR f IN SELECT unnest(ARRAY['sgi_asesores_privado.preliquidar(bigint,date,bigint)'::regprocedure,'sgi_asesores_privado.preliquidar_trabajador(bigint,date,bigint)'::regprocedure]) LOOP
  d:=pg_get_functiondef(f);
  IF strpos(d,'-a.descuento_propuesto')=0 OR strpos(d,'a.estado=''INJUSTIFICADA'' AND NOT EXISTS')=0 THEN RAISE EXCEPTION 'RRHH_TARDANZA_PRELIQ_ANCLA'; END IF;
  d:=replace(d,'-a.descuento_propuesto','-(sgi_asesores_privado.descuento_laboral(a)->>''importe'')::numeric');
  d:=replace(d,'jsonb_build_object(''fecha'',a.fecha,''version'',a.version,''sueldo'',a.sueldo_base,''divisor'',a.divisor_dias)','sgi_asesores_privado.descuento_laboral(a)->''detalle''');
  d:=replace(d,'a.estado=''INJUSTIFICADA'' AND NOT EXISTS','sgi_asesores_privado.descuento_laboral(a) IS NOT NULL AND NOT EXISTS');
  EXECUTE d;
 END LOOP;
END $patch$;
REVOKE ALL ON FUNCTION sgi_asesores_privado.calcular_descuento_tardanza(numeric,integer,integer,integer,integer,integer),sgi_asesores_privado.tardanza_economica(bigint,date),sgi_asesores_privado.descuento_laboral(sgi_asesores_privado.asistencias) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
-- Estado de reserva solamente para consultas; nunca altera la huella del concepto.
CREATE FUNCTION sgi_asesores_privado.tardanza_visual(p_trabajador bigint,p_fecha date)
RETURNS jsonb LANGUAGE sql STABLE SET search_path TO 'pg_catalog','pg_temp' AS $$
 SELECT CASE WHEN t IS NULL THEN NULL ELSE t||jsonb_build_object('incorporado',EXISTS(
 SELECT 1 FROM sgi_asesores_privado.liquidacion_conceptos x WHERE x.tipo='DESCUENTO' AND x.origen=(t->>'idAsistencia')::bigint AND x.activo
 AND x.detalle->>'motivo'='TARDANZA')) END
 FROM (SELECT sgi_asesores_privado.tardanza_economica(p_trabajador,p_fecha) t) q
$$;
REVOKE ALL ON FUNCTION sgi_asesores_privado.tardanza_visual(bigint,date) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
DO $patch$
DECLARE d text;
BEGIN
 d:=pg_get_functiondef('public.sp_rrhh_asistencia_listar_v1(bigint,date,date)'::regprocedure);
 IF strpos(d,'a.descuento_propuesto descuento,a.version')=0 OR strpos(d,'m.hora,s.nombre sede,m.distancia')=0 THEN RAISE EXCEPTION 'RRHH_TARDANZA_HISTORIAL_ANCLA'; END IF;
 d:=replace(d,'a.descuento_propuesto descuento,a.version','a.descuento_propuesto descuento,sgi_asesores_privado.tardanza_visual(a.id_trabajador,a.fecha) "descuentoTardanza",a.version');
 d:=replace(d,'m.hora,s.nombre sede,m.distancia','m.hora,s.nombre sede,sgi_asesores_privado.tardanza_visual(m.id_trabajador,m.fecha) "descuentoTardanza",m.distancia');
 EXECUTE d;
 d:=pg_get_functiondef('sgi_asesores_privado.incidencia_estado_rrhh(bigint,date)'::regprocedure);
 IF strpos(d,'jsonb_build_object(''descuentoTardanza'',economico)')=0 THEN RAISE EXCEPTION 'RRHH_TARDANZA_VISUAL_ANCLA'; END IF;
 EXECUTE replace(d,'jsonb_build_object(''descuentoTardanza'',economico)','jsonb_build_object(''descuentoTardanza'',sgi_asesores_privado.tardanza_visual(p_trabajador,p_fecha))');
END $patch$;
COMMIT;
