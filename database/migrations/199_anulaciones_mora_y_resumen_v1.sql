-- 199: Deteccion de mora consecutiva y trazabilidad del expediente.
-- No resuelve contratos ni libera lotes por mera deteccion de mora.
BEGIN;
ALTER TABLE public.crm_solicitudes_anulacion DROP CONSTRAINT crm_solicitudes_anulacion_categoria_motivo_check,
 DROP CONSTRAINT ck_crm_solicitud_origen_sistema;
ALTER TABLE public.crm_solicitudes_anulacion ADD CONSTRAINT crm_solicitudes_anulacion_categoria_motivo_check CHECK(categoria_motivo IN ('DESISTIMIENTO_CLIENTE','MUTUO_ACUERDO','ERROR_COMERCIAL','INCUMPLIMIENTO','OTRO','PLAZO_VENCIDO','MORA_TRES_CUOTAS')),
 ADD CONSTRAINT ck_crm_solicitud_origen_sistema CHECK(
 (categoria_motivo='PLAZO_VENCIDO' AND tipo_operacion='SEPARACION' AND estado='EJECUTADA' AND id_usuario_solicitante IS NULL AND id_usuario_decision IS NULL AND id_usuario_ejecucion IS NULL)
 OR (categoria_motivo='MORA_TRES_CUOTAS' AND tipo_operacion='VENTA' AND id_usuario_solicitante IS NULL)
 OR (categoria_motivo NOT IN ('PLAZO_VENCIDO','MORA_TRES_CUOTAS') AND id_usuario_solicitante IS NOT NULL));
CREATE FUNCTION sgi_finanzas_privado.fn_crm_mora_tres_cuotas_v1(p_corte date)
RETURNS TABLE(id_venta bigint,id_plan_pago bigint,cuotas integer[],saldo numeric)
LANGUAGE sql STABLE SET search_path TO pg_catalog,public,pg_temp AS $$
 WITH vencidas AS (
 SELECT a.*,a.numero_cuota-row_number() OVER(PARTITION BY a.id_plan_pago ORDER BY a.numero_cuota) tramo
 FROM public.fn_fin_alertas_cuotas_base_v1(p_corte) a
 JOIN public.ven_ventas v USING(id_venta) JOIN public.cfg_estados_venta e USING(id_estado_venta)
 WHERE a.tipo_alerta='CUOTA_VENCIDA' AND a.saldo_cuota>0 AND a.fecha_vencimiento<p_corte AND e.codigo IN ('CONFIRMADA','CONTRATADA')
 ), grupos AS (
 SELECT v.id_venta,v.id_plan_pago,array_agg(v.numero_cuota ORDER BY v.numero_cuota) cuotas,sum(v.saldo_cuota) saldo
 FROM vencidas v GROUP BY v.id_venta,v.id_plan_pago,v.tramo HAVING count(*)>=3
 )
 SELECT DISTINCT ON(g.id_venta) g.id_venta,g.id_plan_pago,g.cuotas,g.saldo FROM grupos g
 ORDER BY g.id_venta,g.cuotas[1];
