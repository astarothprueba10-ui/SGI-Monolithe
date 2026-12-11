BEGIN;
-- Corte prospectivo para cambios de clasificación. No se reescriben liquidaciones ni pagos.
CREATE TABLE sgi_asesores_privado.rrhh_motor_laboral_vigencia (
 unico boolean PRIMARY KEY DEFAULT true CHECK(unico),
 desde date NOT NULL CHECK(extract(day FROM desde) IN (1,16))
);
ALTER TABLE sgi_asesores_privado.rrhh_motor_laboral_vigencia ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_asesores_privado.rrhh_motor_laboral_vigencia FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
INSERT INTO sgi_asesores_privado.rrhh_motor_laboral_vigencia(desde)
 SELECT CASE WHEN extract(day FROM d)<16 THEN date_trunc('month',d)::date+15 ELSE (date_trunc('month',d)+interval '1 month')::date END
 FROM (SELECT rrhh_contratos_privado.hoy() d) x;

CREATE FUNCTION sgi_asesores_privado.motor_laboral_nuevo(p_periodo date)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO 'pg_catalog','pg_temp' AS $$
 SELECT coalesce(p_periodo >= (SELECT desde FROM sgi_asesores_privado.rrhh_motor_laboral_vigencia WHERE unico),false)
$$;
CREATE FUNCTION sgi_asesores_privado.canal_laboral_periodo(p_trabajador bigint,p_periodo date)
RETURNS text LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE persona bigint; fin date; general boolean; comercial boolean;
BEGIN
 SELECT id_persona INTO persona FROM public.rrhh_trabajadores WHERE id_trabajador=p_trabajador;
 IF persona IS NULL THEN RETURN 'INEXISTENTE'; END IF;
 IF NOT sgi_asesores_privado.motor_laboral_nuevo(p_periodo) THEN
  RETURN CASE WHEN sgi_asesores_privado.trabajador_liquidacion_general(p_trabajador) THEN 'GENERAL' ELSE 'COMERCIAL' END;
 END IF;
 fin:=sgi_asesores_privado.fin_quincena(p_periodo);
 general:=EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones l WHERE l.id_trabajador=p_trabajador AND l.periodo=p_periodo AND l.estado<>'ANULADA')
  OR EXISTS(SELECT 1 FROM sgi_asesores_privado.bonos b WHERE b.id_trabajador=p_trabajador AND b.periodo=p_periodo AND b.anulado_en IS NULL);
 comercial:=EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones l JOIN public.com_asesores a ON a.id_asesor=l.id_asesor
  JOIN sgi_asesores_privado.liquidacion_conceptos x ON x.id_liquidacion=l.id_liquidacion
  WHERE a.id_persona=persona AND l.periodo=p_periodo AND l.estado<>'ANULADA' AND x.activo AND x.tipo IN ('SUELDO','DESCUENTO'));
 IF general AND comercial THEN RETURN 'CONFLICTO'; END IF;
 IF general THEN RETURN 'GENERAL'; END IF;
 IF comercial OR EXISTS(SELECT 1 FROM public.com_asesores a JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor)
  WHERE a.id_persona=persona AND t.codigo='INTERNO' AND a.fecha_inicio<=fin AND (a.fecha_fin IS NULL OR a.fecha_fin>=p_periodo)) THEN RETURN 'COMERCIAL'; END IF;
 RETURN 'GENERAL';
END $$;
CREATE FUNCTION sgi_asesores_privado.trabajador_liquidacion_general_periodo(p_trabajador bigint,p_periodo date)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO 'pg_catalog','pg_temp' AS $$
 SELECT sgi_asesores_privado.canal_laboral_periodo(p_trabajador,p_periodo)='GENERAL'
$$;

