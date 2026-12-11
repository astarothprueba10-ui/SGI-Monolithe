BEGIN;
-- Una regularización nueva no puede elegir una tasa más reciente que la firma.
DO $patch$
DECLARE d text; a constant text:='referencia:=CASE WHEN p_historico THEN (now() AT TIME ZONE ''America/Lima'')::date ELSE (resultado->>''fechaFirma'')::date END;';
BEGIN
 d:=pg_get_functiondef('sgi_asesores_privado.previsualizar(bigint,boolean)'::regprocedure);
 IF strpos(d,a)=0 OR strpos(d,'tasa:=NULL;origen_regla:=NULL;personalizada:=NULL;')=0 THEN RAISE EXCEPTION 'RRHH_COMISION_FECHA_ANCLA'; END IF;
 d:=replace(d,a,'referencia:=(resultado->>''fechaFirma'')::date;');
 d:=replace(d,'CASE WHEN p_historico THEN ''REGULARIZACION_ACTUAL'' ELSE ''FECHA_FIRMA'' END','''FECHA_FIRMA''');
 d:=replace(d,'tasa:=NULL;origen_regla:=NULL;personalizada:=NULL;',
 'tasa:=NULL;origen_regla:=NULL;personalizada:=NULL;
   IF referencia IS NULL OR referencia<fila.fecha_inicio OR (fila.fecha_fin IS NOT NULL AND referencia>fila.fecha_fin)
    OR (NOT coalesce(fila.permite_operar,false) AND fila.fecha_fin IS NULL) THEN
    RETURN resultado||jsonb_build_object(''elegible'',false,''motivo'',''RELACION_COMERCIAL_NO_VIGENTE_EN_FIRMA'',''asesor'',fila.nombre);
   END IF;');
 d:=replace(d,'fila.tipo=''EXTERNO'' AND fila.permite_operar AND EXISTS','fila.tipo=''EXTERNO'' AND EXISTS');
 EXECUTE d;
END $patch$;
DO $patch$
DECLARE d text; a constant text:='AND (SELECT coalesce(sum(z.porcentaje_participacion),0) FROM public.com_ventas_asesores z WHERE z.id_venta=v.id_venta)=100';
BEGIN
 d:=pg_get_functiondef('sgi_asesores_privado.bono_resultado(sgi_asesores_privado.bonos)'::regprocedure);
 IF strpos(d,a)=0 THEN RAISE EXCEPTION 'RRHH_BONO_ATRIBUCION_ANCLA'; END IF;
 EXECUTE replace(d,a,a||' AND (SELECT count(*) FROM public.com_ventas_asesores z WHERE z.id_venta=v.id_venta AND z.es_principal)=1 AND NOT EXISTS(SELECT 1 FROM public.com_ventas_asesores z WHERE z.id_venta=v.id_venta AND (z.porcentaje_participacion IS NULL OR z.porcentaje_participacion<=0))');
END $patch$;

CREATE FUNCTION sgi_asesores_privado.quincena_de_dia(d date)
RETURNS date LANGUAGE sql IMMUTABLE STRICT SET search_path TO 'pg_catalog' AS $$
 SELECT date_trunc('month',d::timestamp)::date+CASE WHEN extract(day FROM d)>=16 THEN 15 ELSE 0 END
$$;

-- La identidad laboral aplica también a descuentos nuevos bajo política habilitada
-- antes del corte de clasificación general/comercial.
CREATE OR REPLACE FUNCTION sgi_asesores_privado.asistencia_de_asesor_periodo(p_asesor bigint,p_periodo date,p_trabajador bigint,p_asesor_origen bigint,p_fecha date)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO 'pg_catalog','pg_temp' AS $$
 SELECT CASE WHEN NOT sgi_asesores_privado.motor_laboral_nuevo(p_periodo) THEN
  p_asesor_origen=p_asesor OR (p_trabajador=sgi_asesores_privado.trabajador_de_asesor_incidencia(p_asesor,p_fecha)
   AND coalesce((SELECT descuento_tardanza FROM sgi_asesores_privado.politicas_incidencias WHERE desde<=p_fecha ORDER BY desde DESC LIMIT 1),false))
 ELSE p_trabajador=sgi_asesores_privado.trabajador_de_asesor_incidencia(p_asesor,p_fecha)
 AND sgi_asesores_privado.canal_laboral_periodo(p_trabajador,p_periodo)='COMERCIAL'
 AND rrhh_contratos_privado.vigente(p_trabajador,p_fecha) END
$$;

-- La mutación laboral bloquea ambos canales cuando hay pago o voucher pendiente.
-- Para el comercial histórico exige conceptos laborales activos; para nuevas
-- quincenas también protege las liquidaciones cuyo canal laboral es comercial.
CREATE FUNCTION sgi_asesores_privado.proteger_periodo_laboral(p_trabajador bigint,p_desde date,p_hasta date,p_motivo text)
RETURNS void LANGUAGE plpgsql SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE asesor bigint; l record; corte date;
BEGIN
 IF p_trabajador IS NULL OR p_desde IS NULL THEN RETURN; END IF;
 PERFORM sgi_asesores_privado.proteger_periodo_general(p_trabajador,p_desde,p_hasta,p_motivo);
 SELECT a.id_asesor INTO asesor FROM public.com_asesores a JOIN public.rrhh_trabajadores w USING(id_persona) WHERE w.id_trabajador=p_trabajador;
 IF asesor IS NULL THEN RETURN; END IF;
 SELECT desde INTO corte FROM sgi_asesores_privado.rrhh_motor_laboral_vigencia WHERE unico;
 IF (p_hasta IS NULL OR p_hasta>=corte) OR EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones q WHERE q.id_asesor=asesor AND q.hasta>=p_desde AND (p_hasta IS NULL OR q.periodo<=p_hasta) AND q.estado<>'ANULADA') THEN
  PERFORM 1 FROM public.com_asesores WHERE id_asesor=asesor FOR UPDATE;
 ELSE RETURN; END IF;
 FOR l IN SELECT q.id_liquidacion,q.estado FROM sgi_asesores_privado.liquidaciones q WHERE q.id_asesor=asesor
  AND q.hasta>=p_desde AND (p_hasta IS NULL OR q.periodo<=p_hasta) AND q.estado<>'ANULADA'
  AND (EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidacion_conceptos x WHERE x.id_liquidacion=q.id_liquidacion AND x.activo AND x.tipo IN ('SUELDO','DESCUENTO'))
   OR (sgi_asesores_privado.motor_laboral_nuevo(q.periodo) AND sgi_asesores_privado.canal_laboral_periodo(p_trabajador,q.periodo) IN ('COMERCIAL','CONFLICTO')))
  ORDER BY q.id_liquidacion FOR UPDATE
 LOOP
  IF l.estado IN ('PAGADA','LIQUIDADA_SIN_PAGO') OR EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_operaciones o WHERE o.tipo='LIQUIDACION' AND o.origen=l.id_liquidacion AND o.estado<>'RECHAZADO') THEN
   RAISE EXCEPTION 'ASESOR_CONFLICTO|Periodo laboral comercial cerrado o con registro financiero; regularizar por separado.'; END IF;
  IF l.estado IN ('REVISADA','APROBADA') THEN
   UPDATE sgi_asesores_privado.liquidaciones SET estado='OBSERVADA' WHERE id_liquidacion=l.id_liquidacion;
   INSERT INTO sgi_asesores_privado.liquidacion_eventos(id_liquidacion,evento,motivo) VALUES(l.id_liquidacion,'OBSERVADA',p_motivo);
  END IF;
 END LOOP;