$$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_crm_mora_tres_cuotas_v1(date) FROM PUBLIC,anon,authenticated;
CREATE FUNCTION sgi_finanzas_privado.sp_crm_detectar_mora_tres_cuotas_v1() RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE candidato record; actual record; solicitud bigint; n integer:=0; corte date:=(now() AT TIME ZONE 'America/Lima')::date; lote bigint; estado text; motivo text;
BEGIN
 IF NOT pg_try_advisory_xact_lock(741199) THEN RETURN 0; END IF;
 FOR candidato IN SELECT * FROM sgi_finanzas_privado.fn_crm_mora_tres_cuotas_v1(corte) ORDER BY id_venta LOOP
  SELECT id_lote INTO lote FROM public.ven_ventas WHERE id_venta=candidato.id_venta;
  PERFORM 1 FROM public.inm_lotes WHERE id_lote=lote FOR UPDATE;
  SELECT e.codigo INTO estado FROM public.ven_ventas v JOIN public.cfg_estados_venta e USING(id_estado_venta) WHERE v.id_venta=candidato.id_venta FOR UPDATE OF v;
  IF estado NOT IN ('CONFIRMADA','CONTRATADA') THEN CONTINUE; END IF;
  SELECT * INTO actual FROM sgi_finanzas_privado.fn_crm_mora_tres_cuotas_v1(corte) WHERE id_venta=candidato.id_venta;
  IF NOT FOUND THEN CONTINUE; END IF;
  IF EXISTS(SELECT 1 FROM public.crm_solicitudes_anulacion s WHERE s.id_venta=candidato.id_venta AND s.estado NOT IN ('RECHAZADA','EJECUTADA','CANCELADA')) THEN CONTINUE; END IF;
  -- No reabrir repetidamente una mora ya evaluada con el mismo inicio de tramo.
  IF EXISTS(SELECT 1 FROM public.crm_solicitudes_anulacion s WHERE s.id_venta=candidato.id_venta AND s.categoria_motivo='MORA_TRES_CUOTAS' AND s.evidencias->0->>'idPlan' = actual.id_plan_pago::text AND s.evidencias->0->>'primeraCuota'=actual.cuotas[1]::text) THEN CONTINUE; END IF;
  motivo:='Incumplimiento: tres o más cuotas consecutivas vencidas con saldo pendiente. Cuotas '||array_to_string(actual.cuotas,', ')||'.';
  INSERT INTO public.crm_solicitudes_anulacion(tipo_operacion,id_venta,categoria_motivo,motivo,estado,requiere_revision_financiera,requiere_revision_legal,evidencias)
  VALUES('VENTA',actual.id_venta,'MORA_TRES_CUOTAS',motivo,'PENDIENTE_FINANZAS',true,true,jsonb_build_array(jsonb_build_object('idPlan',actual.id_plan_pago,'primeraCuota',actual.cuotas[1],'cuotas',actual.cuotas,'saldo',actual.saldo,'fechaCorte',corte)))
  ON CONFLICT DO NOTHING RETURNING id_solicitud INTO solicitud;
  IF solicitud IS NULL THEN CONTINUE; END IF;
  INSERT INTO public.crm_anulaciones_historial(id_solicitud,tipo_operacion,id_venta,evento,origen,motivo,estado_anterior_operacion,estado_nuevo_operacion,estados_antes,estados_despues,impacto_financiero,detalles)
  VALUES(solicitud,'VENTA',actual.id_venta,'MORA_TRES_CUOTAS_DETECTADA','SISTEMA',motivo,estado,estado,jsonb_build_object('venta',estado),jsonb_build_object('venta',estado,'solicitud','PENDIENTE_FINANZAS'),jsonb_build_object('saldoVencido',actual.saldo),jsonb_build_object('cuotas',actual.cuotas,'fechaCorte',corte));
  n:=n+1;
 END LOOP;
 RETURN n;
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_crm_detectar_mora_tres_cuotas_v1() FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user;
CREATE OR REPLACE FUNCTION public.fn_crm_resumen_financiero_anulacion_v1(p_tipo character varying, p_id_operacion bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_reserva bigint;
 v_snapshot jsonb;
 v_huella text;
BEGIN
 IF p_tipo NOT IN ('VENTA','SEPARACION')
    OR p_id_operacion IS NULL OR p_id_operacion<=0 THEN
   RAISE EXCEPTION 'DATOS_INVALIDOS|Identificadores de resumen financiero.';
 END IF;
 IF p_tipo='VENTA' THEN
   SELECT id_reserva INTO v_reserva FROM public.ven_ventas
   WHERE id_venta=p_id_operacion;
   IF NOT FOUND THEN RAISE EXCEPTION 'OPERACION_NO_EXISTE|No existe la venta.'; END IF;
 ELSE
   IF NOT EXISTS(SELECT 1 FROM public.ven_reservas WHERE id_reserva=p_id_operacion)
   THEN RAISE EXCEPTION 'OPERACION_NO_EXISTE|No existe la separacion.'; END IF;
   v_reserva:=p_id_operacion;
 END IF;

 WITH pagos AS (
   SELECT p.*
   FROM public.pag_pagos p
   WHERE (NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago) AND
     ((p_tipo='SEPARACION' AND p.id_reserva=p_id_operacion) OR (p_tipo='VENTA' AND (p.id_venta=p_id_operacion OR p.id_reserva=v_reserva))))
     OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=v_reserva)
 ), vouchers AS (
   SELECT vo.* FROM public.pag_vouchers vo
   JOIN pagos p ON p.id_pago=vo.id_pago
 ), planes AS (
   SELECT pp.* FROM public.pag_planes_pago pp
   WHERE p_tipo='VENTA' AND pp.id_venta=p_id_operacion
 ), cuotas AS (
   SELECT c.* FROM public.pag_cuotas c
   JOIN planes pp ON pp.id_plan_pago=c.id_plan_pago
 )
 SELECT jsonb_build_object(
   'pagosNoAnulados',
     (SELECT count(*) FROM pagos p JOIN public.cfg_estados_pago e
       ON e.id_estado_pago=p.id_estado_pago
       WHERE e.codigo<>'ANULADO'),
   'vouchersNoRechazados',
     (SELECT count(*) FROM vouchers vo JOIN public.cfg_estados_voucher e
       ON e.id_estado_voucher=vo.id_estado_voucher
       WHERE e.codigo<>'RECHAZADO'),
   'planesAbiertos',
     (SELECT count(*) FROM planes pp JOIN public.cfg_estados_plan_pago e
       ON e.id_estado_plan_pago=pp.id_estado_plan_pago
       WHERE pp.es_vigente OR e.codigo IN ('ACTIVO','PENDIENTE')),
   'cuotasNoAnuladas',
     (SELECT count(*) FROM cuotas c JOIN public.cfg_estados_cuota e
       ON e.id_estado_cuota=c.id_estado_cuota
       WHERE e.codigo<>'ANULADA'),
   'pagosHistoricos',(SELECT count(*) FROM pagos),
   'creditoDistribuido',coalesce((SELECT sum(d.monto) FROM public.pag_separaciones_grupo_distribucion_v1 d JOIN public.pag_pagos pg USING(id_pago) JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE d.id_reserva=v_reserva AND ep.codigo='CONFIRMADO'),0),
   'vouchersHistoricos',(SELECT count(*) FROM vouchers),
   'planesHistoricos',(SELECT count(*) FROM planes),
   'cuotasHistoricas',(SELECT count(*) FROM cuotas)
 ) INTO v_snapshot;

 WITH pagos AS (
   SELECT p.id_pago,p.id_estado_pago,p.monto,p.fecha_actualizacion
   FROM public.pag_pagos p
   WHERE (NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago) AND
     ((p_tipo='SEPARACION' AND p.id_reserva=p_id_operacion) OR (p_tipo='VENTA' AND (p.id_venta=p_id_operacion OR p.id_reserva=v_reserva))))
     OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=v_reserva)
 ), vouchers AS (
   SELECT vo.id_voucher,vo.id_estado_voucher,vo.fecha_actualizacion
   FROM public.pag_vouchers vo
   JOIN pagos p ON p.id_pago=vo.id_pago
 ), planes AS (
   SELECT pp.id_plan_pago,pp.id_estado_plan_pago,pp.es_vigente,
          pp.fecha_actualizacion
   FROM public.pag_planes_pago pp
   WHERE p_tipo='VENTA' AND pp.id_venta=p_id_operacion
 ), cuotas AS (
   SELECT c.id_cuota,c.id_estado_cuota,c.monto_cuota,c.fecha_actualizacion
   FROM public.pag_cuotas c JOIN planes pp ON pp.id_plan_pago=c.id_plan_pago
 )
 SELECT md5((
   jsonb_build_object(
    'pagos',coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY p.id_pago) FROM pagos p),'[]'::jsonb),
    'vouchers',coalesce((SELECT jsonb_agg(to_jsonb(vo) ORDER BY vo.id_voucher) FROM vouchers vo),'[]'::jsonb),
    'planes',coalesce((SELECT jsonb_agg(to_jsonb(pp) ORDER BY pp.id_plan_pago) FROM planes pp),'[]'::jsonb),
    'cuotas',coalesce((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.id_cuota) FROM cuotas c),'[]'::jsonb)
   )
 )::text) INTO v_huella;

 IF p_tipo='VENTA' THEN
   v_snapshot:=v_snapshot||jsonb_build_object(
    'declaracionesPendientes',(SELECT count(*) FROM public.ven_ventas_medios_pago WHERE id_venta=p_id_operacion AND monto_pendiente_revision>0 AND estado_revision IN ('PENDIENTE','APROBADO') AND NOT EXISTS(SELECT 1 FROM public.pag_pagos pg JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE pg.id_venta=p_id_operacion AND ep.codigo='CONFIRMADO' AND pg.id_plan_pago IS NULL)),
    'comprobantesVenta',(SELECT count(*) FROM public.ven_ventas_comprobantes WHERE id_venta=p_id_operacion),
    'importeDeclarado',coalesce((SELECT sum(monto_pendiente_revision) FROM public.ven_ventas_medios_pago WHERE id_venta=p_id_operacion),0),
    'desglosesPendientes',(SELECT count(*) FROM public.fin_ventas_desglose_comprobantes_v1 WHERE id_venta=p_id_operacion AND estado<>'CONCILIADO'));
   v_huella:=md5(v_huella||coalesce((SELECT jsonb_agg(to_jsonb(m))::text FROM public.ven_ventas_medios_pago m WHERE m.id_venta=p_id_operacion),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.id_comprobante)::text FROM public.ven_ventas_comprobantes c WHERE c.id_venta=p_id_operacion),'[]'));
   v_huella:=md5(v_huella||coalesce((SELECT jsonb_agg(to_jsonb(d) ORDER BY d.id_desglose)::text FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_venta=p_id_operacion),'[]'));
 ELSE
   v_snapshot:=v_snapshot||jsonb_build_object('declaracionesPendientes',0,'comprobantesVenta',0,'importeDeclarado',0,'desglosesPendientes',0);
 END IF;
 -- Separaciones agrupadas se valoran por su distribución, nunca por el pago completo.
 WITH importes AS (
  SELECT p.id_pago,p.monto,e.codigo estado
  FROM public.pag_pagos p JOIN public.cfg_estados_pago e USING(id_estado_pago)
  WHERE NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 g WHERE g.id_pago=p.id_pago)
    AND ((p_tipo='VENTA' AND p.id_venta=p_id_operacion) OR p.id_reserva=v_reserva)
  UNION ALL
  SELECT p.id_pago,d.monto,e.codigo
  FROM public.pag_separaciones_grupo_distribucion_v1 d JOIN public.pag_pagos p USING(id_pago) JOIN public.cfg_estados_pago e USING(id_estado_pago)
  WHERE d.id_reserva=v_reserva
 ), datos AS (
  SELECT i.*,EXISTS(SELECT 1 FROM public.fin_movimientos f JOIN public.cfg_estados_movimiento_financiero e USING(id_estado_movimiento_financiero) JOIN public.fin_categorias c USING(id_categoria) JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero) WHERE f.id_pago=i.id_pago AND e.codigo='CONFIRMADO' AND t.codigo='INGRESO') AS conciliado
  FROM importes i
 )
 SELECT v_snapshot||jsonb_build_object('importeConfirmado',coalesce(sum(monto) FILTER(WHERE estado='CONFIRMADO'),0),'importeConciliado',coalesce(sum(monto) FILTER(WHERE estado='CONFIRMADO' AND conciliado),0),'importeEnRevision',coalesce(sum(monto) FILTER(WHERE estado='REGISTRADO'),0)) INTO v_snapshot FROM datos;
 v_snapshot:=v_snapshot||jsonb_build_object('moneda',coalesce((SELECT m.codigo FROM public.ven_ventas v JOIN public.cfg_monedas m USING(id_moneda) WHERE p_tipo='VENTA' AND v.id_venta=p_id_operacion),(SELECT m.codigo FROM public.ven_reservas r JOIN public.cfg_monedas m USING(id_moneda) WHERE p_tipo='SEPARACION' AND r.id_reserva=p_id_operacion)));
 v_huella:=md5(v_huella||v_snapshot::text);
 RETURN v_snapshot || jsonb_build_object('huella',v_huella);
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_crm_solicitar_anulacion_v1(p_actor bigint, p_tipo character varying, p_id_operacion bigint, p_categoria character varying, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
    v_tipo text := upper(btrim(coalesce(p_tipo,'')));
    v_categoria text := upper(btrim(coalesce(p_categoria,'')));
    v_motivo text := btrim(coalesce(p_motivo,''));
    v_lote bigint;
    v_persona bigint;
    v_reserva_venta bigint;
    v_estado text;
    v_codigo text;
    v_id_contrato bigint;
    v_estado_contrato text;
    v_tiene_aprobacion boolean := false;
    v_autorizado_global boolean := false;
    v_alcance boolean := false;
    v_financiera boolean := false;
    v_legal boolean := false;
    v_hay_pagos boolean := false;
    v_hay_vouchers boolean := false;
    v_hay_plan boolean := false;
    v_hay_cuotas boolean := false;
    v_solicitud bigint;
    v_id_reserva bigint;
    v_id_venta bigint;
BEGIN
    IF p_actor IS NULL OR p_actor<=0 OR p_id_operacion IS NULL OR p_id_operacion<=0
       OR v_tipo NOT IN ('SEPARACION','VENTA')
       OR v_categoria NOT IN ('DESISTIMIENTO_CLIENTE','MUTUO_ACUERDO',
                              'ERROR_COMERCIAL','INCUMPLIMIENTO','OTRO')
       OR length(v_motivo) NOT BETWEEN 20 AND 2000 THEN
        RAISE EXCEPTION 'DATOS_INVALIDOS|Tipo, operacion, categoria o justificacion invalidos.';
    END IF;

    IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.create'),false) THEN
        RAISE EXCEPTION 'DENEGADO|No tiene permiso para crear solicitudes de Anulaciones.';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.seg_usuarios_roles ur
        JOIN public.seg_roles rol ON rol.id_rol=ur.id_rol
        WHERE ur.id_usuario=p_actor AND ur.activo
          AND ur.fecha_revocacion IS NULL AND rol.activo
          AND coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.create'::varchar),false)
    ) THEN
        RAISE EXCEPTION 'DENEGADO|Este rol no puede registrar solicitudes comerciales.';
    END IF;

    SELECT EXISTS (
        SELECT 1 FROM public.seg_usuarios_roles ur
        JOIN public.seg_roles rol ON rol.id_rol=ur.id_rol
        WHERE ur.id_usuario=p_actor AND ur.activo
          AND ur.fecha_revocacion IS NULL AND rol.activo
          AND coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.request_global'::varchar),false)
    ) INTO v_autorizado_global;

    -- Bloqueo consistente: lote -> reserva/venta.
    IF v_tipo='SEPARACION' THEN
        SELECT id_lote INTO v_lote
        FROM public.ven_reservas WHERE id_reserva=p_id_operacion;
    ELSE
        SELECT id_lote INTO v_lote
        FROM public.ven_ventas WHERE id_venta=p_id_operacion;
    END IF;

    IF v_lote IS NULL THEN
        RAISE EXCEPTION 'OPERACION_NO_EXISTE|No se encontro la operacion.';
    END IF;

    PERFORM 1 FROM public.inm_lotes WHERE id_lote=v_lote FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'LOTE_NO_EXISTE|No se encontro el lote relacionado.';
    END IF;

    IF v_tipo='SEPARACION' THEN
        SELECT r.codigo, er.codigo,r.id_persona
        INTO v_codigo,v_estado,v_persona
        FROM public.ven_reservas r
        JOIN public.cfg_estados_reserva er ON er.id_estado_reserva=r.id_estado_reserva
        WHERE r.id_reserva=p_id_operacion AND r.id_lote=v_lote
        FOR UPDATE OF r;

        IF v_estado NOT IN ('PENDIENTE','VIGENTE') THEN
            RAISE EXCEPTION 'OPERACION_NO_SOLICITABLE|La separacion no se encuentra activa.';
        END IF;

        SELECT v_autorizado_global OR EXISTS (
            SELECT 1 FROM public.ven_reservas r
            WHERE r.id_reserva=p_id_operacion AND r.id_usuario_registro=p_actor
        ) OR EXISTS (
            SELECT 1 FROM public.crm_prospectos pro
            JOIN public.crm_prospectos_intereses i
              ON i.id_prospecto=pro.id_prospecto
             AND i.id_proyecto=(SELECT id_proyecto FROM public.inm_lotes WHERE id_lote=v_lote)
             AND i.activo
            WHERE pro.id_persona=v_persona
              AND public.fn_crm_puede_consultar_prospecto(p_actor,pro.id_prospecto)
        ) INTO v_alcance;

        IF EXISTS (
            SELECT 1 FROM public.ven_ventas v
            JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
            WHERE v.id_reserva=p_id_operacion AND ev.codigo<>'ANULADA'
        ) THEN
            RAISE EXCEPTION 'OPERACION_NO_SOLICITABLE|La separacion tiene venta asociada; tramitar la venta.';
        END IF;

        v_id_reserva:=p_id_operacion;
    ELSE
        SELECT v.codigo,ev.codigo,v.id_reserva
        INTO v_codigo,v_estado,v_reserva_venta
        FROM public.ven_ventas v
        JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
        WHERE v.id_venta=p_id_operacion AND v.id_lote=v_lote
        FOR UPDATE OF v;

        IF v_estado NOT IN ('PENDIENTE','CONFIRMADA','CONTRATADA') THEN
            RAISE EXCEPTION 'OPERACION_NO_SOLICITABLE|El estado de la venta no permite solicitar anulacion.';
        END IF;

        SELECT v_autorizado_global OR EXISTS (
            SELECT 1 FROM public.ven_ventas v
            WHERE v.id_venta=p_id_operacion AND v.id_usuario_registro=p_actor
        ) OR EXISTS (
            SELECT 1
            FROM public.com_ventas_asesores va
            JOIN public.com_asesores a ON a.id_asesor=va.id_asesor
            JOIN public.seg_usuarios u ON u.id_persona=a.id_persona
            WHERE va.id_venta=p_id_operacion AND u.id_usuario=p_actor
        ) INTO v_alcance;

        SELECT c.id_contrato,ec.codigo
        INTO v_id_contrato,v_estado_contrato
        FROM public.ven_contratos c
        JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=c.id_estado_contrato
        WHERE c.id_venta=p_id_operacion
        ORDER BY c.id_contrato DESC LIMIT 1;

        SELECT EXISTS (
            SELECT 1 FROM public.ven_contratos_aprobaciones ap
            JOIN public.ven_contratos c ON c.id_contrato=ap.id_contrato
            WHERE c.id_venta=p_id_operacion AND ap.firma_revisada=true
        ) INTO v_tiene_aprobacion;

        v_legal:=(v_estado='CONTRATADA'
                  OR v_estado_contrato IN ('VIGENTE','RESUELTO','FINALIZADO')
                  OR v_tiene_aprobacion);
        v_id_venta:=p_id_operacion;
    END IF;

    IF NOT coalesce(v_alcance,false) THEN
        RAISE EXCEPTION 'DENEGADO|Sin acceso a la operacion comercial indicada.';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.crm_solicitudes_anulacion s
        WHERE s.tipo_operacion=v_tipo
          AND (s.id_reserva=v_id_reserva OR s.id_venta=v_id_venta)
          AND s.estado NOT IN ('RECHAZADA','EJECUTADA','CANCELADA')
    ) THEN
        RAISE EXCEPTION 'SOLICITUD_DUPLICADA|Ya existe una solicitud de anulacion abierta.';
    END IF;

    SELECT EXISTS (
        SELECT 1 FROM public.pag_pagos p
        JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
        WHERE ((NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago) AND ((v_id_reserva IS NOT NULL AND p.id_reserva=v_id_reserva)
           OR (v_id_venta IS NOT NULL AND
              (p.id_venta=v_id_venta OR
                (v_reserva_venta IS NOT NULL AND p.id_reserva=v_reserva_venta))))) OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=coalesce(v_id_reserva,v_reserva_venta)))
          AND ep.codigo<>'ANULADO'
    ) INTO v_hay_pagos;

    SELECT EXISTS (
        SELECT 1 FROM public.pag_vouchers vo
        JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=vo.id_estado_voucher
        JOIN public.pag_pagos p ON p.id_pago=vo.id_pago
        WHERE ((NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago) AND ((v_id_reserva IS NOT NULL AND p.id_reserva=v_id_reserva)
           OR (v_id_venta IS NOT NULL AND
              (p.id_venta=v_id_venta OR
                (v_reserva_venta IS NOT NULL AND p.id_reserva=v_reserva_venta))))) OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=coalesce(v_id_reserva,v_reserva_venta)))
          AND ev.codigo<>'RECHAZADO'
    ) INTO v_hay_vouchers;

    SELECT EXISTS (
        SELECT 1 FROM public.pag_planes_pago pp
        WHERE v_id_venta IS NOT NULL AND pp.id_venta=v_id_venta
    ) INTO v_hay_plan;

    SELECT EXISTS (
        SELECT 1 FROM public.pag_cuotas cu
        JOIN public.pag_planes_pago pp ON pp.id_plan_pago=cu.id_plan_pago
        WHERE v_id_venta IS NOT NULL AND pp.id_venta=v_id_venta
    ) INTO v_hay_cuotas;

    v_financiera:=v_hay_pagos OR v_hay_vouchers OR v_hay_plan OR v_hay_cuotas OR (v_tipo='VENTA' AND EXISTS(SELECT 1 FROM public.ven_ventas_medios_pago WHERE id_venta=v_id_venta AND monto_pendiente_revision>0)) OR (v_tipo='VENTA' AND EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes WHERE id_venta=v_id_venta));

    INSERT INTO public.crm_solicitudes_anulacion (
      tipo_operacion,id_reserva,id_venta,categoria_motivo,motivo,
      estado,requiere_revision_financiera,requiere_revision_legal,
      id_usuario_solicitante
    ) VALUES (
      v_tipo,v_id_reserva,v_id_venta,v_categoria,v_motivo,
      'SOLICITADA',v_financiera,v_legal,p_actor
    ) RETURNING id_solicitud INTO v_solicitud;

    INSERT INTO public.crm_anulaciones_historial (
      id_solicitud,tipo_operacion,id_reserva,id_venta,id_contrato,
      evento,origen,id_usuario_actor,motivo,
      estado_anterior_operacion,estado_nuevo_operacion,
      estados_antes,estados_despues,impacto_financiero,detalles
    ) VALUES (
      v_solicitud,v_tipo,v_id_reserva,v_id_venta,v_id_contrato,
      'SOLICITUD_REGISTRADA','USUARIO',p_actor,v_motivo,
      v_estado,v_estado,
      jsonb_build_object('operacion',v_estado,'contrato',v_estado_contrato),
      jsonb_build_object('operacion',v_estado,'solicitud','SOLICITADA'),
      jsonb_build_object('requiereRevision',v_financiera,
                         'pagos',v_hay_pagos,'vouchers',v_hay_vouchers,
                         'planes',v_hay_plan,'cuotas',v_hay_cuotas),
      jsonb_build_object('categoria',v_categoria,'idLote',v_lote,
                         'codigoOperacion',v_codigo,'requiereRevisionLegal',v_legal)
    );

    RETURN jsonb_build_object(
      'success',true,'idSolicitud',v_solicitud,
      'tipoOperacion',v_tipo,'idOperacion',p_id_operacion,'codigoOperacion',v_codigo,
      'estadoSolicitud','SOLICITADA','estadoOperacion',v_estado,
      'requiereRevisionFinanciera',v_financiera,
      'requiereRevisionLegal',v_legal,
      'mensaje','Solicitud registrada para revision. La operacion no ha sido anulada.'
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_crm_decidir_solicitud_anulacion_v1(p_actor bigint, p_solicitud bigint, p_version_esperada integer, p_accion character varying, p_justificacion text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
    v_accion text := upper(btrim(coalesce(p_accion,'')));
    v_justificacion text := btrim(coalesce(p_justificacion,''));
    v_s public.crm_solicitudes_anulacion%ROWTYPE;
    v_estado_nuevo text;
    v_evento text;
    v_estado_operacion text;
    v_estado_contrato text;
    v_id_contrato bigint;
    v_reserva_venta bigint;
    v_operacion bigint;
    v_financiero_actual boolean := false;
    v_legal_actual boolean := false;
    v_tiene_pagos boolean := false;
    v_tiene_vouchers boolean := false;
    v_tiene_planes boolean := false;
    v_tiene_cuotas boolean := false;
    v_financiero boolean;
    v_legal boolean;
    v_requiere_decision boolean;
    v_revision_resultado text;
    v_revision_huella text;
    v_revision_usuario bigint;
    v_resumen_financiero jsonb;
    v_legal_revision public.crm_anulaciones_revisiones%ROWTYPE;
    v_legal_evidencia public.crm_anulaciones_evidencias_legales%ROWTYPE;
    v_legal_storage_id uuid;
    v_legal_storage_updated timestamptz;
    v_legal_storage_mime text;
    v_legal_storage_size bigint;
    v_legal_reviewer_activo boolean;
BEGIN
    IF p_actor IS NULL OR p_actor<=0
       OR p_solicitud IS NULL OR p_solicitud<=0
       OR p_version_esperada IS NULL OR p_version_esperada<=0
       OR v_accion NOT IN ('INICIAR_REVISION','DERIVAR_FINANZAS',
                           'DERIVAR_LEGAL','APROBAR','RECHAZAR')
       OR length(v_justificacion) NOT BETWEEN 20 AND 2000 THEN
        RAISE EXCEPTION 'DATOS_INVALIDOS|Solicitud, version, accion o justificacion invalida (20-2000 caracteres).';
    END IF;

    -- Decisión mediante permisos efectivos; conservar las restricciones de independencia.
    IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
       p_actor,CASE WHEN v_accion='RECHAZAR'
                 THEN 'annulments.reject'::varchar
                 ELSE 'annulments.approve'::varchar END),false)
       OR NOT EXISTS (
          SELECT 1 FROM public.seg_usuarios_roles ur
          JOIN public.seg_roles rol ON rol.id_rol=ur.id_rol
          WHERE ur.id_usuario=p_actor
            AND ur.activo AND ur.fecha_revocacion IS NULL
            AND rol.activo AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.reject'::varchar),false))
       ) THEN
        RAISE EXCEPTION 'DENEGADO|Se requiere permiso de aprobación o rechazo de anulaciones.';
    END IF;

    SELECT * INTO v_s FROM public.crm_solicitudes_anulacion
    WHERE id_solicitud=p_solicitud
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'SOLICITUD_NO_EXISTE|No existe la solicitud indicada.';
    END IF;

    IF v_s.version<>p_version_esperada THEN
        RAISE EXCEPTION 'VERSION_DESACTUALIZADA|La solicitud fue modificada; recargue antes de decidir.';
    END IF;

    IF v_s.estado NOT IN (
       'SOLICITADA','EN_REVISION','PENDIENTE_FINANZAS','PENDIENTE_LEGAL'
    ) THEN
        RAISE EXCEPTION 'SOLICITUD_CERRADA|Esta solicitud no admite otra decision.';
    END IF;

    v_operacion:=coalesce(v_s.id_venta,v_s.id_reserva);

    IF NOT public.fn_crm_puede_consultar_operacion_anulacion_v1(
        p_actor,v_s.tipo_operacion,v_operacion) THEN
        RAISE EXCEPTION 'DENEGADO|La operacion no esta en el alcance autorizado.';
    END IF;

    -- Leer el estado actual: no se debe aprobar a partir de datos obsoletos.
    IF v_s.tipo_operacion='SEPARACION' THEN
        SELECT er.codigo
        INTO v_estado_operacion
        FROM public.ven_reservas r
        JOIN public.cfg_estados_reserva er ON er.id_estado_reserva=r.id_estado_reserva
        WHERE r.id_reserva=v_s.id_reserva;
    ELSE
        SELECT ev.codigo,v.id_reserva
        INTO v_estado_operacion,v_reserva_venta
        FROM public.ven_ventas v
        JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
        WHERE v.id_venta=v_s.id_venta;

        SELECT c.id_contrato,ec.codigo
        INTO v_id_contrato,v_estado_contrato
        FROM public.ven_contratos c
        JOIN public.cfg_estados_contrato ec
          ON ec.id_estado_contrato=c.id_estado_contrato
        WHERE c.id_venta=v_s.id_venta
        ORDER BY c.id_contrato DESC LIMIT 1;

        v_legal_actual:=v_estado_operacion='CONTRATADA'
          OR v_estado_contrato IN ('VIGENTE','RESUELTO','FINALIZADO')
          OR EXISTS (
             SELECT 1 FROM public.ven_contratos_aprobaciones ap
             JOIN public.ven_contratos c ON c.id_contrato=ap.id_contrato
             WHERE c.id_venta=v_s.id_venta AND ap.firma_revisada=true
          );
    END IF;

    -- Si alguien pagó tras la solicitud, el riesgo debe detectarse igualmente.
    SELECT EXISTS (
      SELECT 1 FROM public.pag_pagos p
      JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
      WHERE ((NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago) AND (
         (v_s.id_reserva IS NOT NULL AND p.id_reserva=v_s.id_reserva)
         OR (v_s.id_venta IS NOT NULL AND
             (p.id_venta=v_s.id_venta
              OR (v_reserva_venta IS NOT NULL AND p.id_reserva=v_reserva_venta)))
      )) OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=coalesce(v_s.id_reserva,v_reserva_venta))) AND ep.codigo<>'ANULADO'
    ) INTO v_tiene_pagos;

    SELECT EXISTS (
      SELECT 1 FROM public.pag_vouchers vo
      JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=vo.id_estado_voucher
      JOIN public.pag_pagos p ON p.id_pago=vo.id_pago
      WHERE ((NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago) AND (
         (v_s.id_reserva IS NOT NULL AND p.id_reserva=v_s.id_reserva)
         OR (v_s.id_venta IS NOT NULL AND
             (p.id_venta=v_s.id_venta
              OR (v_reserva_venta IS NOT NULL AND p.id_reserva=v_reserva_venta)))
      )) OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=coalesce(v_s.id_reserva,v_reserva_venta))) AND ev.codigo<>'RECHAZADO'
    ) INTO v_tiene_vouchers;

    SELECT EXISTS (
       SELECT 1 FROM public.pag_planes_pago pp
       WHERE v_s.id_venta IS NOT NULL AND pp.id_venta=v_s.id_venta
    ) INTO v_tiene_planes;

    SELECT EXISTS (
       SELECT 1 FROM public.pag_cuotas cu
       JOIN public.pag_planes_pago pp ON pp.id_plan_pago=cu.id_plan_pago
       WHERE v_s.id_venta IS NOT NULL AND pp.id_venta=v_s.id_venta
    ) INTO v_tiene_cuotas;

    v_financiero_actual:=v_tiene_pagos OR v_tiene_vouchers
                         OR v_tiene_planes OR v_tiene_cuotas;
    v_financiero:=v_s.requiere_revision_financiera OR v_financiero_actual OR (v_s.tipo_operacion='VENTA' AND EXISTS(SELECT 1 FROM public.ven_ventas_medios_pago WHERE id_venta=v_s.id_venta AND monto_pendiente_revision>0)) OR (v_s.tipo_operacion='VENTA' AND EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes WHERE id_venta=v_s.id_venta));
    v_legal:=v_s.requiere_revision_legal OR v_legal_actual;

    IF v_accion='INICIAR_REVISION' THEN
        IF v_s.estado<>'SOLICITADA' THEN
            RAISE EXCEPTION 'TRANSICION_INVALIDA|Solo una solicitud nueva puede iniciarse en revision.';
        END IF;
        v_estado_nuevo:='EN_REVISION';
        v_evento:='REVISION_INICIADA';
    ELSIF v_accion='DERIVAR_FINANZAS' THEN
        IF v_s.estado='PENDIENTE_FINANZAS' THEN
            RAISE EXCEPTION 'TRANSICION_INVALIDA|La solicitud ya esta pendiente de Finanzas.';
        END IF;
        v_financiero:=true;
        v_estado_nuevo:='PENDIENTE_FINANZAS';
        v_evento:='DERIVADA_FINANZAS';
    ELSIF v_accion='DERIVAR_LEGAL' THEN
        IF v_s.tipo_operacion<>'VENTA' THEN RAISE EXCEPTION 'TRANSICION_INVALIDA|La revision contractual corresponde a ventas.'; END IF;
        IF v_s.estado='PENDIENTE_LEGAL' THEN
            RAISE EXCEPTION 'TRANSICION_INVALIDA|La solicitud ya esta pendiente de Legal.';
        END IF;
        v_legal:=true;
        v_estado_nuevo:='PENDIENTE_LEGAL';
        v_evento:='DERIVADA_LEGAL';
    ELSIF v_accion='APROBAR' THEN
        IF p_actor=v_s.id_usuario_solicitante THEN RAISE EXCEPTION 'DENEGADO|El solicitante no puede aprobar su propia anulacion.'; END IF;
        IF v_s.categoria_motivo='MORA_TRES_CUOTAS' AND NOT EXISTS(SELECT 1 FROM sgi_finanzas_privado.fn_crm_mora_tres_cuotas_v1((now() AT TIME ZONE 'America/Lima')::date) a WHERE a.id_venta=v_s.id_venta) THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|La mora de tres cuotas ya no se cumple. Revise el expediente.'; END IF;
        IF v_s.estado NOT IN ('SOLICITADA','EN_REVISION') THEN
            RAISE EXCEPTION 'REVISION_OBLIGATORIA|No se puede aprobar una solicitud derivada sin cerrar formalmente su revision.';
        END IF;
        IF (
           (v_s.tipo_operacion='SEPARACION'
              AND v_estado_operacion NOT IN ('PENDIENTE','VIGENTE'))
           OR
           (v_s.tipo_operacion='VENTA'
              AND v_estado_operacion NOT IN ('PENDIENTE','CONFIRMADA','CONTRATADA'))
           OR v_estado_operacion IS NULL
        ) THEN
            RAISE EXCEPTION 'OPERACION_NO_SOLICITABLE|La operacion ya no admite anulacion.';
        END IF;
        IF v_s.tipo_operacion='SEPARACION' AND EXISTS (
          SELECT 1 FROM public.ven_ventas v
          JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
          WHERE v.id_reserva=v_s.id_reserva AND ev.codigo<>'ANULADA'
        ) THEN
            RAISE EXCEPTION 'OPERACION_NO_SOLICITABLE|La separacion ya esta asociada a una venta activa.';
        END IF;
        -- El expediente conserva el indicador de que requirió revisión.
        -- Para aprobar se exige un dictamen financiero conforme, vigente y
        -- emitido por un usuario distinto del gerente que decide.
        IF v_financiero THEN
            SELECT r.resultado,r.detalle_revision->>'huella',r.id_usuario_revisor
            INTO v_revision_resultado,v_revision_huella,v_revision_usuario
            FROM public.crm_anulaciones_revisiones r
            WHERE r.id_solicitud=v_s.id_solicitud
              AND r.tipo_revision='FINANCIERA'
            ORDER BY r.fecha_revision DESC,r.id_revision DESC
            LIMIT 1;

            IF v_revision_resultado IS DISTINCT FROM 'CONFORME'
               OR v_revision_usuario IS NULL
               OR v_revision_usuario=p_actor THEN
                RAISE EXCEPTION 'REVISION_OBLIGATORIA|Se requiere dictamen financiero conforme e independiente.';
            END IF;

            v_resumen_financiero :=
                public.fn_crm_resumen_financiero_anulacion_v1(
                    v_s.tipo_operacion,v_operacion);

            IF v_revision_huella IS DISTINCT FROM
                 (v_resumen_financiero->>'huella')
               OR (v_resumen_financiero->>'declaracionesPendientes')::bigint>0
               OR (v_resumen_financiero->>'desglosesPendientes')::bigint>0
               OR (v_resumen_financiero->>'pagosNoAnulados')::bigint>0
               OR (v_resumen_financiero->>'vouchersNoRechazados')::bigint>0
               OR (v_resumen_financiero->>'planesAbiertos')::bigint>0
               OR (v_resumen_financiero->>'cuotasNoAnuladas')::bigint>0
               OR (v_resumen_financiero->>'pagosHistoricos')::bigint>0
               OR (v_resumen_financiero->>'vouchersHistoricos')::bigint>0 THEN
                RAISE EXCEPTION 'REVISION_DESACTUALIZADA|Cambió la situación financiera o falta soporte verificable.';
            END IF;
        END IF;

        -- Solo un dictamen jurídico favorable, vigente e independiente
        -- habilita la aprobación; no ejecuta la anulación.
        IF v_legal THEN
            SELECT * INTO v_legal_revision
            FROM public.crm_anulaciones_revisiones r
            WHERE r.id_solicitud=v_s.id_solicitud
              AND r.tipo_revision='LEGAL'
            ORDER BY r.fecha_revision DESC,r.id_revision DESC
            LIMIT 1;

            IF NOT FOUND OR v_legal_revision.resultado<>'CONFORME'
               OR v_legal_revision.id_usuario_revisor=p_actor
               OR v_legal_revision.referencia_evidencia IS NULL
               OR v_legal_revision.referencia_evidencia !~ '^[0-9]+$' THEN
                RAISE EXCEPTION 'REVISION_LEGAL_OBLIGATORIA|Se requiere dictamen jurídico conforme e independiente.';
            END IF;

            SELECT (
                coalesce(public.fn_usuario_tiene_permiso_seguridad(
                    v_legal_revision.id_usuario_revisor,'annulments.review_legal'::varchar),false)
                AND EXISTS(
                    SELECT 1 FROM public.seg_usuarios_roles ur
                    JOIN public.seg_roles rol ON rol.id_rol=ur.id_rol
                    WHERE ur.id_usuario=v_legal_revision.id_usuario_revisor
                      AND ur.activo AND ur.fecha_revocacion IS NULL
                      AND rol.activo AND coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.review_legal'::varchar),false)
                )
                AND NOT EXISTS(
                    SELECT 1 FROM public.seg_usuarios_roles ur
                    JOIN public.seg_roles rol ON rol.id_rol=ur.id_rol
                    WHERE ur.id_usuario=v_legal_revision.id_usuario_revisor
                      AND ur.activo AND ur.fecha_revocacion IS NULL
                      AND rol.activo AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.reject'::varchar),false))
                )
            ) INTO v_legal_reviewer_activo;

            IF NOT coalesce(v_legal_reviewer_activo,false)
               OR v_legal_revision.id_usuario_revisor=v_s.id_usuario_solicitante THEN
                RAISE EXCEPTION 'REVISION_LEGAL_OBLIGATORIA|El revisor jurídico ya no está autorizado o es incompatible.';
            END IF;

            SELECT * INTO v_legal_evidencia
            FROM public.crm_anulaciones_evidencias_legales e
            WHERE e.id_evidencia=v_legal_revision.referencia_evidencia::bigint
              AND e.id_solicitud=v_s.id_solicitud;

            IF NOT FOUND OR
               v_legal_evidencia.tipo_documento NOT IN ('INFORME_LEGAL','ACUERDO_RESOLUCION')
               OR v_legal_revision.detalle_revision->>'idContrato' IS DISTINCT FROM
                   v_id_contrato::text
               OR v_legal_revision.detalle_revision->>'estadoContrato' IS DISTINCT FROM
                   v_estado_contrato
               OR v_legal_revision.detalle_revision->>'estadoVenta' IS DISTINCT FROM
                   v_estado_operacion
               OR v_legal_revision.detalle_revision->>'sha256' IS DISTINCT FROM
                   btrim(v_legal_evidencia.hash_sha256)
               OR v_legal_revision.detalle_revision->>'storageObjectId' IS DISTINCT FROM
                   v_legal_evidencia.storage_object_id::text
               OR (v_legal_revision.detalle_revision->>'storageUpdatedAt')::timestamptz
                   IS DISTINCT FROM v_legal_evidencia.storage_updated_at THEN
                RAISE EXCEPTION 'REVISION_LEGAL_DESACTUALIZADA|El documento, venta o contrato cambió desde el dictamen.';
            END IF;

            SELECT o.id,o.updated_at,o.metadata->>'mimetype',
                   CASE WHEN (o.metadata->>'size') ~ '^[0-9]+$'
                     THEN (o.metadata->>'size')::bigint ELSE NULL END
            INTO v_legal_storage_id,v_legal_storage_updated,
                 v_legal_storage_mime,v_legal_storage_size
            FROM storage.objects o
            WHERE o.bucket_id=v_legal_evidencia.bucket
              AND o.name=v_legal_evidencia.clave_archivo;

            IF v_legal_storage_id IS DISTINCT FROM v_legal_evidencia.storage_object_id
               OR v_legal_storage_updated IS DISTINCT FROM v_legal_evidencia.storage_updated_at
               OR v_legal_storage_mime IS DISTINCT FROM 'application/pdf'
               OR v_legal_storage_size IS DISTINCT FROM v_legal_evidencia.tamano_bytes THEN
                RAISE EXCEPTION 'REVISION_LEGAL_DESACTUALIZADA|El PDF legal fue reemplazado o retirado.';
            END IF;
        END IF;
        v_estado_nuevo:='APROBADA';
        v_evento:='SOLICITUD_APROBADA';
    ELSE
        v_estado_nuevo:='RECHAZADA';
        v_evento:='SOLICITUD_RECHAZADA';
    END IF;

    v_requiere_decision:=v_estado_nuevo IN ('APROBADA','RECHAZADA');

    UPDATE public.crm_solicitudes_anulacion
    SET estado=v_estado_nuevo,
        requiere_revision_financiera=v_financiero,
        requiere_revision_legal=v_legal,
        id_usuario_decision=CASE WHEN v_requiere_decision
                                 THEN p_actor ELSE id_usuario_decision END,
        fecha_decision=CASE WHEN v_requiere_decision
                            THEN now() ELSE fecha_decision END,
        justificacion_decision=CASE WHEN v_requiere_decision
                                    THEN v_justificacion ELSE justificacion_decision END,
        fecha_actualizacion=now(),
        version=version+1
    WHERE id_solicitud=v_s.id_solicitud AND version=p_version_esperada;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'VERSION_DESACTUALIZADA|No se pudo actualizar la solicitud.';
    END IF;

    INSERT INTO public.crm_anulaciones_historial (
      id_solicitud,tipo_operacion,id_reserva,id_venta,id_contrato,
      evento,origen,id_usuario_actor,motivo,
      estado_anterior_operacion,estado_nuevo_operacion,
      estados_antes,estados_despues,impacto_financiero,detalles
    ) VALUES (
      v_s.id_solicitud,v_s.tipo_operacion,v_s.id_reserva,v_s.id_venta,
      v_id_contrato,v_evento,'USUARIO',p_actor,v_justificacion,
      v_estado_operacion,v_estado_operacion,
      jsonb_build_object('operacion',v_estado_operacion,
                         'solicitud',v_s.estado,
                         'version',v_s.version),
      jsonb_build_object('operacion',v_estado_operacion,
                         'solicitud',v_estado_nuevo,
                         'version',v_s.version+1),
      jsonb_build_object('requiereRevisionFinanciera',v_financiero,
                         'pagos',v_tiene_pagos,
                         'vouchers',v_tiene_vouchers,
                         'planes',v_tiene_planes,
                         'cuotas',v_tiene_cuotas),
      jsonb_build_object('accion',v_accion,
                         'requiereRevisionLegal',v_legal,
                         'estadoContrato',v_estado_contrato,
                         'ejecucionRealizada',false)
    );

    RETURN jsonb_build_object(
      'success',true,'idSolicitud',v_s.id_solicitud,
      'estadoAnterior',v_s.estado,'estadoSolicitud',v_estado_nuevo,
      'version',v_s.version+1,
      'requiereRevisionFinanciera',v_financiero,
      'requiereRevisionLegal',v_legal,
      'operacionModificada',false,
      'mensaje','Decision registrada; no se modifico la operacion comercial.'
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_crm_registrar_revision_financiera_anulacion_v1(p_actor bigint, p_solicitud bigint, p_version_esperada integer, p_resultado character varying, p_sustento text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_resultado text := upper(btrim(coalesce(p_resultado,'')));
 v_sustento text := btrim(coalesce(p_sustento,''));
 v_s public.crm_solicitudes_anulacion%ROWTYPE;
 v_resumen jsonb;
 v_id_revision bigint;
 v_nuevo_estado text;
 v_id_contrato bigint;
 v_codigo_operacion text;
 v_estado_actual text;
BEGIN
 IF p_actor IS NULL OR p_actor<=0
    OR p_solicitud IS NULL OR p_solicitud<=0
    OR p_version_esperada IS NULL OR p_version_esperada<1
    OR v_resultado NOT IN ('CONFORME','OBSERVADA','NO_PROCEDE')
    OR length(v_sustento) NOT BETWEEN 40 AND 2000 THEN
   RAISE EXCEPTION 'DATOS_INVALIDOS|Revisor, solicitud, version, resultado y sustento son obligatorios.';
 END IF;

 -- El dictamen solo lo registra personal de Finanzas; no Gerencia.
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
    p_actor,'annulments.review_finance'::varchar),false)
    OR NOT EXISTS (
       SELECT 1 FROM public.seg_usuarios_roles ur
       JOIN public.seg_roles r ON r.id_rol=ur.id_rol
       WHERE ur.id_usuario=p_actor AND ur.activo
         AND ur.fecha_revocacion IS NULL AND r.activo
         AND coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.review_finance'::varchar),false)
    )
    OR EXISTS (
       SELECT 1 FROM public.seg_usuarios_roles ur
       JOIN public.seg_roles r ON r.id_rol=ur.id_rol
       WHERE ur.id_usuario=p_actor AND ur.activo
         AND ur.fecha_revocacion IS NULL AND r.activo
         AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.reject'::varchar),false))
    )
 THEN
   RAISE EXCEPTION 'DENEGADO|Se requiere permiso de revisión financiera independiente de la decisión.';
 END IF;

 SELECT * INTO v_s
 FROM public.crm_solicitudes_anulacion
 WHERE id_solicitud=p_solicitud FOR UPDATE;

 IF NOT FOUND THEN
   RAISE EXCEPTION 'SOLICITUD_NO_EXISTE|No se encontro la solicitud.';
 END IF;

 IF v_s.version<>p_version_esperada THEN
   RAISE EXCEPTION 'VERSION_DESACTUALIZADA|Recargue la solicitud antes de registrar el dictamen.';
 END IF;
 IF p_actor=v_s.id_usuario_solicitante OR EXISTS(SELECT 1 FROM public.crm_anulaciones_revisiones WHERE id_solicitud=p_solicitud AND tipo_revision='LEGAL' AND id_usuario_revisor=p_actor) THEN RAISE EXCEPTION 'DENEGADO|El dictamen financiero debe ser independiente.'; END IF;
 IF v_s.estado<>'PENDIENTE_FINANZAS' THEN
   RAISE EXCEPTION 'TRANSICION_INVALIDA|La solicitud no esta derivada a Finanzas.';
 END IF;

 IF NOT public.fn_crm_puede_consultar_operacion_anulacion_v1(
     p_actor,v_s.tipo_operacion,coalesce(v_s.id_venta,v_s.id_reserva)) THEN
    RAISE EXCEPTION 'DENEGADO|No tiene acceso a esta operacion comercial.';
 END IF;

 IF v_s.tipo_operacion='SEPARACION' THEN
   SELECT e.codigo,r.codigo
   INTO v_estado_actual,v_codigo_operacion
   FROM public.ven_reservas r
   JOIN public.cfg_estados_reserva e ON e.id_estado_reserva=r.id_estado_reserva
   WHERE r.id_reserva=v_s.id_reserva;
 ELSE
   SELECT e.codigo,v.codigo
   INTO v_estado_actual,v_codigo_operacion
   FROM public.ven_ventas v
   JOIN public.cfg_estados_venta e ON e.id_estado_venta=v.id_estado_venta
   WHERE v.id_venta=v_s.id_venta;

   SELECT id_contrato INTO v_id_contrato
   FROM public.ven_contratos WHERE id_venta=v_s.id_venta
   ORDER BY id_contrato DESC LIMIT 1;
 END IF;

 v_resumen:=public.fn_crm_resumen_financiero_anulacion_v1(
     v_s.tipo_operacion,coalesce(v_s.id_venta,v_s.id_reserva));

 IF v_resultado='CONFORME' THEN
   IF (v_s.tipo_operacion='SEPARACION'
          AND v_estado_actual NOT IN ('PENDIENTE','VIGENTE'))
       OR (v_s.tipo_operacion='VENTA'
          AND v_estado_actual NOT IN ('PENDIENTE','CONFIRMADA','CONTRATADA'))
       OR v_estado_actual IS NULL THEN
      RAISE EXCEPTION 'OPERACION_NO_SOLICITABLE|La operacion ya no admite anulacion.';
   END IF;

   -- Bloquear si existen pagos, comprobantes, planes o cuotas no conciliados.
   IF (v_resumen->>'declaracionesPendientes')::bigint>0
     OR (v_resumen->>'desglosesPendientes')::bigint>0
     OR (v_resumen->>'pagosNoAnulados')::bigint>0
     OR (v_resumen->>'vouchersNoRechazados')::bigint>0
     OR (v_resumen->>'planesAbiertos')::bigint>0
     OR (v_resumen->>'cuotasNoAnuladas')::bigint>0 THEN
     RAISE EXCEPTION 'REVISION_OBLIGATORIA|Aun hay pagos, vouchers, planes o cuotas por regularizar.';
   END IF;

   -- En esta primera version no se acredita una devolucion historica con un PDF:
   -- no certificar conformidad cuando existieron pagos hasta implementar evidencia verificable.
   IF (v_resumen->>'pagosHistoricos')::bigint>0
     OR (v_resumen->>'vouchersHistoricos')::bigint>0 THEN
      RAISE EXCEPTION 'EVIDENCIA_REQUERIDA|Hay historial de pagos; falta habilitar la comprobacion documental de devolucion o retencion.';
   END IF;
 END IF;

 v_nuevo_estado:=CASE
    WHEN v_resultado='CONFORME' AND v_s.requiere_revision_legal
      THEN 'PENDIENTE_LEGAL'
    WHEN v_resultado='CONFORME' THEN 'EN_REVISION'
    ELSE 'PENDIENTE_FINANZAS'
 END;

 INSERT INTO public.crm_anulaciones_revisiones(
   id_solicitud,tipo_revision,resultado,sustento,
   version_solicitud,id_usuario_revisor,detalle_revision
 ) VALUES (
   p_solicitud,'FINANCIERA',v_resultado,v_sustento,
   v_s.version,p_actor,v_resumen
 ) RETURNING id_revision INTO v_id_revision;

 UPDATE public.crm_solicitudes_anulacion
 SET estado=v_nuevo_estado,
     requiere_revision_financiera=true,
     version=version+1,
     fecha_actualizacion=now()
 WHERE id_solicitud=v_s.id_solicitud AND version=p_version_esperada;

 IF NOT FOUND THEN
   RAISE EXCEPTION 'VERSION_DESACTUALIZADA|La solicitud cambio durante el registro del dictamen.';
 END IF;

 INSERT INTO public.crm_anulaciones_historial(
   id_solicitud,tipo_operacion,id_reserva,id_venta,id_contrato,
   evento,origen,id_usuario_actor,motivo,
   estado_anterior_operacion,estado_nuevo_operacion,
   estados_antes,estados_despues,impacto_financiero,detalles
 ) VALUES (
   v_s.id_solicitud,v_s.tipo_operacion,v_s.id_reserva,v_s.id_venta,v_id_contrato,
   CASE v_resultado WHEN 'CONFORME' THEN 'REVISION_FINANCIERA_CONFORME'
                    WHEN 'OBSERVADA' THEN 'REVISION_FINANCIERA_OBSERVADA'
                    ELSE 'REVISION_FINANCIERA_NO_PROCEDE' END,
   'USUARIO',p_actor,v_sustento,v_estado_actual,v_estado_actual,
   jsonb_build_object('solicitud',v_s.estado,'version',v_s.version),
   jsonb_build_object('solicitud',v_nuevo_estado,'version',v_s.version+1),
   v_resumen,
   jsonb_build_object('idRevision',v_id_revision,
                      'resultado',v_resultado,
                      'codigoOperacion',v_codigo_operacion,
                      'ejecucionRealizada',false)
 );

 RETURN jsonb_build_object(
    'success',true,'idRevision',v_id_revision,'idSolicitud',p_solicitud,
    'resultado',v_resultado,'estadoSolicitud',v_nuevo_estado,
    'version',v_s.version+1,
    'ejecucionRealizada',false,
    'mensaje','Revision registrada para evaluacion de Gerencia; sin anular operaciones.'
 );
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_crm_listar_solicitudes_anulacion_v1(p_actor bigint, p_tipo character varying DEFAULT NULL::character varying, p_estado character varying DEFAULT NULL::character varying, p_busqueda character varying DEFAULT NULL::character varying, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_tipo text := upper(btrim(coalesce(p_tipo,'')));
  v_estado text := upper(btrim(coalesce(p_estado,'')));
  v_busqueda text := btrim(coalesce(p_busqueda,''));
  v_resultado jsonb;
BEGIN
  IF NOT COALESCE(public.fn_usuario_tiene_permiso_seguridad(
       p_actor,'annulments.view'::varchar),false) THEN
    RAISE EXCEPTION 'DENEGADO|No tiene permiso para ver Anulaciones.';
  END IF;

  IF v_tipo NOT IN ('','VENTA','SEPARACION')
    OR v_estado NOT IN (
       '','SOLICITADA','EN_REVISION','PENDIENTE_FINANZAS',
       'PENDIENTE_LEGAL','APROBADA','RECHAZADA',
       'EJECUTADA','CANCELADA')
    OR length(v_busqueda)>120
    OR p_pagina IS NULL OR p_pagina NOT BETWEEN 1 AND 100000
    OR p_tamano IS NULL OR p_tamano NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros o paginacion invalidos.';
  END IF;

  WITH accesibles AS (
    SELECT s.id_solicitud,s.tipo_operacion,s.id_reserva,s.id_venta,
       s.categoria_motivo,s.motivo,s.estado,s.requiere_revision_financiera,
       s.requiere_revision_legal,s.id_usuario_solicitante,
       s.id_usuario_decision,s.id_usuario_ejecucion,s.justificacion_decision,
       s.fecha_solicitud,s.fecha_decision,s.fecha_ejecucion,s.version,
       coalesce(v.codigo,r.codigo) AS codigo_operacion,
       l.codigo AS codigo_lote,pr.nombre AS proyecto,
       coalesce(tit.comprador,trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno))) AS comprador,
       s.evidencias AS evidencias
    FROM public.crm_solicitudes_anulacion s
    LEFT JOIN public.ven_ventas v ON v.id_venta=s.id_venta
    LEFT JOIN public.ven_reservas r ON r.id_reserva=s.id_reserva
    LEFT JOIN public.inm_lotes l ON l.id_lote=coalesce(v.id_lote,r.id_lote)
    LEFT JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
    LEFT JOIN public.core_personas per ON per.id_persona=r.id_persona
    LEFT JOIN LATERAL (SELECT trim(concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno)) comprador FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente) JOIN public.core_personas p ON p.id_persona=cl.id_persona WHERE vc.id_venta=v.id_venta AND vc.titular ORDER BY vc.id_cliente LIMIT 1) tit ON true
    WHERE public.fn_crm_puede_consultar_operacion_anulacion_v1(
       p_actor,s.tipo_operacion,
       CASE WHEN s.tipo_operacion='VENTA' THEN s.id_venta ELSE s.id_reserva END
    )
  ), filtradas AS (
    SELECT a.* FROM accesibles a
    WHERE (v_tipo='' OR a.tipo_operacion=v_tipo)
      AND (v_estado='' OR a.estado=v_estado)
      AND (
        v_busqueda=''
        OR a.codigo_operacion ILIKE '%'||v_busqueda||'%'
        OR a.codigo_lote ILIKE '%'||v_busqueda||'%'
        OR a.comprador ILIKE '%'||v_busqueda||'%'
        OR a.proyecto ILIKE '%'||v_busqueda||'%'
        OR a.motivo ILIKE '%'||v_busqueda||'%'
        OR a.id_solicitud::text=v_busqueda
      )
  ), pagina AS (
    SELECT * FROM filtradas
    ORDER BY fecha_solicitud DESC,id_solicitud DESC
    LIMIT p_tamano OFFSET ((p_pagina-1)*p_tamano)
  )
  SELECT jsonb_build_object(
    'items',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'idSolicitud',x.id_solicitud,
        'tipoOperacion',x.tipo_operacion,
        'idOperacion',coalesce(x.id_venta,x.id_reserva),
        'codigoOperacion',x.codigo_operacion,
        'codigoLote',x.codigo_lote,'comprador',nullif(x.comprador,''),'proyecto',x.proyecto,
        'origen',CASE WHEN x.id_usuario_solicitante IS NULL THEN 'SISTEMA' ELSE 'USUARIO' END,
        'mora',CASE WHEN x.categoria_motivo='MORA_TRES_CUOTAS' THEN x.evidencias->0 ELSE NULL END,
        'resumenFinanciero',public.fn_crm_resumen_financiero_anulacion_v1(x.tipo_operacion,coalesce(x.id_venta,x.id_reserva))-'huella',
        'categoriaMotivo',x.categoria_motivo,
        'motivo',x.motivo,
        'estado',x.estado,
        'requiereRevisionFinanciera',x.requiere_revision_financiera,
        'requiereRevisionLegal',x.requiere_revision_legal,
        'idUsuarioSolicitante',x.id_usuario_solicitante,
        'idUsuarioDecision',x.id_usuario_decision,
        'idUsuarioEjecucion',x.id_usuario_ejecucion,
        'justificacionDecision',x.justificacion_decision,
        'fechaSolicitud',x.fecha_solicitud,
        'fechaDecision',x.fecha_decision,
        'fechaEjecucion',x.fecha_ejecucion,
        'version',x.version
      ) ORDER BY x.fecha_solicitud DESC,x.id_solicitud DESC)
      FROM pagina x
    ),'[]'::jsonb),
    'indicadores',(SELECT jsonb_build_object('abiertas',count(*) FILTER(WHERE estado IN ('SOLICITADA','EN_REVISION','PENDIENTE_FINANZAS','PENDIENTE_LEGAL','APROBADA')),'finanzas',count(*) FILTER(WHERE estado='PENDIENTE_FINANZAS'),'legal',count(*) FILTER(WHERE estado='PENDIENTE_LEGAL'),'ejecutadas',count(*) FILTER(WHERE estado='EJECUTADA')) FROM accesibles),
    'total',(SELECT count(*) FROM filtradas),
    'pagina',p_pagina,
    'tamano',p_tamano,
    'paginas',ceil((SELECT count(*) FROM filtradas)::numeric/p_tamano)::integer
  ) INTO v_resultado;

  RETURN v_resultado;