-- Mismo núcleo para trabajador general y asesor. Se preservan las claves históricas
-- de detalle (el flujo comercial no tenía esquema) para mantener las huellas.
CREATE FUNCTION sgi_asesores_privado.remuneracion_laboral_periodo(p_trabajador bigint,p_asesor bigint,p_periodo date,p_fin date)
RETURNS jsonb LANGUAGE sql STABLE SET search_path TO 'pg_catalog','pg_temp' AS $$
 WITH laborales AS (
 SELECT f.d,w.id_trabajador,c.id_condicion,c.sueldo_mensual,c.id_moneda,c.esquema,c.id_horario,
  EXISTS(SELECT 1 FROM sgi_asesores_privado.jornadas j WHERE j.id_condicion=c.id_condicion AND j.id_trabajador=w.id_trabajador AND j.desde<=f.d) jornada
 FROM (SELECT g::date d FROM generate_series(p_periodo::timestamp,p_fin::timestamp,interval '1 day') g) f
 JOIN LATERAL (
  SELECT t.id_trabajador FROM public.rrhh_trabajadores t
  WHERE ((p_asesor IS NULL AND t.id_trabajador=p_trabajador) OR (p_asesor IS NOT NULL AND EXISTS(SELECT 1 FROM public.com_asesores a WHERE a.id_asesor=p_asesor AND a.id_persona=t.id_persona)))
   AND t.fecha_ingreso<=f.d AND (t.fecha_cese IS NULL OR t.fecha_cese>=f.d) AND rrhh_contratos_privado.vigente(t.id_trabajador,f.d)
  ORDER BY t.fecha_ingreso DESC,t.id_trabajador DESC LIMIT 1
 ) w ON true
 LEFT JOIN LATERAL (SELECT l.* FROM sgi_asesores_privado.condiciones_laborales l WHERE l.id_trabajador=w.id_trabajador AND l.desde<=f.d ORDER BY l.desde DESC,l.id_condicion DESC LIMIT 1) c ON true
 ), conceptos AS (
 SELECT id_condicion,id_moneda,sueldo_mensual,esquema,min(d) desde,max(d) hasta,count(*) dias,
  round(sueldo_mensual*count(*)/(2*(p_fin-p_periodo+1)),2) importe
 FROM laborales WHERE id_condicion IS NOT NULL AND sueldo_mensual>0 GROUP BY id_condicion,id_moneda,sueldo_mensual,esquema
 )
 SELECT jsonb_build_object('faltan',(SELECT count(*) FROM laborales WHERE id_condicion IS NULL),
 'sinJornada',(SELECT count(*) FROM laborales WHERE id_horario IS NOT NULL AND NOT jornada),
 'items',coalesce((SELECT jsonb_agg(jsonb_build_object('tipo','SUELDO','origen',x.id_condicion,'idMoneda',x.id_moneda,'importe',x.importe,
 'detalle',CASE WHEN p_asesor IS NULL THEN to_jsonb(x) ELSE to_jsonb(x)-'esquema' END) ORDER BY x.id_condicion) FROM conceptos x),'[]'::jsonb))
$$;

-- El asesor laboral se identifica por persona/trabajador, no por el id_asesor
-- opcional de una marcación o condición. Las quincenas anteriores no cambian.
CREATE FUNCTION sgi_asesores_privado.asistencia_de_asesor_periodo(p_asesor bigint,p_periodo date,p_trabajador bigint,p_asesor_origen bigint,p_fecha date)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO 'pg_catalog','pg_temp' AS $$
 SELECT CASE WHEN NOT sgi_asesores_privado.motor_laboral_nuevo(p_periodo) THEN p_asesor_origen=p_asesor
 ELSE p_trabajador=sgi_asesores_privado.trabajador_de_asesor_incidencia(p_asesor,p_fecha)
 AND sgi_asesores_privado.canal_laboral_periodo(p_trabajador,p_periodo)='COMERCIAL'
 AND rrhh_contratos_privado.vigente(p_trabajador,p_fecha) END
$$;