END $$;
DO $patch$
DECLARE d text; a constant text:='IF w IS NULL OR (NOT sgi_asesores_privado.trabajador_liquidacion_general(w) AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones l WHERE l.id_trabajador=w AND l.estado<>''ANULADA'')) THEN';
BEGIN
 d:=pg_get_functiondef('sgi_asesores_privado.guard_fuente_general()'::regprocedure);
 IF strpos(d,a)=0 OR strpos(d,'sgi_asesores_privado.proteger_periodo_general(')=0 THEN RAISE EXCEPTION 'RRHH_CIERRE_FUENTE_ANCLA'; END IF;
 d:=replace(d,a,'IF w IS NULL THEN');
 EXECUTE replace(d,'sgi_asesores_privado.proteger_periodo_general(','sgi_asesores_privado.proteger_periodo_laboral(');
END $patch$;

-- Orden de bloqueo trabajador/asesor igual que el registro QR y el guard compartido.
CREATE OR REPLACE FUNCTION sgi_asesores_privado.incidencia_mutable_rrhh(p_trabajador bigint,p_fecha date)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE a bigint; periodo date;
BEGIN
 PERFORM 1 FROM public.rrhh_trabajadores WHERE id_trabajador=p_trabajador FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Trabajador inexistente.'; END IF;
 periodo:=sgi_asesores_privado.quincena_de_dia(p_fecha);
 a:=sgi_asesores_privado.asesor_de_trabajador_incidencia(p_trabajador);
 IF a IS NOT NULL AND (NOT sgi_asesores_privado.motor_laboral_nuevo(periodo) OR sgi_asesores_privado.canal_laboral_periodo(p_trabajador,periodo)<>'GENERAL') THEN
  PERFORM sgi_asesores_privado.incidencia_mutable(a,p_fecha); END IF;