END;
$function$;
CREATE OR REPLACE FUNCTION public.fn_crm_puede_acceder_expediente_legal_v1(p_actor bigint, p_solicitud bigint)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
SELECT coalesce((
 SELECT (
   (
     public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar)
     AND EXISTS(
       SELECT 1 FROM public.seg_usuarios_roles ur
       JOIN public.seg_roles r ON r.id_rol=ur.id_rol
       WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL
         AND r.activo AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.reject'::varchar),false))
     )
     AND public.fn_crm_puede_consultar_operacion_anulacion_v1(
       p_actor,s.tipo_operacion,s.id_venta
     )
   )
   OR
   (
     public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.review_legal'::varchar)
     AND EXISTS(
       SELECT 1 FROM public.seg_usuarios_roles ur
       JOIN public.seg_roles r ON r.id_rol=ur.id_rol
       WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL
         AND r.activo AND coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.review_legal'::varchar),false)
     )
     AND NOT EXISTS(
       SELECT 1 FROM public.seg_usuarios_roles ur
       JOIN public.seg_roles r ON r.id_rol=ur.id_rol
       WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL
         AND r.activo AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.reject'::varchar),false))
     )
     AND p_actor IS DISTINCT FROM s.id_usuario_solicitante
     AND s.estado='PENDIENTE_LEGAL'
   )
 )
 FROM public.crm_solicitudes_anulacion s
 WHERE s.id_solicitud=p_solicitud
   AND s.tipo_operacion='VENTA'
   AND s.requiere_revision_legal
),false)
WHERE p_actor IS NOT NULL AND p_actor>0
  AND coalesce(public.fn_usuario_tiene_permiso_seguridad(
    p_actor,'annulments.view'::varchar),false)
  AND p_solicitud IS NOT NULL AND p_solicitud>0;
$function$;
-- Programacion separada de la caducidad de reservas. No se ejecuta inmediatamente.
SELECT cron.schedule('sgi-mora-tres-cuotas','*/15 * * * *','SELECT sgi_finanzas_privado.sp_crm_detectar_mora_tres_cuotas_v1();');
COMMIT;