DO $patch$
DECLARE d text; a integer; b integer; fin_ancla text; f regprocedure;
BEGIN
 d:=pg_get_functiondef('sgi_asesores_privado.preliquidar(bigint,date,bigint)'::regprocedure);
 a:=strpos(d,'WITH fechas AS'); fin_ancla:='INTO faltan,items FROM laborales;'; b:=strpos(d,fin_ancla);
 IF a=0 OR b<a OR strpos(d,'IF tipo=''INTERNO'' THEN')=0 OR strpos(d,'a.id_asesor=p_asesor AND a.fecha BETWEEN')=0 THEN RAISE EXCEPTION 'RRHH_MOTOR_COMERCIAL_ANCLA'; END IF;
 d:=substring(d from 1 for a-1)||'comun:=sgi_asesores_privado.remuneracion_laboral_periodo(NULL,p_asesor,p_periodo,fin);
  faltan:=(comun->>''faltan'')::integer; items:=comun->''items'';
  IF sgi_asesores_privado.motor_laboral_nuevo(p_periodo) AND (comun->>''sinJornada'')::integer>0 THEN incidencias:=incidencias||jsonb_build_array(''SIN_JORNADA:''||(comun->>''sinJornada'')); END IF;'
 ||substring(d from b+length(fin_ancla));
 d:=replace(d,'DECLARE ','DECLARE comun jsonb; laboral boolean; ');
 d:=replace(d,'IF tipo=''INTERNO'' THEN','IF laboral THEN');
 d:=replace(d,'IF laboral THEN','IF laboral THEN'); -- conserva ambas secciones de revisión
 fin_ancla:='IF tipo IS NULL OR tipo NOT IN (''INTERNO'',''EXTERNO'') THEN RAISE EXCEPTION ''ASESOR_INVALIDO|Asesor inválido.''; END IF;';
 IF strpos(d,fin_ancla)=0 THEN RAISE EXCEPTION 'RRHH_MOTOR_TIPO_ANCLA'; END IF;
 d:=replace(d,fin_ancla,fin_ancla||'
 laboral:=tipo=''INTERNO'' AND (NOT sgi_asesores_privado.motor_laboral_nuevo(p_periodo) OR EXISTS(SELECT 1 FROM public.rrhh_trabajadores w JOIN public.com_asesores a USING(id_persona) WHERE a.id_asesor=p_asesor AND sgi_asesores_privado.canal_laboral_periodo(w.id_trabajador,p_periodo)=''COMERCIAL''));
 IF sgi_asesores_privado.motor_laboral_nuevo(p_periodo) AND EXISTS(SELECT 1 FROM public.rrhh_trabajadores w JOIN public.com_asesores a USING(id_persona) WHERE a.id_asesor=p_asesor AND sgi_asesores_privado.canal_laboral_periodo(w.id_trabajador,p_periodo)=''CONFLICTO'') THEN incidencias:=incidencias||jsonb_build_array(''CANALES_LABORALES_EN_CONFLICTO''); END IF;');
 d:=replace(d,'FROM sgi_asesores_privado.asistencias WHERE id_asesor=p_asesor AND fecha BETWEEN','FROM sgi_asesores_privado.asistencias WHERE sgi_asesores_privado.asistencia_de_asesor_periodo(p_asesor,p_periodo,id_trabajador,id_asesor,fecha) AND fecha BETWEEN');
 d:=replace(d,'a.id_asesor=p_asesor AND a.fecha BETWEEN','(NOT sgi_asesores_privado.motor_laboral_nuevo(p_periodo) OR laboral) AND sgi_asesores_privado.asistencia_de_asesor_periodo(p_asesor,p_periodo,a.id_trabajador,a.id_asesor,a.fecha) AND a.fecha BETWEEN');
 EXECUTE d;
 d:=pg_get_functiondef('sgi_asesores_privado.preliquidar_trabajador(bigint,date,bigint)'::regprocedure);
 a:=strpos(d,'WITH laborales AS'); fin_ancla:='INTO faltan,sin_jornada,items FROM laborales;'; b:=strpos(d,fin_ancla);
 IF a=0 OR b<a THEN RAISE EXCEPTION 'RRHH_MOTOR_GENERAL_ANCLA'; END IF;
 d:=substring(d from 1 for a-1)||'comun:=sgi_asesores_privado.remuneracion_laboral_periodo(p_trabajador,NULL,p_periodo,fin);
 faltan:=(comun->>''faltan'')::integer; sin_jornada:=(comun->>''sinJornada'')::integer; items:=comun->''items'';'||substring(d from b+length(fin_ancla));
 d:=replace(d,'DECLARE ','DECLARE comun jsonb; ');
 d:=replace(d,'sgi_asesores_privado.trabajador_liquidacion_general(p_trabajador)','sgi_asesores_privado.trabajador_liquidacion_general_periodo(p_trabajador,p_periodo)');
 EXECUTE d;
 FOR f IN SELECT unnest(ARRAY['public.sp_rrhh_bono_v1(bigint,bigint,date,text,text,integer,numeric,text)'::regprocedure,'public.sp_rrhh_liquidaciones_listar_v1(bigint,date)'::regprocedure]) LOOP
  d:=pg_get_functiondef(f);
  d:=replace(d,'sgi_asesores_privado.trabajador_liquidacion_general(p_trabajador)','sgi_asesores_privado.trabajador_liquidacion_general_periodo(p_trabajador,p_periodo)');
  d:=replace(d,'sgi_asesores_privado.trabajador_liquidacion_general(w.id_trabajador)','sgi_asesores_privado.trabajador_liquidacion_general_periodo(w.id_trabajador,p_periodo)');
  EXECUTE d;
 END LOOP;
END $patch$;

-- Protección de obligaciones generales aunque exista una ficha comercial histórica.
DO $patch$
DECLARE d text; a constant text:='IF w IS NULL OR NOT sgi_asesores_privado.trabajador_liquidacion_general(w) THEN';
BEGIN
 d:=pg_get_functiondef('sgi_asesores_privado.guard_fuente_general()'::regprocedure);
 IF strpos(d,a)=0 THEN RAISE EXCEPTION 'RRHH_MOTOR_GUARD_ANCLA'; END IF;
 EXECUTE replace(d,a,'IF w IS NULL OR (NOT sgi_asesores_privado.trabajador_liquidacion_general(w) AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones l WHERE l.id_trabajador=w AND l.estado<>''ANULADA'')) THEN');
END $patch$;

-- Serializa reserva laboral entre canales por persona/quincena y rechaza duplicados.
CREATE FUNCTION sgi_asesores_privado.guard_reserva_laboral_unica()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE l sgi_asesores_privado.liquidaciones%ROWTYPE; w bigint; persona bigint;
BEGIN
 IF NOT NEW.activo OR NEW.tipo NOT IN ('SUELDO','DESCUENTO') THEN RETURN NEW; END IF;
 SELECT * INTO STRICT l FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=NEW.id_liquidacion;
 IF NOT sgi_asesores_privado.motor_laboral_nuevo(l.periodo) THEN RETURN NEW; END IF;
 IF NEW.tipo='SUELDO' THEN SELECT id_trabajador INTO w FROM sgi_asesores_privado.condiciones_laborales WHERE id_condicion=NEW.origen;
 ELSE SELECT id_trabajador INTO w FROM sgi_asesores_privado.asistencias WHERE id_asistencia=NEW.origen; END IF;
 SELECT id_persona INTO persona FROM public.rrhh_trabajadores WHERE id_trabajador=w;
 IF persona IS NULL OR (l.id_trabajador IS NOT NULL AND l.id_trabajador<>w)
 OR (l.id_asesor IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.com_asesores a WHERE a.id_asesor=l.id_asesor AND a.id_persona=persona)) THEN
 RAISE EXCEPTION 'ASESOR_CONFLICTO|Concepto laboral no corresponde al beneficiario.'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('rrhh-laboral:'||persona||':'||l.periodo,0));
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones otra JOIN sgi_asesores_privado.liquidacion_conceptos x ON x.id_liquidacion=otra.id_liquidacion
  WHERE otra.id_liquidacion<>l.id_liquidacion AND otra.periodo=l.periodo AND otra.estado<>'ANULADA' AND x.activo AND x.tipo IN ('SUELDO','DESCUENTO')
  AND (otra.id_trabajador=w OR EXISTS(SELECT 1 FROM public.com_asesores a WHERE a.id_asesor=otra.id_asesor AND a.id_persona=persona))) THEN
 RAISE EXCEPTION 'ASESOR_CONFLICTO|Conceptos laborales ya reservados en otra liquidación.'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER trg_rrhh_reserva_laboral_unica BEFORE INSERT OR UPDATE ON sgi_asesores_privado.liquidacion_conceptos
 FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_reserva_laboral_unica();
REVOKE ALL ON FUNCTION sgi_asesores_privado.motor_laboral_nuevo(date),sgi_asesores_privado.canal_laboral_periodo(bigint,date),sgi_asesores_privado.trabajador_liquidacion_general_periodo(bigint,date),sgi_asesores_privado.remuneracion_laboral_periodo(bigint,bigint,date,date),sgi_asesores_privado.asistencia_de_asesor_periodo(bigint,date,bigint,bigint,date),sgi_asesores_privado.guard_reserva_laboral_unica() FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
COMMIT;