END $$;
-- En las nuevas quincenas el guard compartido toma el lugar de comprobaciones
-- comerciales basadas exclusivamente en la ficha antigua. Las ramas legadas
-- siguen funcionando para fechas anteriores al corte.
DO $patch$
DECLARE d text; f regprocedure;
BEGIN
 f:=to_regprocedure('sgi_asesores_privado.guard_asistencia_cerrada()');
 IF f IS NOT NULL THEN
  d:=pg_get_functiondef(f);
  EXECUTE replace(d,'PERFORM 1 FROM public.com_asesores WHERE id_asesor=a FOR UPDATE;',
   'IF sgi_asesores_privado.motor_laboral_nuevo(sgi_asesores_privado.quincena_de_dia(f))
    AND (TG_OP<>''UPDATE'' OR sgi_asesores_privado.motor_laboral_nuevo(sgi_asesores_privado.quincena_de_dia(OLD.fecha))) THEN
    IF TG_OP=''DELETE'' THEN RETURN OLD; END IF; RETURN NEW; END IF;
    PERFORM 1 FROM public.com_asesores WHERE id_asesor=a FOR UPDATE;');
 END IF;
 f:=to_regprocedure('sgi_asesores_privado.guard_condicion_cerrada()');
 IF f IS NOT NULL THEN
  d:=pg_get_functiondef(f);
  EXECUTE replace(d,'PERFORM 1 FROM public.com_asesores WHERE id_asesor=NEW.id_asesor FOR UPDATE;',
   'IF sgi_asesores_privado.motor_laboral_nuevo(sgi_asesores_privado.quincena_de_dia(NEW.desde)) THEN RETURN NEW; END IF;
    PERFORM 1 FROM public.com_asesores WHERE id_asesor=NEW.id_asesor FOR UPDATE;');
 END IF;
 f:=to_regprocedure('sgi_asesores_privado.liquidacion_cambio_fuente()');
 IF f IS NOT NULL THEN
  d:=pg_get_functiondef(f);
  d:=replace(d,'IF TG_TABLE_NAME=''asistencias'' THEN PERFORM','IF TG_TABLE_NAME=''asistencias'' THEN
   IF sgi_asesores_privado.motor_laboral_nuevo(sgi_asesores_privado.quincena_de_dia(NEW.fecha)) THEN RETURN NEW; END IF; PERFORM');
  d:=replace(d,'ELSIF TG_TABLE_NAME=''condiciones_laborales'' THEN','ELSIF TG_TABLE_NAME=''condiciones_laborales'' THEN
   IF sgi_asesores_privado.motor_laboral_nuevo(sgi_asesores_privado.quincena_de_dia(NEW.desde)) THEN RETURN NEW; END IF;');
  EXECUTE d;
 END IF;
 d:=pg_get_functiondef('public.sp_asesores_marcar_v1(bigint,text,text,numeric,numeric,numeric)'::regprocedure);
 IF strpos(d,'l.id_asesor=a AND hoy BETWEEN')=0 THEN RAISE EXCEPTION 'RRHH_CIERRE_MARCAR_ANCLA'; END IF;
 EXECUTE replace(d,'l.id_asesor=a AND hoy BETWEEN','l.id_asesor=a AND (NOT sgi_asesores_privado.motor_laboral_nuevo(sgi_asesores_privado.quincena_de_dia(hoy)) OR sgi_asesores_privado.canal_laboral_periodo(w,sgi_asesores_privado.quincena_de_dia(hoy))<>''GENERAL'') AND hoy BETWEEN');
 d:=pg_get_functiondef('sgi_asesores_privado.validar_presencia_automatica(bigint,timestamptz)'::regprocedure);
 IF strpos(d,'l.id_trabajador=w.id_trabajador OR l.id_asesor=asesor')=0 THEN RAISE EXCEPTION 'RRHH_CIERRE_AUTO_ANCLA'; END IF;
 EXECUTE replace(d,'l.id_trabajador=w.id_trabajador OR l.id_asesor=asesor','l.id_trabajador=w.id_trabajador OR (l.id_asesor=asesor AND (NOT sgi_asesores_privado.motor_laboral_nuevo(l.periodo) OR sgi_asesores_privado.canal_laboral_periodo(w.id_trabajador,l.periodo)<>''GENERAL''))');
END $patch$;

-- Los permisos y ausencias justificadas explícitamente aprobados no se
-- convierten en faltas. No se inventan exclusiones o decisiones humanas.
DO $patch$
DECLARE d text; a constant text:='IF a.estado=''FALTA_PENDIENTE'' THEN PERFORM public.sp_asesores_asistencia_decidir_v1(p_actor,a.id_asistencia,a.version,''JUSTIFICADA'',p_motivo); END IF;';
BEGIN
 d:=pg_get_functiondef('public.sp_rrhh_incidencia_decidir_v1(bigint,bigint,date,integer,text,text)'::regprocedure);
 IF strpos(d,a)=0 THEN RAISE EXCEPTION 'RRHH_EXCLUSION_ANCLA'; END IF;
 EXECUTE replace(d,a,a||'
  IF a.id_asistencia IS NULL AND r.id IS NOT NULL AND r.tipo IN (''PERMISO'',''DESCANSO_MEDICO'',''VACACIONES'',''FERIADO'',''CAMPO'')
   AND d->>''idEntrada'' IS NULL AND d->>''idSalida'' IS NULL THEN
   PERFORM public.sp_rrhh_asistencia_registrar_v1(p_actor,p_trabajador,p_fecha,''EXCLUIDA'',p_motivo);
  END IF;');
 d:=pg_get_functiondef('sgi_asesores_privado.incidencia_estado_rrhh(bigint,date)'::regprocedure);
 IF strpos(d,'IF economico IS NULL AND i.id IS NULL')=0 THEN RAISE EXCEPTION 'RRHH_EXCLUSION_ESTADO_ANCLA'; END IF;
 EXECUTE replace(d,'IF economico IS NULL AND i.id IS NULL','IF (economico IS NULL OR economico->>''estado''=''SIN_DESCUENTO'') AND i.id IS NULL');
END $patch$;
REVOKE ALL ON FUNCTION sgi_asesores_privado.quincena_de_dia(date),sgi_asesores_privado.proteger_periodo_laboral(bigint,date,date,text) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
COMMIT;
